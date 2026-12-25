package com.example.sr_tool

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaRecorder
import android.os.SystemClock
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.sqrt

/**
 * Captures independent microphone audio via AudioRecord, encodes to AAC via MediaCodec,
 * writes microphone.m4a via MediaMuxer, and streams real-time RMS meter levels.
 */
class AudioCaptureService(
    private val sampleRate: Int = 48000,
    private val onLevel: (Double) -> Unit,
) {
    private val running = AtomicBoolean(false)
    private var worker: Thread? = null
    private var audioRecord: AudioRecord? = null
    private var codec: MediaCodec? = null
    private var muxer: MediaMuxer? = null
    private var startOffsetMs: Long = 0
    private var originNanos: Long = 0

    @SuppressLint("MissingPermission")
    fun start(outputFile: File, monotonicOriginNanos: Long) {
        if (running.get()) return
        originNanos = monotonicOriginNanos
        val minBuf = AudioRecord.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        val bufferSize = maxOf(minBuf * 2, 8192)
        val record = AudioRecord(
            MediaRecorder.AudioSource.MIC,
            sampleRate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            bufferSize,
        )
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, sampleRate, 1).apply {
            setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            setInteger(MediaFormat.KEY_BIT_RATE, 128_000)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, bufferSize)
        }
        val enc = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        enc.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        enc.start()

        val mx = MediaMuxer(outputFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        audioRecord = record
        codec = enc
        muxer = mx
        startOffsetMs = (SystemClock.elapsedRealtimeNanos() - originNanos) / 1_000_000L
        running.set(true)
        record.startRecording()

        worker = Thread({
            val pcm = ByteArray(2048)
            val info = MediaCodec.BufferInfo()
            var trackIndex = -1
            var muxerStarted = false
            var totalSamples = 0L
            try {
                while (running.get()) {
                    val read = record.read(pcm, 0, pcm.size)
                    if (read > 0) {
                        // RMS level meter
                        var sum = 0.0
                        val count = read / 2
                        for (i in 0 until count) {
                            val s = ((pcm[i * 2 + 1].toInt() shl 8) or (pcm[i * 2].toInt() and 0xff)).toShort()
                            val n = s / 32768.0
                            sum += n * n
                        }
                        onLevel(minOf(1.0, sqrt(sum / maxOf(1, count)) * 3.5))

                        val inIndex = enc.dequeueInputBuffer(10_000)
                        if (inIndex >= 0) {
                            val buf = enc.getInputBuffer(inIndex)!!
                            buf.clear()
                            buf.put(pcm, 0, minOf(read, buf.remaining()))
                            val ptsUs = (totalSamples * 1_000_000L) / sampleRate
                            enc.queueInputBuffer(inIndex, 0, read, ptsUs, 0)
                            totalSamples += count
                        }
                    }
                    drain(enc, mx, info, { idx ->
                        trackIndex = idx
                        mx.start()
                        muxerStarted = true
                    }, { trackIndex }, { muxerStarted })
                }
                // Signal EOS
                val eosIndex = enc.dequeueInputBuffer(10_000)
                if (eosIndex >= 0) {
                    val ptsUs = (totalSamples * 1_000_000L) / sampleRate
                    enc.queueInputBuffer(eosIndex, 0, 0, ptsUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                }
                drain(enc, mx, info, { idx ->
                    trackIndex = idx
                    mx.start()
                    muxerStarted = true
                }, { trackIndex }, { muxerStarted })
            } finally {
                try { record.stop() } catch (_: Exception) {}
                try { record.release() } catch (_: Exception) {}
                try { enc.stop() } catch (_: Exception) {}
                try { enc.release() } catch (_: Exception) {}
                if (muxerStarted) {
                    try { mx.stop() } catch (_: Exception) {}
                }
                try { mx.release() } catch (_: Exception) {}
            }
        }, "FrameCast-AudioCapture").apply { start() }
    }

    private fun drain(
        enc: MediaCodec,
        mx: MediaMuxer,
        info: MediaCodec.BufferInfo,
        onTrackAdded: (Int) -> Unit,
        getTrack: () -> Int,
        isStarted: () -> Boolean,
    ) {
        while (true) {
            val outIndex = enc.dequeueOutputBuffer(info, 0)
            when {
                outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    if (!isStarted()) {
                        onTrackAdded(mx.addTrack(enc.outputFormat))
                    }
                }
                outIndex >= 0 -> {
                    val buf = enc.getOutputBuffer(outIndex)!!
                    if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) info.size = 0
                    if (info.size > 0 && isStarted()) {
                        buf.position(info.offset)
                        buf.limit(info.offset + info.size)
                        mx.writeSampleData(getTrack(), buf, info)
                    }
                    enc.releaseOutputBuffer(outIndex, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
                else -> break
            }
        }
    }

    fun getStartOffsetMs(): Long = startOffsetMs

    fun stop() {
        running.set(false)
        worker?.join(3000)
        worker = null
        audioRecord = null
        codec = null
        muxer = null
        onLevel(0.0)
    }
}
