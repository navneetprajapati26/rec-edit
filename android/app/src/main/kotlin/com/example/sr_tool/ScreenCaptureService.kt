package com.example.sr_tool

import android.content.Context
import android.content.Intent
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Surface
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Captures the Android display via MediaProjection + VirtualDisplay and encodes
 * hardware-accelerated H.264 into an independent screen.mp4 file.
 * Aligns dimensions to multiples of 16 and caps resolution for encoder compatibility.
 */
class ScreenCaptureService(
    private val context: Context,
    private val onRevoked: () -> Unit,
    private val onError: (String) -> Unit = {},
) {
    private val running = AtomicBoolean(false)
    private var projection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var codec: MediaCodec? = null
    private var muxer: MediaMuxer? = null
    private var inputSurface: Surface? = null
    private var drainThread: Thread? = null
    private var startOffsetMs: Long = 0

    private fun align16(value: Int): Int = ((value + 8) / 16 * 16).coerceAtLeast(16)

    private fun computeEncoderSize(srcW: Int, srcH: Int, maxDim: Int): Pair<Int, Int> {
        val largest = max(srcW, srcH).toDouble()
        val scale = if (largest > maxDim) maxDim / largest else 1.0
        return Pair(align16((srcW * scale).roundToInt()), align16((srcH * scale).roundToInt()))
    }

    private fun createEncoder(w: Int, h: Int, fps: Int, bitrate: Int): MediaCodec {
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
        }
        val enc = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        enc.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        return enc
    }

    fun start(
        resultCode: Int,
        data: Intent,
        width: Int,
        height: Int,
        densityDpi: Int,
        outputFile: File,
        monotonicOriginNanos: Long,
        fps: Int = 30,
    ) {
        if (running.get()) return
        val mgr = context.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val proj = mgr.getMediaProjection(resultCode, data)
            ?: throw IllegalStateException("MediaProjection consent unavailable")

        // Android 14+ requires registering callback BEFORE createVirtualDisplay().
        proj.registerCallback(object : MediaProjection.Callback() {
            override fun onStop() {
                if (running.getAndSet(false)) {
                    onRevoked()
                }
            }
        }, Handler(Looper.getMainLooper()))

        // Try 1280px max side first (safe on nearly all Android devices), then 960px fallback.
        var (w, h) = computeEncoderSize(width, height, 1280)
        var enc: MediaCodec? = null
        try {
            enc = createEncoder(w, h, fps, 6_000_000)
        } catch (_: Exception) {
            try { enc?.release() } catch (_: Exception) {}
            val fallback = computeEncoderSize(width, height, 960)
            w = fallback.first
            h = fallback.second
            enc = createEncoder(w, h, fps, 3_500_000)
        }

        val surface = enc.createInputSurface()
        enc.start()

        val mx = MediaMuxer(outputFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        val vd = proj.createVirtualDisplay(
            "FrameCastScreen",
            w,
            h,
            densityDpi,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            surface,
            null,
            null,
        )

        projection = proj
        virtualDisplay = vd
        codec = enc
        muxer = mx
        inputSurface = surface
        startOffsetMs = (SystemClock.elapsedRealtimeNanos() - monotonicOriginNanos) / 1_000_000L
        running.set(true)

        drainThread = Thread({
            val info = MediaCodec.BufferInfo()
            var trackIndex = -1
            var started = false
            try {
                while (running.get()) {
                    val idx = enc.dequeueOutputBuffer(info, 10_000)
                    when {
                        idx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            if (!started) {
                                trackIndex = mx.addTrack(enc.outputFormat)
                                mx.start()
                                started = true
                            }
                        }
                        idx >= 0 -> {
                            val buf = enc.getOutputBuffer(idx)!!
                            if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) info.size = 0
                            if (info.size > 0 && started) {
                                buf.position(info.offset)
                                buf.limit(info.offset + info.size)
                                mx.writeSampleData(trackIndex, buf, info)
                            }
                            enc.releaseOutputBuffer(idx, false)
                        }
                    }
                }
                try { enc.signalEndOfInputStream() } catch (_: Exception) {}
                var eos = false
                var attempts = 0
                while (!eos && attempts < 20) {
                    attempts++
                    val idx = enc.dequeueOutputBuffer(info, 15_000)
                    if (idx >= 0) {
                        val buf = enc.getOutputBuffer(idx)!!
                        if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) info.size = 0
                        if (info.size > 0 && started) {
                            buf.position(info.offset)
                            buf.limit(info.offset + info.size)
                            mx.writeSampleData(trackIndex, buf, info)
                        }
                        enc.releaseOutputBuffer(idx, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) eos = true
                    } else if (idx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED && !started) {
                        trackIndex = mx.addTrack(enc.outputFormat)
                        mx.start()
                        started = true
                    }
                }
            } catch (e: Exception) {
                onError("Screen encoder error: ${e.message ?: e.javaClass.simpleName}")
            } finally {
                try { vd?.release() } catch (_: Exception) {}
                try { surface.release() } catch (_: Exception) {}
                try { enc.stop() } catch (_: Exception) {}
                try { enc.release() } catch (_: Exception) {}
                if (started) {
                    try { mx.stop() } catch (_: Exception) {}
                }
                try { mx.release() } catch (_: Exception) {}
                try { proj.stop() } catch (_: Exception) {}
                if (!started && outputFile.exists() && outputFile.length() == 0L) {
                    outputFile.delete()
                }
            }
        }, "FrameCast-ScreenCapture").apply { start() }
    }

    fun getStartOffsetMs(): Long = startOffsetMs

    fun stop() {
        running.set(false)
        drainThread?.join(5000)
        drainThread = null
        virtualDisplay = null
        inputSurface = null
        codec = null
        muxer = null
        projection = null
    }
}
