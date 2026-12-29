package com.recedit.xyz

import java.io.DataInputStream
import java.io.File
import java.io.IOException
import java.net.ServerSocket
import java.net.Socket
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** Checks the same cases as PhoneLinkTests in Swift, then plays the laptop's part. */
class PhoneLinkProtocolTest {
    private fun cases(kind: String): List<JSONObject> {
        val root = JSONObject(File("../../test/fixtures/phone_link_v1.json").readText())
        val all = root.getJSONArray("cases")
        return (0 until all.length()).map { all.getJSONObject(it) }.filter { it.getString("kind") == kind }
            .also { assertTrue(kind, it.isNotEmpty()) }
    }

    private fun unhex(hex: String): ByteArray = hex.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private fun JSONObject.bytes(name: String): ByteArray = unhex(getString(name))

    @Test fun pairingCodes() {
        for (case in cases("pairing")) {
            val code = PairingCode.parse(case.getString("code"))!!
            assertArrayEquals(case.bytes("session"), code.session)
            assertArrayEquals(case.bytes("key"), code.key)
            val hosts = case.getJSONArray("hosts")
            assertEquals(List(hosts.length()) { hosts.getString(it) }, code.hosts)
            assertEquals(case.getInt("port"), code.port)
            assertEquals(case.optString("browserName").ifEmpty { null }, code.browserName)
        }
        for (case in cases("badPairing")) {
            if (case.getBoolean("newer")) {
                assertTrue(assertThrows(PairingCode.OtherVersion::class.java) {
                    PairingCode.parse(case.getString("code"))
                }.newer)
            } else {
                assertNull(case.getString("name"), PairingCode.parse(case.getString("code")))
            }
        }
    }

    @Test fun keysAndSealedPackets() {
        for (case in cases("keys")) {
            val (phone, laptop) = PhoneLinkProtocol.keys(
                case.bytes("key"), case.bytes("session"), case.bytes("phoneRandom"), case.bytes("laptopRandom"),
            )
            assertArrayEquals(case.bytes("phoneKey"), phone)
            assertArrayEquals(case.bytes("laptopKey"), laptop)
        }
        for (case in cases("comeback")) {
            val code = PairingCode(case.bytes("session"), case.bytes("key"), listOf("10.0.0.2"), 5000)
            val next = PhoneLinkProtocol.comeback(code, case.bytes("phoneRandom"), case.bytes("laptopRandom"))
            assertArrayEquals(case.bytes("newSession"), next.session)
            assertArrayEquals(case.bytes("newKey"), next.key)
            assertEquals(code.hosts, next.hosts)
            assertEquals(code.port, next.port)
        }
        for (case in cases("seal")) {
            fun cipher() = PhoneLinkCipher(case.bytes("key"), case.getLong("counter"))
            assertArrayEquals(case.bytes("sealed"), cipher().seal(case.bytes("plain")))
            val reader = cipher()
            assertArrayEquals(case.bytes("plain"), reader.open(case.bytes("sealed")))
            assertThrows(Exception::class.java) { reader.open(case.bytes("sealed")) }
        }
    }

    @Test fun messages() {
        for (case in cases("message")) {
            val data = case.bytes("hex")
            when (case.getString("type")) {
                "hello" -> {
                    assertArrayEquals(data, PhoneLinkProtocol.hello(case.getString("text")))
                    assertEquals(PhoneLinkProtocol.Message.Hello(case.getString("text")), PhoneLinkProtocol.parse(data))
                }
                "config" -> assertArrayEquals(data, PhoneLinkProtocol.config(
                    case.getInt("width"), case.getInt("height"), case.getInt("rotation"),
                    case.bytes("sps"), case.bytes("pps")))
                "video" -> assertArrayEquals(data, PhoneLinkProtocol.video(
                    case.getInt("number"), case.getLong("captureUs"), case.getBoolean("key"), case.bytes("data")))
                "pong" -> assertArrayEquals(data, PhoneLinkProtocol.pong(case.getLong("sentUs"), case.getLong("phoneUs")))
                "ping" -> assertEquals(PhoneLinkProtocol.Message.Ping(case.getLong("sentUs")), PhoneLinkProtocol.parse(data))
                "control" -> assertEquals(
                    PhoneLinkProtocol.Message.Control(case.getInt("op"), case.getInt("value")), PhoneLinkProtocol.parse(data))
                "bye" -> {
                    assertArrayEquals(data, PhoneLinkProtocol.BYE)
                    assertEquals(PhoneLinkProtocol.Message.Bye, PhoneLinkProtocol.parse(data))
                }
                else -> assertEquals(PhoneLinkProtocol.Message.Unknown, PhoneLinkProtocol.parse(data))
            }
        }
        for (case in cases("annexB")) {
            assertArrayEquals(case.getString("name"), case.bytes("lengths"),
                PhoneLinkProtocol.withLengths(PhoneLinkProtocol.units(case.bytes("annexB"))))
        }
    }

    private val key = ByteArray(32) { it.toByte() }
    private val session = ByteArray(8) { 9 }

    /** The laptop's side of one connection. */
    private inner class Laptop(
        val socket: Socket, laptopKey: ByteArray = key, version: Int = 1, val laptopSession: ByteArray = session,
    ) {
        val input = DataInputStream(socket.getInputStream())
        private val random = ByteArray(16) { 5 }
        private val keys: Pair<ByteArray, ByteArray>
        private val incoming: PhoneLinkCipher
        private val outgoing: PhoneLinkCipher

        init {
            val greeting = read()
            assertArrayEquals(laptopSession, greeting.copyOfRange(5, 13))
            keys = PhoneLinkProtocol.keys(laptopKey, laptopSession, greeting.copyOfRange(13, 29), random)
            incoming = PhoneLinkCipher(keys.first)
            outgoing = PhoneLinkCipher(keys.second)
            write(PhoneLinkProtocol.MAGIC + version.toByte() + random)
        }

        private fun read() = ByteArray(input.readInt()).also { input.readFully(it) }
        private fun write(body: ByteArray) =
            socket.getOutputStream().write(ByteBuffer.allocate(4 + body.size).putInt(body.size).put(body).array())
        fun receive() = incoming.open(read())
        fun send(body: ByteArray) = write(outgoing.seal(body))
    }

    @Test fun connectsAnswersPingsAndHearsGoodbye() {
        ServerSocket(0).use { server ->
            val pong = AtomicReference<ByteArray>()
            val laptop = thread {
                Laptop(server.accept()).apply {
                    assertEquals("Phone", String(receive().drop(1).toByteArray()))
                    send(PhoneLinkProtocol.hello("Mac"))
                    send(ByteBuffer.allocate(9).put(4).putLong(77).array())
                    pong.set(receive())
                    send(byteArrayOf(6, 1, 0, 0, 0, 0))
                    send(PhoneLinkProtocol.BYE)
                }
            }
            val closed = CountDownLatch(1)
            val message = AtomicReference("not closed")
            val keyRequests = AtomicInteger()
            val client = PhoneLinkClient({ 1234 }, { keyRequests.incrementAndGet() }, {}) { message.set(it); closed.countDown() }
            val name = client.connect(PairingCode(session, key, listOf("127.0.0.1"), server.localPort), "Phone")
            assertEquals("Mac", name)
            client.start()
            assertTrue(closed.await(5, TimeUnit.SECONDS))
            laptop.join(5000)
            assertNull(message.get())
            assertArrayEquals(PhoneLinkProtocol.pong(77, 1234), pong.get())
            assertEquals(1, keyRequests.get())
        }
    }

    @Test fun aDroppedLinkOpensAgainWithoutTheCode() {
        ServerSocket(0).use { server ->
            val message = AtomicReference<String?>()
            val closed = CountDownLatch(1)
            thread { Laptop(server.accept()).apply { receive(); send(PhoneLinkProtocol.hello("Mac")); socket.close() } }
            val first = PhoneLinkClient({ 0 }, {}, {}) { message.set(it); closed.countDown() }
            first.connect(PairingCode(session, key, listOf("127.0.0.1"), server.localPort), "Phone")
            first.start()
            assertTrue(closed.await(5, TimeUnit.SECONDS))
            // A message means the link broke; a goodbye has none.
            assertTrue(message.get()!!.contains("lost"))

            val code = first.comeback
            thread {
                Laptop(server.accept(), laptopKey = code.key, laptopSession = code.session)
                    .apply { receive(); send(PhoneLinkProtocol.hello("Mac")) }
            }
            assertEquals("Mac", PhoneLinkClient({ 0 }, {}, {}, {}).connect(code, "Phone"))
        }
    }

    /** Plays the browser: a WebSocket request, then masked frames. */
    private class Browser(port: Int) {
        val socket = Socket("127.0.0.1", port).apply { soTimeout = 5000 }
        val input = DataInputStream(socket.getInputStream())
        val reply: String

        init {
            socket.getOutputStream().write(
                ("GET /camera HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" +
                    "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n").toByteArray(),
            )
            val text = StringBuilder()
            while (!text.endsWith("\r\n\r\n")) text.append(input.readUnsignedByte().toChar())
            reply = text.toString()
        }

        fun send(body: ByteArray, type: Int = 2) {
            val mask = byteArrayOf(1, 2, 3, 4)
            val masked = ByteArray(body.size) { (body[it].toInt() xor mask[it and 3].toInt()).toByte() }
            socket.getOutputStream().write(
                byteArrayOf((128 or type).toByte(), (128 or body.size).toByte()) + mask + masked)
        }

        fun receive(): Pair<Int, ByteArray> {
            val type = input.readUnsignedByte() and 15
            val size = when (val short = input.readUnsignedByte()) {
                126 -> input.readUnsignedShort()
                127 -> input.readLong().toInt()
                else -> short
            }
            return Pair(type, ByteArray(size).also { input.readFully(it) })
        }
    }

    @Test fun aBrowserConnectsToThePhoneAndStrangersDoNot() {
        val port = ServerSocket(0).use { it.localPort }
        val code = PairingCode(session, key, emptyList(), port, "recedit-0011aabb")
        val client = PhoneLinkClient({ 42 }, {}, {}, {})
        val name = AtomicReference<String>()
        val connecting = thread { name.set(client.connect(code, "Phone")) }
        for (i in 1..50) try { Socket("127.0.0.1", port).close(); break } catch (_: IOException) { Thread.sleep(50) }

        // Something that is not a browser, then a browser that does not know the key.
        Socket("127.0.0.1", port).use { it.getOutputStream().write("hello\r\n\r\n".toByteArray()) }
        Browser(port).apply { receive(); send(ByteArray(21)); socket.close() }

        val browser = Browser(port)
        assertTrue(browser.reply, browser.reply.contains("Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo="))
        val greeting = browser.receive().second
        val random = ByteArray(16) { 7 }
        browser.send(PhoneLinkProtocol.MAGIC + 1 + random)
        val (mine, theirs) = PhoneLinkProtocol.keys(key, session, greeting.copyOfRange(13, 29), random)
        val incoming = PhoneLinkCipher(mine)
        val outgoing = PhoneLinkCipher(theirs)
        assertArrayEquals(PhoneLinkProtocol.hello("Phone"), incoming.open(browser.receive().second))
        browser.send(outgoing.seal(PhoneLinkProtocol.hello("Chrome")))
        connecting.join(5000)
        assertEquals("Chrome", name.get())
        // One code, one laptop: the port is closed now.
        assertThrows(IOException::class.java) { Socket("127.0.0.1", port).close() }

        client.start()
        browser.send(byteArrayOf(5), type = 9)
        assertEquals(10, browser.receive().first)
        val video = PhoneLinkProtocol.video(1, 2, true, ByteArray(70_000) { 3 })
        client.sendVideo(video, true)
        assertArrayEquals(video, incoming.open(browser.receive().second))
        client.close()
        assertArrayEquals(PhoneLinkProtocol.BYE, incoming.open(browser.receive().second))
        assertEquals("recedit-0011aabb", client.comeback.browserName)
    }

    @Test fun answersOnlyToItsOwnName() {
        val name = LocalName("recedit-0011aabb")
        fun question(text: String): ByteArray {
            val parts = text.split(".").fold(ByteArray(0)) { all, part -> all + part.length.toByte() + part.toByteArray() }
            return byteArrayOf(0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0) + parts + byteArrayOf(0, 0, 1, 0, 1)
        }
        assertTrue(name.isAsked(question("RECedit-0011AABB.local")))
        assertEquals(false, name.isAsked(question("recedit-0011aabc.local")))
        val answer = name.answer(byteArrayOf(10, 0, 0, 7))
        // It must not answer its own answer.
        assertEquals(false, name.isAsked(answer))
        assertTrue(answer.toList().windowed(4).contains(listOf<Byte>(10, 0, 0, 7)))
    }

    @Test fun bitrateFallsAtOnceAndRisesSlowly() {
        val second = 1_000_000L
        val steps = BitrateSteps()
        assertEquals(4_000_000, steps.bitrate)
        assertTrue(steps.slow(100 * second))
        assertEquals(2_000_000, steps.bitrate)
        // Old waiting video right after a change is not a new problem.
        assertEquals(false, steps.slow(101 * second))
        assertTrue(steps.slow(102 * second))
        assertEquals(1_000_000, steps.bitrate)
        assertEquals(false, steps.slow(104 * second))
        assertEquals(1_000_000, steps.bitrate)
        // Trouble came soon after the last change, so it now waits 20 seconds.
        assertEquals(false, steps.steady(123 * second))
        assertTrue(steps.steady(124 * second))
        assertTrue(steps.steady(144 * second))
        assertEquals(4_000_000, steps.bitrate)
        assertEquals(false, steps.steady(500 * second))
        // After a long quiet time it starts from the short wait again.
        assertTrue(steps.slow(500 * second))
        assertTrue(steps.steady(510 * second))
    }

    @Test fun failuresTellTheUserWhatToDo() {
        fun failure(serve: ((Socket) -> Unit)?): String = ServerSocket(0).use { server ->
            if (serve == null) server.close()
            else thread { try { serve(server.accept()) } catch (_: Exception) {} }
            assertThrows(IOException::class.java) {
                PhoneLinkClient({ 0 }, {}, {}, {})
                    .connect(PairingCode(session, key, listOf("127.0.0.1"), server.localPort), "Phone")
            }.message!!
        }
        assertTrue(failure(null).contains("cannot reach the laptop"))
        assertTrue(failure { it.close() }.contains("Show a new code"))
        assertTrue(failure { Laptop(it, laptopKey = ByteArray(32)).send(PhoneLinkProtocol.hello("Mac")) }
            .contains("did not accept"))
        assertEquals("Update RECedit on this phone, then scan again.", failure { Laptop(it, version = 2) })
        assertEquals("Update RECedit on your laptop, then scan again.", failure { Laptop(it, version = 0) })
    }

    /** A laptop that stops reading must not make the picture late: old video is dropped. */
    @Test fun slowNetworkDropsOldVideoUpToAFullPicture() {
        ServerSocket(0).apply { receiveBufferSize = 8 * 1024 }.use { server ->
            val resumed = CountDownLatch(1)
            val received = mutableListOf<Pair<Int, Boolean>>()
            val laptop = thread {
                Laptop(server.accept()).apply {
                    receive()
                    send(PhoneLinkProtocol.hello("Mac"))
                    resumed.await()
                    while (true) {
                        val body = ByteBuffer.wrap(receive())
                        if (body.get().toInt() != 3) break
                        val number = body.int
                        body.long
                        received += Pair(number, body.get().toInt() == 1)
                    }
                }
            }
            val time = java.util.concurrent.atomic.AtomicLong()
            // Like the encoder, answer each request with a full picture.
            var full = true
            var requests = 0
            var slow = 0
            val client = PhoneLinkClient(time::get, { requests++; full = true }, { slow++ }) {}
            client.connect(PairingCode(session, key, listOf("127.0.0.1"), server.localPort), "Phone")
            client.start()
            for (n in 0 until 120) {
                time.addAndGet(33_000)
                val key = full
                full = false
                client.sendVideo(PhoneLinkProtocol.video(n, 0, key, ByteArray(60_000)), key)
            }
            assertTrue("$requests", requests > 1)
            assertTrue("$slow", slow >= requests)
            resumed.countDown()
            Thread.sleep(700)
            client.close()
            laptop.join(5000)
            assertEquals(119, received.last().first)
            assertTrue(received.size < 100)
            // Wherever numbers jump, the next frame is a full picture.
            received.zipWithNext { a, b -> if (b.first != a.first + 1) assertTrue("$a $b", b.second) }
        }
    }
}
