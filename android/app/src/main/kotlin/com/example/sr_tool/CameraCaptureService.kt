package com.example.sr_tool

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.util.Size
import android.view.Surface
import android.view.WindowManager
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs

/**
 * Native Camera2 service supporting properly sized, undistorted Flutter texture preview
 * and orientation-corrected independent H.264 camera.mp4 recording.
 */
class CameraCaptureService(private val context: Context) {
    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var previewSurface: Surface? = null
    private var codec: MediaCodec? = null
    private var muxer: MediaMuxer? = null
    private var encoderSurface: Surface? = null
    private var drainThread: Thread? = null
    private val recording = AtomicBoolean(false)
    private var startOffsetMs: Long = 0

    var previewSize: Size = Size(1280, 720)
        private set
    var orientationHint: Int = 0
        private set

    private fun align16(value: Int): Int = ((value + 8) / 16 * 16).coerceAtLeast(16)

    private fun getDisplayRotationDegrees(): Int {
        val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val rotation = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            context.display?.rotation ?: Surface.ROTATION_0
        } else {
            @Suppress("DEPRECATION")
            wm.defaultDisplay.rotation
        }
        return when (rotation) {
            Surface.ROTATION_90 -> 90
            Surface.ROTATION_180 -> 180
            Surface.ROTATION_270 -> 270
            else -> 0
        }
    }

    private fun chooseBestSize(sizes: Array<Size>, targetW: Int, targetH: Int): Size {
        val targetAspect = targetW.toDouble() / targetH.toDouble()
        return sizes
            .filter { it.width <= 1280 && it.height <= 960 && it.width >= 320 && it.height >= 240 }
            .minByOrNull { s ->
                val aspectDiff = abs((s.width.toDouble() / s.height.toDouble()) - targetAspect)
                val sizeDiff = abs(s.width - targetW) / 1280.0
                aspectDiff * 10.0 + sizeDiff
            } ?: Size(align16(targetW), align16(targetH))
    }

    @SuppressLint("MissingPermission")
    fun startPreview(cameraId: String, surfaceTexture: SurfaceTexture): Pair<Int, Int> {
        stopAll()
        val mgr = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val chosen = if (mgr.cameraIdList.contains(cameraId)) cameraId else mgr.cameraIdList.firstOrNull()
            ?: return Pair(1280, 720)

        val chars = mgr.getCameraCharacteristics(chosen)
        val sensorOrientation = chars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0
        val facing = chars.get(CameraCharacteristics.LENS_FACING) ?: CameraCharacteristics.LENS_FACING_FRONT
        val displayDeg = getDisplayRotationDegrees()
        orientationHint = if (facing == CameraCharacteristics.LENS_FACING_FRONT) {
            (sensorOrientation + displayDeg) % 360
        } else {
            (sensorOrientation - displayDeg + 360) % 360
        }

        val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
        val available = map?.getOutputSizes(SurfaceTexture::class.java) ?: arrayOf(Size(1280, 720))
        val chosenSize = chooseBestSize(available, 1280, 720)
        previewSize = Size(align16(chosenSize.width), align16(chosenSize.height))

        // CRITICAL: Set matching buffer size on SurfaceTexture to prevent stretched/distorted preview.
        surfaceTexture.setDefaultBufferSize(chosenSize.width, chosenSize.height)
        val surface = Surface(surfaceTexture)
        previewSurface = surface

        val ht = HandlerThread("FrameCast-Camera2").apply { start() }
        thread = ht
        handler = Handler(ht.looper)

        mgr.openCamera(chosen, object : CameraDevice.StateCallback() {
            override fun onOpened(device: CameraDevice) {
                cameraDevice = device
                createSession(listOfNotNull(previewSurface, encoderSurface))
            }
            override fun onDisconnected(device: CameraDevice) { device.close(); cameraDevice = null }
            override fun onError(device: CameraDevice, error: Int) { device.close(); cameraDevice = null }
        }, handler)

        return if (orientationHint == 90 || orientationHint == 270) {
            Pair(chosenSize.height, chosenSize.width)
        } else {
            Pair(chosenSize.width, chosenSize.height)
        }
    }

    private fun createSession(targets: List<Surface>) {
        val device = cameraDevice ?: return
        if (targets.isEmpty()) return
        @Suppress("DEPRECATION")
        device.createCaptureSession(targets, object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(session: CameraCaptureSession) {
                captureSession = session
                val req = device.createCaptureRequest(
                    if (encoderSurface != null) CameraDevice.TEMPLATE_RECORD else CameraDevice.TEMPLATE_PREVIEW
                ).apply {
                    targets.forEach { addTarget(it) }
                    set(CaptureRequest.CONTROL_MODE, CaptureRequest.CONTROL_MODE_AUTO)
                }
                session.setRepeatingRequest(req.build(), null, handler)
            }
            override fun onConfigureFailed(session: CameraCaptureSession) {}
        }, handler)
    }

    fun startRecording(outputFile: File, monotonicOriginNanos: Long, fps: Int = 30) {
        if (recording.get() || cameraDevice == null) return
        val w = align16(previewSize.width)
        val h = align16(previewSize.height)
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, 3_000_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
        }
        val enc = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        enc.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val surface = enc.createInputSurface()
        enc.start()
        val mx = MediaMuxer(outputFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        // Write upright orientation hint into the MP4 container so playback isn't rotated/squished.
        mx.setOrientationHint(orientationHint)
        codec = enc
        muxer = mx
        encoderSurface = surface
        startOffsetMs = (SystemClock.elapsedRealtimeNanos() - monotonicOriginNanos) / 1_000_000L
        recording.set(true)

        createSession(listOfNotNull(previewSurface, surface))

        drainThread = Thread({
            val info = MediaCodec.BufferInfo()
            var trackIndex = -1
            var started = false
            try {
                while (recording.get()) {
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
                    }
                }
            } finally {
                try { surface.release() } catch (_: Exception) {}
                try { enc.stop() } catch (_: Exception) {}
                try { enc.release() } catch (_: Exception) {}
                if (started) {
                    try { mx.stop() } catch (_: Exception) {}
                }
                try { mx.release() } catch (_: Exception) {}
            }
        }, "FrameCast-CameraEncode").apply { start() }
    }

    fun getStartOffsetMs(): Long = startOffsetMs

    fun stopRecording() {
        if (!recording.getAndSet(false)) return
        drainThread?.join(4000)
        drainThread = null
        encoderSurface = null
        codec = null
        muxer = null
        if (previewSurface != null && cameraDevice != null) {
            createSession(listOf(previewSurface!!))
        }
    }

    fun stopAll() {
        stopRecording()
        try { captureSession?.close() } catch (_: Exception) {}
        captureSession = null
        try { cameraDevice?.close() } catch (_: Exception) {}
        cameraDevice = null
        previewSurface?.release()
        previewSurface = null
        thread?.quitSafely()
        thread = null
        handler = null
    }
}
