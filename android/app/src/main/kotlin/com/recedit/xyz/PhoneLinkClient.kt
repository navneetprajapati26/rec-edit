package com.recedit.xyz

import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.security.GeneralSecurityException
import java.security.SecureRandom
import java.util.ArrayDeque
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Connects to the laptop in the QR code and sends sealed packets to it.
 *
 * Two threads: one reads, one writes. Video waits in a short queue. When Wi-Fi is too slow,
 * waiting video is thrown away and sending restarts at a full picture, so the delay on the
 * laptop never grows.
 */
class PhoneLinkClient(
    private val clockUs: () -> Long,
    private val onKeyFrameNeeded: () -> Unit,
    /** Wi-Fi is too slow for the current bitrate. */
    private val onSlow: () -> Unit,
    /** Called once. Null means the user stopped on one of the two devices. */
    private val onClosed: (String?) -> Unit,
) {
    /** The user chose the other camera on the laptop. */
    var onSwitchCamera: () -> Unit = {}

    private class Video(val body: ByteArray, val key: Boolean, val queuedUs: Long)

    private val lock = Object()
    private val urgent = ArrayDeque<ByteArray>()
    private val video = ArrayDeque<Video>()
    private var skipToKey = false
    private val closed = AtomicBoolean(false)
    private lateinit var carrier: PhoneLinkCarrier
    private lateinit var outgoing: PhoneLinkCipher
    private lateinit var incoming: PhoneLinkCipher

    /** Set by connect. Opens the same laptop again if this link drops. */
    lateinit var comeback: PairingCode
        private set

    /** Blocks. Returns the laptop's name, or throws an IOException whose message is for the user. */
    fun connect(code: PairingCode, name: String): String {
        try {
            if (code.browserName == null) return greet(SocketCarrier(dial(code)), code, name)
            BrowserListener(code.browserName, code.port).use { listener ->
                val until = System.nanoTime() + BROWSER_WAIT_NS
                while (!closed.get() && System.nanoTime() < until) {
                    val next = listener.next() ?: continue
                    try { return greet(next, code, name) } catch (error: IOException) {
                        // Somebody else on the network, or an attempt that broke. Keep waiting.
                        if (error.message?.startsWith("Update") == true) throw error
                    }
                }
            }
            throw IOException(
                "The browser did not reach RECedit on this phone. Put both on the same Wi-Fi or on this " +
                    "phone's hotspot, allow local network access in the browser, and scan again.",
            )
        } catch (error: IOException) {
            closed.set(true)
            throw error
        }
    }

    /** Both sides prove that they know the key in the code. */
    private fun greet(next: PhoneLinkCarrier, code: PairingCode, name: String): String {
        carrier = next
        try {
            next.socket.tcpNoDelay = true
            // Small, so waiting video stays in our queue where it can be thrown away.
            next.socket.sendBufferSize = 128 * 1024
            next.socket.soTimeout = 5000
            val random = ByteArray(16).also { SecureRandom().nextBytes(it) }
            write(PhoneLinkProtocol.greeting(code.session, random))
            val reply = read()
            if (reply.size != 21 || !reply.copyOf(4).contentEquals(PhoneLinkProtocol.MAGIC)) {
                throw IOException("This is not RECedit. Show a new code and scan again.")
            }
            if (reply[4].toInt() != PhoneLinkProtocol.VERSION) {
                val place = if (reply[4] > PhoneLinkProtocol.VERSION) "this phone" else "your laptop"
                throw IOException("Update RECedit on $place, then scan again.")
            }
            val (mine, theirs) = PhoneLinkProtocol.keys(
                code.key, code.session, random, reply.copyOfRange(5, 21),
            )
            comeback = PhoneLinkProtocol.comeback(code, random, reply.copyOfRange(5, 21))
            outgoing = PhoneLinkCipher(mine)
            incoming = PhoneLinkCipher(theirs)
            write(outgoing.seal(PhoneLinkProtocol.hello(name)))
            val hello = PhoneLinkProtocol.parse(incoming.open(read()))
            return (hello as? PhoneLinkProtocol.Message.Hello)?.name
                ?: throw IOException("The laptop did not accept this phone. Scan a new code.")
        } catch (error: Exception) {
            next.close()
            if (error is IOException && error.message?.contains("RECedit") == true) throw error
            throw IOException("The laptop did not accept this phone. Show a new code and scan again.", error)
        }
    }

    private fun dial(code: PairingCode): Socket {
        for (host in nearestFirst(code.hosts)) {
            if (closed.get()) break
            val candidate = Socket()
            try {
                candidate.connect(InetSocketAddress(InetAddress.getByName(host), code.port), 2500)
                return candidate
            } catch (_: IOException) {
                candidate.close()
            }
        }
        throw IOException(
            "RECedit cannot reach the laptop. Put both on the same Wi-Fi or on this phone's " +
                "hotspot, check the code is still on the screen, and scan again.",
        )
    }

    /** Addresses on a network this phone is on come first, so most scans connect at once. */
    private fun nearestFirst(hosts: List<String>): List<String> {
        val networks = try {
            NetworkInterface.getNetworkInterfaces().toList().flatMap { it.interfaceAddresses }
                .filter { it.address.address.size == 4 }
        } catch (_: Exception) { emptyList() }
        fun bits(bytes: ByteArray) = bytes.fold(0) { sum, byte -> (sum shl 8) or (byte.toInt() and 255) }
        return hosts.sortedBy { host ->
            val target = bits(InetAddress.getByName(host).address)
            if (networks.any { network ->
                    val length = network.networkPrefixLength.toInt()
                    length in 1..31 && (target xor bits(network.address.address)) ushr (32 - length) == 0
                }) 0 else 1
        }
    }

    fun start() {
        // The laptop pings four times a second.
        carrier.socket.soTimeout = 5000
        Thread(::readLoop, "RECedit-link-read").start()
        Thread(::writeLoop, "RECedit-link-write").start()
    }

    fun send(body: ByteArray) = synchronized(lock) {
        urgent.add(body)
        lock.notifyAll()
    }

    fun sendVideo(body: ByteArray, key: Boolean) {
        var needKey = false
        var slow = false
        synchronized(lock) {
            val now = clockUs()
            val oldest = video.peekFirst()
            if (oldest != null && now - oldest.queuedUs > MAX_WAIT_US) {
                video.clear()
                slow = true
                if (!key && !skipToKey) needKey = true
                skipToKey = true
            }
            if (key) skipToKey = false
            if (!skipToKey) {
                video.add(Video(body, key, now))
                lock.notifyAll()
            }
        }
        if (slow) onSlow()
        if (needKey) onKeyFrameNeeded()
    }

    private fun writeLoop() {
        try {
            while (!closed.get()) {
                val body = synchronized(lock) {
                    while (urgent.isEmpty() && video.isEmpty() && !closed.get()) lock.wait()
                    urgent.pollFirst() ?: video.pollFirst()?.body
                } ?: break
                write(outgoing.seal(body))
                if (body === PhoneLinkProtocol.BYE) { finish(null); return }
            }
        } catch (_: IOException) { finish(LOST) }
    }

    private fun readLoop() {
        try {
            while (!closed.get()) {
                when (val message = PhoneLinkProtocol.parse(incoming.open(read()))) {
                    is PhoneLinkProtocol.Message.Ping ->
                        send(PhoneLinkProtocol.pong(message.sentUs, clockUs()))
                    is PhoneLinkProtocol.Message.Control -> when (message.op) {
                        1 -> onKeyFrameNeeded()
                        2 -> onSwitchCamera()
                    }
                    PhoneLinkProtocol.Message.Bye -> { finish(null); return }
                    else -> {}
                }
            }
        } catch (_: IOException) { finish(LOST) }
        catch (_: GeneralSecurityException) { finish(LOST) }
        catch (_: RuntimeException) { finish(LOST) }
    }

    private fun write(body: ByteArray) = carrier.write(body)
    private fun read(): ByteArray = carrier.read()

    private fun finish(message: String?) {
        if (!closed.compareAndSet(false, true)) return
        synchronized(lock) { lock.notifyAll() }
        try { carrier.close() } catch (_: IOException) {}
        onClosed(message)
    }

    /** Says goodbye when it can, and always closes within half a second. */
    fun close() {
        if (closed.get() || !::carrier.isInitialized) { closed.set(true); return }
        synchronized(lock) {
            video.clear()
            urgent.clear()
            urgent.add(PhoneLinkProtocol.BYE)
            lock.notifyAll()
        }
        Thread {
            Thread.sleep(500)
            finish(null)
        }.start()
    }

    private companion object {
        const val MAX_WAIT_US = 250_000L
        const val BROWSER_WAIT_NS = 120_000_000_000L
        const val LOST = "The connection to the laptop was lost. Show a new code there and scan again."
    }
}

/**
 * Picks the video bitrate: down at once when Wi-Fi is too slow, up again after a quiet time.
 * If going up fails soon, the next try waits twice as long, so quality does not swing.
 */
class BitrateSteps {
    private var step = 0
    private var changedUs = 0L
    private var waitUs = SHORTEST_US
    val bitrate get() = STEPS[step]

    /** True when the bitrate changed. */
    fun slow(nowUs: Long): Boolean {
        val soon = nowUs - changedUs < waitUs
        // What was already waiting says nothing about the new bitrate.
        if (step > 0 && nowUs - changedUs < SETTLE_US) return false
        if (step == STEPS.lastIndex) { changedUs = nowUs; return false }
        waitUs = if (changedUs > 0 && soon) minOf(waitUs * 2, LONGEST_US) else SHORTEST_US
        step++
        changedUs = nowUs
        return true
    }

    fun steady(nowUs: Long): Boolean {
        if (step == 0 || nowUs - changedUs < waitUs) return false
        step--
        changedUs = nowUs
        return true
    }

    private companion object {
        val STEPS = intArrayOf(4_000_000, 2_000_000, 1_000_000)
        const val SETTLE_US = 1_500_000L
        const val SHORTEST_US = 10_000_000L
        const val LONGEST_US = 80_000_000L
    }
}
