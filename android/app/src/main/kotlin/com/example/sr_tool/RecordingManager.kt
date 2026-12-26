package com.example.sr_tool

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.view.TextureRegistry
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Coordinates synchronized screen, camera, and microphone recording on Android
 * with a shared monotonic clock, independent source MP4/M4A files, and properly
 * ordered foreground service startup (fixes Android 14+ MediaProjection SecurityException).
 */
class RecordingManager(
    private val context: Context,
    private val textures: TextureRegistry,
    private val permissions: PermissionManager,
    private val discovery: DeviceDiscoveryManager,
    private val storage: ProjectStorageService,
    private val flutterApi: RecorderFlutterApi?,
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(Dispatchers.Main)
    private val cameraService = CameraCaptureService(context)
    private val screenService = ScreenCaptureService(
        context = context,
        onRevoked = { mainHandler.post { stopRecordingInternal() } },
        onError = { msg -> emitError(msg, RecorderState.RECORDING) },
    )
    private val audioService = AudioCaptureService { level ->
        scope.launch {
            try { flutterApi?.onMicrophoneLevelChanged(level) } catch (_: Exception) {}
        }
    }

    private fun emitState(newState: RecorderState) {
        state = newState
        scope.launch {
            try { flutterApi?.onRecordingStateChanged(newState) } catch (_: Exception) {}
        }
    }

    private fun emitError(message: String, stage: RecorderState) {
        scope.launch {
            try {
                flutterApi?.onRecordingError(RecordingError(message = message, stage = stage))
            } catch (_: Exception) {}
        }
    }

    private var state: RecorderState = RecorderState.IDLE
    private var textureEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var activeProject: JSONObject? = null
    private var screenFileRef: File? = null
    private var originNanos: Long = 0L
    private var lastConfig: RecordingConfiguration? = null
    private var previewScriptText: String? = null
    private var durationRunnable: Runnable? = null
    private var lastNotifiedSecond: Long = -1L
    private var previewSizePair: Pair<Int, Int> = Pair(1280, 720)

    fun previewDisplaySize(): Pair<Int, Int> = previewSizePair

    init {
        RecordingForegroundService.onStopRequested = {
            mainHandler.post { stopRecordingInternal() }
        }
    }

    fun startPreview(config: RecordingConfiguration): Long {
        lastConfig = config
        previewScriptText = config.scriptText?.takeIf { it.trim().isNotEmpty() }
        emitState(RecorderState.PREPARING)
        val entry = textureEntry ?: textures.createSurfaceTexture().also { textureEntry = it }
        previewSizePair = cameraService.startPreview(config.cameraId, entry.surfaceTexture())
        emitState(RecorderState.PREVIEWING)
        return entry.id()
    }

    fun updatePreviewScript(scriptText: String?) {
        val normalized = scriptText?.takeIf { it.trim().isNotEmpty() }
        previewScriptText = normalized
        lastConfig = lastConfig?.copy(scriptText = normalized)
    }

    fun stopPreview() {
        cameraService.stopAll()
        emitState(RecorderState.IDLE)
    }

    suspend fun startRecording() {
        if (state == RecorderState.RECORDING) return
        val config = lastConfig ?: throw IllegalStateException("Select sources first")
        val isCameraOnly = config.captureMode == CaptureMode.CAMERA_ONLY
        val projData = if (isCameraOnly) null else permissions.consumeProjectionData()
        val hasProjection = !isCameraOnly && projData != null

        val project = storage.createProject(
            name = "Android Recording ${java.text.SimpleDateFormat("MMM d HH:mm", java.util.Locale.US).format(java.util.Date())}",
            layoutJson = config.layoutJson,
        )
        if (isCameraOnly) {
            project.put("recordingMode", "camera_only")
        }
        previewScriptText?.takeIf { it.trim().isNotEmpty() }?.let {
            project.put(
                "script",
                JSONObject()
                    .put("text", it)
                    .put("updatedAt", System.currentTimeMillis() / 1000.0)
                    .put("version", 1),
            )
        }
        activeProject = project
        val projectId = project.getString("id")
        val mediaDir = storage.mediaDir(projectId)
        originNanos = SystemClock.elapsedRealtimeNanos()

        // CRITICAL Android 14+ fix: await onServiceStarted BEFORE calling getMediaProjection()!
        val serviceReady = CompletableDeferred<Unit>()
        RecordingForegroundService.onServiceStarted = {
            if (!serviceReady.isCompleted) serviceReady.complete(Unit)
        }
        RecordingForegroundService.start(
            context = context,
            hasProjection = hasProjection,
            hasCamera = true,
            hasMic = true,
        )
        withTimeoutOrNull(5000L) { serviceReady.await() }
        RecordingForegroundService.onServiceStarted = null

        val sources = JSONArray()
        var screenStarted = false
        if (hasProjection && projData != null) {
            try {
                val size = discovery.getDisplaySize()
                val screenFile = File(mediaDir, "screen.mp4")
                screenFileRef = screenFile
                screenService.start(
                    resultCode = projData.first,
                    data = projData.second,
                    width = size.first,
                    height = size.second,
                    densityDpi = discovery.getDisplayDensityDpi(),
                    outputFile = screenFile,
                    monotonicOriginNanos = originNanos,
                )
                screenStarted = true
                sources.put(JSONObject().apply {
                    put("id", "$projectId-screen")
                    put("kind", "screen")
                    put("relativePath", "Media/screen.mp4")
                    put("mime", "video/mp4")
                    put("codec", "h264")
                    put("offsetMs", screenService.getStartOffsetMs())
                })
            } catch (e: Exception) {
                emitError(
                    "Screen capture failed to start: ${e.message ?: e.javaClass.simpleName}. Grant Screen recording access again and retry.",
                    RecorderState.RECORDING,
                )
            }
        } else if (!isCameraOnly) {
            emitError(
                "Screen recording permission was not active for this take. Recording camera and microphone only.",
                RecorderState.RECORDING,
            )
        }

        val camFile = File(mediaDir, "camera.mp4")
        cameraService.startRecording(camFile, originNanos)
        sources.put(JSONObject().apply {
            put("id", "$projectId-camera")
            put("kind", "camera")
            put("relativePath", "Media/camera.mp4")
            put("mime", "video/mp4")
            put("codec", "h264")
            put("offsetMs", cameraService.getStartOffsetMs())
        })
        val micFile = File(mediaDir, "microphone.m4a")
        audioService.start(micFile, originNanos)
        sources.put(JSONObject().apply {
            put("id", "$projectId-microphone")
            put("kind", "microphone")
            put("relativePath", "Media/microphone.m4a")
            put("mime", "audio/mp4")
            put("codec", "aac")
            put("offsetMs", audioService.getStartOffsetMs())
        })
        project.put("sources", sources)
        project.put("flattened", !screenStarted)
        storage.saveAtomic(project)

        emitState(RecorderState.RECORDING)
        startDurationTicker()
    }

    private fun startDurationTicker() {
        stopDurationTicker()
        lastNotifiedSecond = -1L
        val runnable = object : Runnable {
            override fun run() {
                if (state != RecorderState.RECORDING) return
                val ms = (SystemClock.elapsedRealtimeNanos() - originNanos) / 1_000_000L
                scope.launch {
                    try { flutterApi?.onRecordingDurationChanged(ms) } catch (_: Exception) {}
                }
                val sec = ms / 1000L
                if (sec != lastNotifiedSecond) {
                    lastNotifiedSecond = sec
                    RecordingForegroundService.updateDuration(context, ms)
                }
                mainHandler.postDelayed(this, 250)
            }
        }
        durationRunnable = runnable
        mainHandler.post(runnable)
    }

    private fun stopDurationTicker() {
        durationRunnable?.let { mainHandler.removeCallbacks(it) }
        durationRunnable = null
    }

    fun stopRecordingInternal(): RecordingResult {
        stopDurationTicker()
        emitState(RecorderState.FINALIZING)
        screenService.stop()
        cameraService.stopRecording()
        audioService.stop()
        RecordingForegroundService.stop(context)

        val durationMs = maxOf(1000L, (SystemClock.elapsedRealtimeNanos() - originNanos) / 1_000_000L)
        val project = activeProject
        var resultPath = ""
        if (project != null) {
            val id = project.getString("id")
            val mediaDir = storage.mediaDir(id)
            val screenFile = screenFileRef ?: File(mediaDir, "screen.mp4")
            val hasValidScreen = screenFile.exists() && screenFile.length() > 0L
            val bytes = mediaDir.listFiles()?.sumOf { it.length() } ?: 0L
            project.put("duration", durationMs)
            project.put("bytes", bytes)
            project.put("status", "ready")
            project.put("flattened", !hasValidScreen)
            project.put("modified", System.currentTimeMillis() / 1000.0)
            project.getJSONObject("edit").put(
                "ranges",
                JSONArray().put(JSONArray().put(0).put(durationMs)),
            )
            storage.saveAtomic(project)
            resultPath = if (hasValidScreen) {
                screenFile.absolutePath
            } else {
                File(mediaDir, "camera.mp4").absolutePath
            }
            activeProject = null
            screenFileRef = null
        }
        val result = RecordingResult(path = resultPath, durationMs = durationMs)
        emitState(RecorderState.PLAYBACK)
        scope.launch {
            try { flutterApi?.onRecordingCompleted(result) } catch (_: Exception) {}
        }
        return result
    }

    fun status(): RecordingStatus = RecordingStatus(
        state = state,
        durationMs = if (state == RecorderState.RECORDING) {
            (SystemClock.elapsedRealtimeNanos() - originNanos) / 1_000_000L
        } else 0L,
        textureId = textureEntry?.id(),
    )

    fun dispose() {
        if (state == RecorderState.RECORDING) {
            stopRecordingInternal()
        }
        stopPreview()
        textureEntry?.release()
        textureEntry = null
    }
}
