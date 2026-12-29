package com.recedit.xyz

import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.DataInputStream
import java.io.IOException
import java.net.DatagramPacket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.MulticastSocket
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.util.Base64
import java.util.concurrent.CopyOnWriteArrayList

/** Carries whole packets to one laptop, whatever is underneath. */
interface PhoneLinkCarrier : Closeable {
    val socket: Socket
    fun read(): ByteArray
    fun write(body: ByteArray)
    override fun close() = socket.close()
}

/** The Mac app: a 4-byte length before each packet. */
class SocketCarrier(override val socket: Socket) : PhoneLinkCarrier {
    private val input = DataInputStream(socket.getInputStream())

    override fun read(): ByteArray {
        val size = input.readInt()
        if (size !in 1..PhoneLinkProtocol.MAX_PACKET) throw IOException("Damaged packet")
        return ByteArray(size).also { input.readFully(it) }
    }

    override fun write(body: ByteArray) {
        // One write, so the length does not travel in a packet of its own.
        socket.getOutputStream().write(ByteBuffer.allocate(4 + body.size).putInt(body.size).put(body).array())
    }
}

/** A browser: one WebSocket message per packet. */
class WebSocketCarrier private constructor(override val socket: Socket) : PhoneLinkCarrier {
    private val input = DataInputStream(socket.getInputStream().buffered())

    override fun read(): ByteArray {
        val message = ByteArrayOutputStream()
        while (true) {
            val first = input.readUnsignedByte()
            val second = input.readUnsignedByte()
            val size = when (val short = second and 127) {
                126 -> input.readUnsignedShort().toLong()
                127 -> input.readLong()
                else -> short.toLong()
            }
            // A browser always masks what it sends.
            if (second and 128 == 0 || size !in 0..(PhoneLinkProtocol.MAX_PACKET - message.size())) {
                throw IOException("Damaged packet")
            }
            val mask = ByteArray(4).also { input.readFully(it) }
            val body = ByteArray(size.toInt()).also { input.readFully(it) }
            for (i in body.indices) body[i] = (body[i].toInt() xor mask[i and 3].toInt()).toByte()
            when (first and 15) {
                0, 2 -> {
                    message.write(body)
                    if (first and 128 != 0) return message.toByteArray()
                }
                8 -> throw IOException("The browser closed the link")
                9 -> frame(10, body)
                10 -> {}
                else -> throw IOException("Unexpected message")
            }
        }
    }

    override fun write(body: ByteArray) = frame(2, body)

    /** The reading thread answers pings, so writes must not mix. */
    @Synchronized private fun frame(type: Int, body: ByteArray) {
        val frame = ByteBuffer.allocate(10 + body.size).put((128 or type).toByte())
        when {
            body.size < 126 -> frame.put(body.size.toByte())
            body.size < 65536 -> frame.put(126).putShort(body.size.toShort())
            else -> frame.put(127).putLong(body.size.toLong())
        }
        frame.put(body)
        socket.getOutputStream().write(frame.array(), 0, frame.position())
    }

    companion object {
        private const val GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

        fun answer(key: String): String = Base64.getEncoder()
            .encodeToString(MessageDigest.getInstance("SHA-1").digest((key + GUID).toByteArray()))

        /** Reads the browser's request and accepts it. */
        fun accept(socket: Socket): WebSocketCarrier {
            val carrier = WebSocketCarrier(socket)
            val request = StringBuilder()
            while (!request.endsWith("\r\n\r\n")) {
                if (request.length > 8192) throw IOException("Request too long")
                val next = carrier.input.read()
                if (next < 0) throw IOException("The browser closed the link")
                request.append(next.toChar())
            }
            val headers = request.lines().drop(1).associate {
                it.substringBefore(":").trim().lowercase() to it.substringAfter(":", "").trim()
            }
            val key = headers["sec-websocket-key"]
            if (!request.startsWith("GET ") || key == null || headers["upgrade"]?.lowercase() != "websocket") {
                throw IOException("Not a WebSocket request")
            }
            socket.getOutputStream().write(
                ("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" +
                    "Sec-WebSocket-Accept: ${answer(key)}\r\n\r\n").toByteArray(),
            )
            return carrier
        }
    }
}

/**
 * A web page cannot accept connections, so for a browser this phone does: it opens the port in
 * the code and answers to the code's one-time name on the local network. Close it as soon as
 * the browser has proved that it knows the key.
 */
class BrowserListener(name: String, port: Int) : Closeable {
    private val server = ServerSocket()
    private val names = CopyOnWriteArrayList<MulticastSocket>()
    private val mdns = LocalName(name)
    @Volatile private var closed = false

    init {
        server.reuseAddress = true
        server.bind(InetSocketAddress(InetAddress.getByName("0.0.0.0"), port), 4)
        server.soTimeout = 500
        Thread(::announce, "RECedit-name").start()
    }

    /** Null when nothing connected in half a second. Throws when the port is closed. */
    fun next(): PhoneLinkCarrier? {
        val socket = try { server.accept() } catch (_: SocketTimeoutException) { return null }
        try {
            // Never over mobile data: only a private address can be on this Wi-Fi or hotspot.
            if (!socket.inetAddress.isSiteLocalAddress && !socket.inetAddress.isLoopbackAddress) {
                throw IOException("Not on the local network")
            }
            socket.soTimeout = 3000
            return WebSocketCarrier.accept(socket)
        } catch (_: IOException) {
            socket.close()
            return null
        }
    }

    /**
     * Repeats the name every second: some networks hide a phone until it speaks. Looks for new
     * networks each time, because a returning phone starts listening before its Wi-Fi is back.
     */
    private fun announce() {
        val open = HashMap<InetAddress, MulticastSocket>()
        while (!closed) {
            val now = addresses()
            for (gone in open.keys - now.keys) open.remove(gone)?.close()
            for ((address, network) in now) {
                try {
                    val socket = open.getOrPut(address) { join(address, network) }
                    send(socket, mdns.answer(address.address))
                } catch (_: IOException) { open.remove(address)?.close() }
            }
            Thread.sleep(1000)
        }
        // A socket opened while close() ran is closed here.
        open.values.forEach { it.close() }
    }

    /** The Wi-Fi and hotspot addresses of this phone. */
    private fun addresses(): Map<InetAddress, NetworkInterface> = try {
        NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && it.supportsMulticast() }
            .flatMap { network ->
                network.inetAddresses.toList()
                    .filter { it.isSiteLocalAddress && it.address.size == 4 }.map { it to network }
            }.toMap()
    } catch (_: IOException) { emptyMap() }

    private fun join(address: InetAddress, network: NetworkInterface): MulticastSocket {
        val socket = MulticastSocket(LocalName.PORT)
        try {
            socket.networkInterface = network
            socket.joinGroup(InetSocketAddress(GROUP, LocalName.PORT), network)
        } catch (error: IOException) {
            socket.close()
            throw error
        }
        names += socket
        Thread({
            val packet = DatagramPacket(ByteArray(1500), 1500)
            try {
                while (!closed) {
                    packet.length = 1500
                    socket.receive(packet)
                    if (mdns.isAsked(packet.data.copyOf(packet.length))) send(socket, mdns.answer(address.address))
                }
            } catch (_: IOException) { /* Closed. */ }
        }, "RECedit-name-reply").start()
        return socket
    }

    private fun send(socket: MulticastSocket, answer: ByteArray) =
        socket.send(DatagramPacket(answer, answer.size, GROUP, LocalName.PORT))

    override fun close() {
        closed = true
        server.close()
        names.forEach { it.close() }
    }

    private companion object { val GROUP: InetAddress = InetAddress.getByName("224.0.0.251") }
}

/** The multicast DNS messages for one name, such as recedit-1a2b3c4d.local. */
class LocalName(name: String) {
    private val encoded = listOf(name, "local")
        .fold(ByteArray(0)) { all, part -> all + part.length.toByte() + part.toByteArray() } + 0
    private val text = String(encoded, Charsets.ISO_8859_1).lowercase()

    fun isAsked(packet: ByteArray): Boolean =
        packet.size > 12 && packet[2].toInt() and 128 == 0 &&
            String(packet, Charsets.ISO_8859_1).lowercase().contains(text)

    /** The address, and a note that no other kind exists: without it browsers wait five seconds. */
    fun answer(address: ByteArray): ByteArray = ByteBuffer.allocate(512)
        .put(byteArrayOf(0, 0, 0x84.toByte(), 0, 0, 0, 0, 1, 0, 0, 0, 1))
        .put(encoded).putShort(1).putShort(0x8001.toShort()).putInt(60).putShort(4).put(address)
        .put(encoded).putShort(47).putShort(0x8001.toShort()).putInt(60)
        .putShort((encoded.size + 3).toShort()).put(encoded).put(byteArrayOf(0, 1, 0x40))
        .let { it.array().copyOf(it.position()) }

    companion object { const val PORT = 5353 }
}
