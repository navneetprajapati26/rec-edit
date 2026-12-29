package com.recedit.xyz

import java.io.ByteArrayOutputStream
import java.net.URLDecoder
import java.nio.ByteBuffer
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * The phone camera link, version 1. Swift has the same rules in PhoneLinkProtocol.swift;
 * both are checked by test/fixtures/phone_link_v1.json. No Android classes here, so the
 * tests run on the computer.
 */
object PhoneLinkProtocol {
    const val VERSION = 1
    const val MAX_PACKET = 64 * 1024
    val MAGIC = "RCAM".toByteArray()

    /** The keys for phone to laptop and laptop to phone (HKDF-SHA256). */
    fun keys(
        qrKey: ByteArray, session: ByteArray, phoneRandom: ByteArray, laptopRandom: ByteArray,
    ): Pair<ByteArray, ByteArray> {
        val bytes = derive(qrKey, phoneRandom + laptopRandom, "recedit-camera v1".toByteArray() + session)
        return Pair(bytes.copyOf(32), bytes.copyOfRange(32, 64))
    }

    /**
     * What this phone uses to come back after a dropped link, instead of the code. Only the
     * phone that paired can work it out: a picture of the code is not enough.
     */
    fun comeback(
        code: PairingCode, phoneRandom: ByteArray, laptopRandom: ByteArray,
    ): PairingCode {
        val bytes = derive(
            code.key, phoneRandom + laptopRandom, "recedit-comeback v1".toByteArray() + code.session,
        )
        return PairingCode(bytes.copyOf(8), bytes.copyOfRange(8, 40), code.hosts, code.port, code.browserName)
    }

    /** HKDF-SHA256, 64 bytes. */
    private fun derive(key: ByteArray, salt: ByteArray, info: ByteArray): ByteArray {
        fun hmac(key: ByteArray, data: ByteArray) =
            Mac.getInstance("HmacSHA256").run { init(SecretKeySpec(key, "HmacSHA256")); doFinal(data) }
        val base = hmac(salt, key)
        val first = hmac(base, info + 1)
        return first + hmac(base, first + info + 2)
    }

    fun greeting(session: ByteArray, random: ByteArray): ByteArray =
        MAGIC + VERSION.toByte() + session + random

    fun hello(name: String): ByteArray = byteArrayOf(1) + name.toByteArray()

    fun config(width: Int, height: Int, rotation: Int, sps: ByteArray, pps: ByteArray): ByteArray =
        ByteBuffer.allocate(11 + sps.size + pps.size).put(2)
            .putShort(width.toShort()).putShort(height.toShort()).putShort(rotation.toShort())
            .putShort(sps.size.toShort()).put(sps).putShort(pps.size.toShort()).put(pps).array()

    fun video(number: Int, captureUs: Long, key: Boolean, data: ByteArray): ByteArray =
        ByteBuffer.allocate(14 + data.size).put(3).putInt(number).putLong(captureUs)
            .put(if (key) 1 else 0).put(data).array()

    fun pong(sentUs: Long, phoneUs: Long): ByteArray =
        ByteBuffer.allocate(17).put(5).putLong(sentUs).putLong(phoneUs).array()

    val BYE = byteArrayOf(8)

    /** What a laptop can send. */
    sealed interface Message {
        data class Hello(val name: String) : Message
        data class Ping(val sentUs: Long) : Message
        data class Control(val op: Int, val value: Int) : Message
        data object Bye : Message
        /** From a newer version. Skip it. */
        data object Unknown : Message
    }

    fun parse(data: ByteArray): Message {
        val buffer = ByteBuffer.wrap(data)
        return when (buffer.get().toInt()) {
            1 -> Message.Hello(String(data, 1, minOf(data.size - 1, 200)))
            4 -> Message.Ping(buffer.long)
            6 -> Message.Control(buffer.get().toInt(), buffer.int)
            8 -> Message.Bye
            else -> Message.Unknown
        }
    }

    /**
     * Android separates video units with start codes (0,0,1 or 0,0,0,1). The link puts a
     * 4-byte length before each unit instead, which decoders on the laptop expect.
     */
    fun units(annexB: ByteArray): List<ByteArray> {
        val starts = mutableListOf<Int>()
        var i = 0
        while (i + 2 < annexB.size) {
            if (annexB[i].toInt() == 0 && annexB[i + 1].toInt() == 0 && annexB[i + 2].toInt() == 1) {
                starts += i + 3
                i += 3
            } else {
                i++
            }
        }
        return starts.mapIndexedNotNull { n, start ->
            var end = if (n + 1 < starts.size) starts[n + 1] - 3 else annexB.size
            // A unit never ends in zero, so zeros here belong to the next start code.
            while (end > start && annexB[end - 1].toInt() == 0) end--
            if (end > start) annexB.copyOfRange(start, end) else null
        }
    }

    fun withLengths(units: List<ByteArray>): ByteArray {
        val out = ByteArrayOutputStream(units.sumOf { it.size + 4 })
        for (unit in units) {
            out.write(ByteBuffer.allocate(4).putInt(unit.size).array())
            out.write(unit)
        }
        return out.toByteArray()
    }
}

/** Seals or opens the packets of one direction, counting from zero. */
class PhoneLinkCipher(key: ByteArray, private var counter: Long = 0) {
    private val key = SecretKeySpec(key, "AES")
    private val cipher = Cipher.getInstance("AES/GCM/NoPadding")

    private fun run(mode: Int, data: ByteArray): ByteArray {
        val nonce = ByteBuffer.allocate(12).putInt(0).putLong(counter++).array()
        cipher.init(mode, key, GCMParameterSpec(128, nonce))
        return cipher.doFinal(data)
    }

    fun seal(plain: ByteArray): ByteArray = run(Cipher.ENCRYPT_MODE, plain)
    fun open(sealed: ByteArray): ByteArray = run(Cipher.DECRYPT_MODE, sealed)
}

/** What the QR code says. */
class PairingCode(
    val session: ByteArray, val key: ByteArray, val hosts: List<String>, val port: Int,
    /** Set when the code is from a web page: this phone listens under the name instead of calling. */
    val browserName: String? = null,
) {
    /** The code is ours, but from another version of RECedit. */
    class OtherVersion(val newer: Boolean) : Exception()

    companion object {
        private const val PREFIX = "recedit://camera?"
        private val ADDRESS = Regex("""(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})""")

        /** Null for any code that is not a valid RECedit camera code. */
        fun parse(text: String): PairingCode? {
            if (!text.startsWith(PREFIX)) return null
            val items = text.removePrefix(PREFIX).split("&").associate {
                it.substringBefore("=") to URLDecoder.decode(it.substringAfter("=", ""), "UTF-8")
            }
            val version = items["v"]?.toIntOrNull() ?: return null
            if (version != PhoneLinkProtocol.VERSION) throw OtherVersion(version > PhoneLinkProtocol.VERSION)
            val session = items["s"]?.takeIf { Regex("[0-9a-f]{16}").matches(it) } ?: return null
            val key = try { Base64.getUrlDecoder().decode(items["k"] ?: return null) }
                catch (_: IllegalArgumentException) { return null }
            // Numbers only: a code must not make the phone look up a name on the internet.
            val browserName = items["n"]?.also { if (!Regex("recedit-[0-9a-f]{8}").matches(it)) return null }
            val hosts = if (browserName != null) emptyList() else items["h"].orEmpty().split(",")
            if (hosts.size > 4 || hosts.any { host ->
                    val parts = ADDRESS.matchEntire(host)?.groupValues?.drop(1)
                    parts == null || parts.any { it.toInt() > 255 }
                }) return null
            val port = items["p"]?.toIntOrNull()?.takeIf { it in 1..65535 } ?: return null
            // Android apps may not open lower ports.
            if (browserName != null && port < 1024) return null
            if (key.size != 32) return null
            return PairingCode(
                session.chunked(2).map { it.toInt(16).toByte() }.toByteArray(), key, hosts, port, browserName,
            )
        }
    }
}
