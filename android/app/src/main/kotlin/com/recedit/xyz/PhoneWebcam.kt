package com.recedit.xyz

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.OutputConfiguration
import android.media.Image
import android.media.ImageReader
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import android.util.Range
import android.util.Size
import android.view.OrientationEventListener
import android.view.Surface
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import io.flutter.view.TextureRegistry
import java.io.IOException
import kotlin.coroutines.resume
import kotlin.math.abs
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine

/**
 * Turns this phone into the laptop's camera: scan the QR code, connect, then send live H.264.
 *
 * State changes happen on the main thread. The camera and the encoder run on one background
 * thread, and PhoneLinkClient has its own.
 */
class PhoneWebcam(
    private val activity: Activity,
    private val textures: TextureRegistry,
    private val events: WebcamEvents,
) : WebcamApi {
    private val main = Handler(Looper.getMainLooper())
    private val cameras = activity.getSystemService(Context.CAMERA_SERVICE) as CameraManager
    private var permissionReply: ((Boolean) -> Unit)? = null
    private var status = WebcamStatus(
        state = WebcamState.IDLE, width = 720, height = 1280, canSwitch = false,
    )

    /** Grows with every start and stop, so late callbacks from an old run are ignored. */
    @Volatile private var run = 0

    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private var texture: TextureRegistry.SurfaceTextureEntry? = null
    private var preview: Surface? = null
    private var camera: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var scanner: ImageReader? = null
    @Volatile private var encoder: MediaCodec? = null
    private var encoderInput: Surface? = null
    private var client: PhoneLinkClient? = null
    /** The link that video goes to. Null while the phone is reconnecting. */
    @Volatile private var live: PhoneLinkClient? = null
    private var comeback: PairingCode? = null
    /** Camera thread only. */
    private var steps = BitrateSteps()
    @Volatile private var front = false
    private var switching = false
    /** How a camera is built in. Pictures keep the lens they were taken with. */
    private class Lens(val orientation: Int, val front: Boolean)
    /** Camera thread only: the lens of the pictures leaving the encoder, and the one that follows. */
    private var lens = Lens(90, false)
    private var nextLens: Pair<Lens, Long>? = null
    private var fps: Range<Int>? = null
    private var visible = true
    @Volatile private var deviceTurn = 0
    private var parameters: Pair<ByteArray, ByteArray>? = null
    private var sentRotation = -1
    private var frameNumber = 0
    private var captureOffsetUs: Long? = null
    private var wifi: WifiManager.WifiLock? = null
    private var names: WifiManager.MulticastLock? = null
    private var awake: PowerManager.WakeLock? = null

    /** How the phone is held, also when the screen itself does not turn. */
    private val orientation = object : OrientationEventListener(activity) {
        override fun onOrientationChanged(degrees: Int) {
            if (degrees == ORIENTATION_UNKNOWN) return
            // Turn only when clearly past the middle, so a tilted stand does not flicker.
            val distance = abs(((degrees - deviceTurn + 540) % 360) - 180)
            if (distance > 60) deviceTurn = (degrees + 45) / 90 * 90 % 360
        }
    }

    init { WebcamForegroundService.onStopRequested = { main.post { end(null) } } }

    // MARK: Called by Flutter

    override suspend fun startWebcam(): WebcamStatus {
        shutDown()
        if (!askPermissions()) {
            return change(
                WebcamState.FAILED,
                "Allow the camera and nearby devices for RECedit in Android settings, then try again.",
            )
        }
        val id = cameras.cameraIdList.firstOrNull { facing(it) == CameraCharacteristics.LENS_FACING_BACK }
            ?: cameras.cameraIdList.firstOrNull()
            ?: return change(WebcamState.FAILED, "This device has no camera.")
        status = status.copy(canSwitch = other(facing(id) == CameraCharacteristics.LENS_FACING_FRONT) != null)
        val entry = textures.createSurfaceTexture()
        texture = entry
        entry.surfaceTexture().setDefaultBufferSize(SIZE.width, SIZE.height)
        preview = Surface(entry.surfaceTexture())
        startScanner()
        openCamera(id)
        return change(WebcamState.SCANNING, null)
    }

    override suspend fun stopWebcam() { end(null) }

    override suspend fun switchCamera() { switchTo(!front) }

    // MARK: Called by MainActivity

    fun onPermissionResult() {
        permissionReply?.invoke(missingPermissions().isEmpty())
        permissionReply = null
    }

    /**
     * Flutter stops drawing in the background. A preview nobody reads would soon block the
     * camera, so it is left out until the app is visible again.
     */
    fun onVisible(value: Boolean) {
        visible = value
        if (status.state == WebcamState.SCANNING && !value) end(null)
        else handler?.post { repeat() }
    }

    fun dispose() {
        WebcamForegroundService.onStopRequested = null
        shutDown()
    }

    // MARK: State, on the main thread

    private fun change(state: WebcamState, message: String?, laptop: String? = status.laptopName): WebcamStatus {
        status = status.copy(
            state = state, message = message, laptopName = laptop, textureId = texture?.id(),
        )
        val next = status
        CoroutineScope(Dispatchers.Main).launch { try { events.onWebcamChanged(next) } catch (_: Exception) {} }
        return next
    }

    private fun end(message: String?) {
        shutDown()
        change(if (message == null) WebcamState.IDLE else WebcamState.FAILED, message, null)
    }

    private fun shutDown() {
        run++
        switching = false
        orientation.disable()
        client?.close()
        client = null
        live = null
        comeback = null
        WebcamForegroundService.stop(activity)
        wifi?.let { if (it.isHeld) it.release() }
        awake?.let { if (it.isHeld) it.release() }
        names?.let { if (it.isHeld) it.release() }
        wifi = null
        awake = null
        names = null
        val old = thread
        handler?.post {
            session?.close(); session = null
            camera?.close(); camera = null
            scanner?.close(); scanner = null
            closeEncoder()
            preview?.release(); preview = null
        }
        old?.quitSafely()
        old?.join(2000)
        thread = null
        handler = null
        texture?.release()
        texture = null
    }

    // MARK: Permissions

    private fun missingPermissions(): List<String> {
        val wanted = mutableListOf(Manifest.permission.CAMERA)
        // From Android 17 the link itself needs permission, on a hotspot too.
        if (Build.VERSION.SDK_INT >= 37 && activity.applicationInfo.targetSdkVersion >= 37) {
            wanted += "android.permission.ACCESS_LOCAL_NETWORK"
        }
        return wanted.filter { activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
    }

    private suspend fun askPermissions(): Boolean {
        val missing = missingPermissions()
        if (missing.isEmpty()) return true
        // The notification with its Stop button is asked for too, but the link works without it.
        val ask = if (Build.VERSION.SDK_INT >= 33) missing + Manifest.permission.POST_NOTIFICATIONS else missing
        permissionReply?.invoke(false)
        return suspendCancellableCoroutine { reply ->
            permissionReply = { if (reply.isActive) reply.resume(it) }
            activity.requestPermissions(ask.toTypedArray(), PERMISSION_REQUEST)
        }
    }

    // MARK: Camera

    private fun facing(id: String) =
        cameras.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING)

    /** A camera on the other side of the phone. */
    private fun other(front: Boolean): String? {
        val wanted = if (front) CameraCharacteristics.LENS_FACING_BACK else CameraCharacteristics.LENS_FACING_FRONT
        return cameras.cameraIdList.firstOrNull { facing(it) == wanted }
    }

    /** The encoder and the link stay as they are; only the camera in front of them changes. */
    private fun switchTo(wantFront: Boolean) {
        val background = handler ?: return
        if (switching || wantFront == front) return
        val id = other(front) ?: return
        val turn = run
        switching = true
        background.post {
            session?.close(); session = null
            camera?.close(); camera = null
            main.post { if (turn == run) openCamera(id) }
        }
    }

    private fun startScanner() {
        val turn = run
        val worker = HandlerThread("RECedit-webcam").apply { start() }
        thread = worker
        val background = Handler(worker.looper)
        handler = background
        val reader = ImageReader.newInstance(SIZE.width, SIZE.height, ImageFormat.YUV_420_888, 2)
        scanner = reader
        reader.setOnImageAvailableListener({ scan(it, turn) }, background)
        orientation.enable()
    }

    @SuppressLint("MissingPermission")
    private fun openCamera(id: String) {
        val turn = run
        val details = cameras.getCameraCharacteristics(id)
        val orientation = details.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90
        fps = details.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
            ?.filter { it.upper == 30 }?.maxByOrNull { it.lower }
        front = details.get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_FRONT
        val opening = Lens(orientation, front)
        val upright = orientation % 180 == 0
        status = status.copy(
            width = (if (upright) SIZE.width else SIZE.height).toLong(),
            height = (if (upright) SIZE.height else SIZE.width).toLong(),
        )
        fun failed(message: String) = main.post { if (turn == run) end(message) }
        try {
            cameras.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    if (turn != run) { device.close(); return }
                    camera = device
                    nextLens = Pair(opening, nowUs())
                    openSession()
                }
                override fun onDisconnected(device: CameraDevice) {
                    device.close()
                    failed("Another app is using the camera. Close it, then scan again.")
                }
                override fun onError(device: CameraDevice, error: Int) {
                    device.close()
                    failed("The camera stopped working. Try again.")
                }
            }, handler)
        } catch (_: Exception) { failed("The camera could not start. Close other camera apps and try again.") }
    }

    /** On the camera thread. The scanner is used first, then the encoder takes its place. */
    private fun openSession() {
        val device = camera ?: return
        val turn = run
        val target = encoderInput ?: scanner?.surface ?: return
        session = null
        val outputs = listOfNotNull(preview, target).map { OutputConfiguration(it) }
        val callback = object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(ready: CameraCaptureSession) {
                if (turn != run) return
                session = ready
                repeat()
                main.post { if (turn == run) switching = false }
            }
            override fun onConfigureFailed(session: CameraCaptureSession) {
                main.post { if (turn == run) end("This phone's camera does not support live sending.") }
            }
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                device.createCaptureSession(
                    android.hardware.camera2.params.SessionConfiguration(
                        android.hardware.camera2.params.SessionConfiguration.SESSION_REGULAR,
                        outputs, { handler?.post(it) }, callback,
                    ),
                )
            } else {
                @Suppress("DEPRECATION")
                device.createCaptureSessionByOutputConfigurations(outputs, callback, handler)
            }
        } catch (_: Exception) {
            main.post { if (turn == run) end("The camera could not start. Try again.") }
        }
    }

    private fun repeat() {
        val ready = session ?: return
        val sending = encoderInput != null
        try {
            val request = ready.device.createCaptureRequest(
                if (sending) CameraDevice.TEMPLATE_RECORD else CameraDevice.TEMPLATE_PREVIEW,
            )
            if (visible) preview?.let { request.addTarget(it) }
            (encoderInput ?: scanner?.surface)?.let { request.addTarget(it) }
            // Quick focus finds the code sooner; calm focus looks better in a video.
            request.set(
                CaptureRequest.CONTROL_AF_MODE,
                if (sending) CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_VIDEO
                else CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_PICTURE,
            )
            if (sending) fps?.let { request.set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, it) }
            ready.setRepeatingRequest(request.build(), null, handler)
        } catch (error: Exception) { Log.w(TAG, "Camera request refused", error) }
    }

    // MARK: Scanning, on the camera thread

    private fun scan(reader: ImageReader, turn: Int) {
        val image = reader.acquireLatestImage() ?: return
        val text = image.use(::readCode) ?: return
        if (turn != run) return
        val code = try { PairingCode.parse(text) ?: return } catch (other: PairingCode.OtherVersion) {
            reader.setOnImageAvailableListener(null, null)
            val place = if (other.newer) "this phone" else "your laptop"
            main.post { if (turn == run) end("Update RECedit on $place, then scan again.") }
            return
        }
        reader.setOnImageAvailableListener(null, null)
        main.post { if (turn == run) connect(code) }
    }

    private fun readCode(image: Image): String? {
        val plane = image.planes[0]
        val bytes = ByteArray(plane.rowStride * image.height)
        plane.buffer.get(bytes, 0, minOf(bytes.size, plane.buffer.remaining()))
        val source = PlanarYUVLuminanceSource(
            bytes, plane.rowStride, image.height, 0, 0, image.width, image.height, false,
        )
        return try {
            QRCodeReader().decode(
                BinaryBitmap(HybridBinarizer(source)), mapOf(DecodeHintType.TRY_HARDER to true),
            ).text
        } catch (_: ReaderException) { null }
    }

    // MARK: Connecting and sending

    private fun connect(code: PairingCode) {
        val turn = run
        change(WebcamState.CONNECTING, null)
        if (code.browserName != null) {
            // Without it Android hides the browser's question for this phone's name.
            names = (activity.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                .createMulticastLock("RECedit:webcam").apply { acquire() }
        }
        val link = newLink(turn)
        client = link
        val name = deviceName()
        Thread({
            try {
                val laptop = link.connect(code, name)
                main.post { if (turn == run) send(link, laptop) else link.close() }
            } catch (error: IOException) {
                main.post { if (turn == run) end(error.message) }
            }
        }, "RECedit-link-connect").start()
    }

    private fun nowUs() = SystemClock.elapsedRealtimeNanos() / 1000

    private fun deviceName(): String =
        Settings.Global.getString(activity.contentResolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL

    private fun newLink(turn: Int): PhoneLinkClient = PhoneLinkClient(
        clockUs = ::nowUs,
        onKeyFrameNeeded = ::requestKeyFrame,
        onSlow = { if (turn == run && steps.slow(nowUs())) applyBitrate() },
        // No message: the user stopped on one of the two devices. Otherwise the link broke.
        onClosed = { message ->
            main.post { if (turn == run) { if (message == null) end(null) else reconnect(message) } }
        },
    ).apply { onSwitchCamera = { main.post { if (turn == run) switchTo(!front) } } }

    /** The camera keeps running while this phone looks for the laptop again. */
    private fun reconnect(message: String) {
        val turn = run
        val code = comeback ?: return end(message)
        live = null
        client = null
        change(WebcamState.RECONNECTING, null)
        val name = deviceName()
        Thread({
            val until = SystemClock.elapsedRealtime() + RECONNECT_MS
            while (turn == run && SystemClock.elapsedRealtime() < until) {
                val link = newLink(turn)
                try {
                    link.connect(code, name)
                    main.post { if (turn == run) resume(link) else link.close() }
                    return@Thread
                } catch (_: IOException) { Thread.sleep(1000) }
            }
            main.post { if (turn == run) end(message) }
        }, "RECedit-link-reconnect").start()
    }

    private fun resume(link: PhoneLinkClient) {
        client = link
        link.start()
        handler?.post {
            // The laptop needs the video format again before the first picture.
            sentRotation = -1
            live = link
            requestKeyFrame()
        }
        change(WebcamState.SENDING, null)
    }

    private fun applyBitrate() {
        Log.i(TAG, "Bitrate ${steps.bitrate}")
        try {
            encoder?.setParameters(
                Bundle().apply { putInt(MediaCodec.PARAMETER_KEY_VIDEO_BITRATE, steps.bitrate) },
            )
        } catch (_: IllegalStateException) { /* The encoder is closing. */ }
    }

    private fun send(link: PhoneLinkClient, laptop: String) {
        val turn = run
        try {
            WebcamForegroundService.start(activity, laptop)
        } catch (error: RuntimeException) {
            // The app left the screen during pairing. It still works until the app is closed.
            Log.w(TAG, "No foreground service", error)
        }
        @Suppress("DEPRECATION")
        wifi = (activity.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
            .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "RECedit:webcam").apply { acquire() }
        awake = (activity.getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "RECedit:webcam")
            .apply { acquire(12 * 60 * 60 * 1000L) }
        comeback = link.comeback
        live = link
        link.start()
        handler?.post {
            if (turn != run) return@post
            try { openEncoder(turn) } catch (error: Exception) {
                Log.w(TAG, "Encoder refused", error)
                main.post { if (turn == run) end("This phone cannot encode live video.") }
                return@post
            }
            openSession()
        }
        change(WebcamState.SENDING, null, laptop)
    }

    private fun openEncoder(turn: Int) {
        steps = BitrateSteps()
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, SIZE.width, SIZE.height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, steps.bitrate)
            setInteger(MediaFormat.KEY_FRAME_RATE, 30)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
            setInteger(MediaFormat.KEY_PRIORITY, 0)
            setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT709)
            setInteger(MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_LIMITED)
            setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
        }
        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        encoder = codec
        parameters = null
        sentRotation = -1
        frameNumber = 0
        captureOffsetUs = null
        codec.setCallback(object : MediaCodec.Callback() {
            override fun onInputBufferAvailable(codec: MediaCodec, index: Int) {}
            override fun onOutputFormatChanged(codec: MediaCodec, format: MediaFormat) {
                fun unit(name: String) = format.getByteBuffer(name)?.let { buffer ->
                    PhoneLinkProtocol.units(ByteArray(buffer.remaining()).also { buffer.duplicate().get(it) })
                        .firstOrNull()
                }
                val sps = unit("csd-0")
                val pps = unit("csd-1")
                if (sps != null && pps != null) { parameters = Pair(sps, pps); sentRotation = -1 }
            }
            override fun onOutputBufferAvailable(codec: MediaCodec, index: Int, info: MediaCodec.BufferInfo) {
                val skip = info.size == 0 || info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                val bytes = if (skip) null else codec.getOutputBuffer(index)?.let { buffer ->
                    buffer.position(info.offset)
                    buffer.limit(info.offset + info.size)
                    ByteArray(info.size).also { buffer.get(it) }
                }
                codec.releaseOutputBuffer(index, false)
                if (bytes != null && turn == run) {
                    sendFrame(bytes, info.presentationTimeUs, info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0)
                }
            }
            override fun onError(codec: MediaCodec, error: MediaCodec.CodecException) {
                Log.w(TAG, "Encoder failed", error)
                main.post { if (turn == run) end("The phone's video encoder stopped. Try again.") }
            }
        }, handler)
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        encoderInput = codec.createInputSurface()
        codec.start()
    }

    private fun sendFrame(bytes: ByteArray, timeUs: Long, key: Boolean) {
        val link = live ?: return
        if (steps.steady(nowUs())) applyBitrate()
        // The encoder still holds pictures of the old camera when the new one opens.
        nextLens?.let { (next, openedUs) ->
            if (timeUs + clockGap(timeUs) >= openedUs) {
                lens = next
                nextLens = null
                captureOffsetUs = null
            }
        }
        val (sps, pps) = parameters ?: return
        // Clockwise turn that makes the sensor picture upright for how the phone is held.
        // The front camera looks the other way, so turning the phone turns its picture back.
        val rotation = (lens.orientation + if (lens.front) 360 - deviceTurn else deviceTurn) % 360
        if (rotation != sentRotation) {
            sentRotation = rotation
            link.send(PhoneLinkProtocol.config(SIZE.width, SIZE.height, rotation, sps, pps))
        }
        val units = PhoneLinkProtocol.withLengths(PhoneLinkProtocol.units(bytes))
        link.sendVideo(PhoneLinkProtocol.video(frameNumber++, timeUs + captureOffset(timeUs), key, units), key)
    }

    /**
     * Cameras stamp frames with one of two clocks: one stops while the phone sleeps, one does
     * not. The link uses the one that does not, so find out which this is and add the gap.
     */
    private fun clockGap(timeUs: Long): Long {
        val boot = SystemClock.elapsedRealtimeNanos() / 1000
        val awake = System.nanoTime() / 1000
        return if (abs(awake - timeUs) < abs(boot - timeUs)) boot - awake else 0L
    }

    /** One gap for all pictures of a camera, so their spacing stays exact. */
    private fun captureOffset(timeUs: Long): Long =
        captureOffsetUs ?: clockGap(timeUs).also { captureOffsetUs = it }

    private fun requestKeyFrame() {
        try {
            encoder?.setParameters(Bundle().apply { putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0) })
        } catch (_: IllegalStateException) { /* The encoder is closing. */ }
    }

    private fun closeEncoder() {
        val codec = encoder ?: return
        encoder = null
        try { codec.stop() } catch (_: IllegalStateException) {}
        codec.release()
        encoderInput?.release()
        encoderInput = null
    }

    companion object {
        const val PERMISSION_REQUEST = 1004
        private const val TAG = "PhoneWebcam"
        /** As long as the laptop keeps its port open for this phone. */
        private const val RECONNECT_MS = 120_000L
        private val SIZE = Size(1280, 720)
    }
}
