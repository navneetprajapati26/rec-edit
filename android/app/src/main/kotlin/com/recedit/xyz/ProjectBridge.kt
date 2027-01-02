package com.recedit.xyz

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.view.TextureRegistry
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.UUID

class RecorderBridge(
    private val context: Context,
    private val permissions: PermissionManager,
    private val discovery: DeviceDiscoveryManager,
    private val recorder: RecordingManager,
    private val flutterApi: RecorderFlutterApi?,
) : RecorderHostApi {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(Dispatchers.Main)
    private var timerTask: Runnable? = null
    private var tick = 0L

    override fun getSystemInformation(): SystemInformation = SystemInformation(
        macOSVersion = "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
        deviceName = "${Build.MANUFACTURER} ${Build.MODEL}",
        processorArchitecture = Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64",
        availableDisplayCount = 1L,
    )

    override fun getNativeVersion(): String = "1.5.0-android"

    override fun checkPermissions(): RecorderPermissions = permissions.checkPermissions()

    override suspend fun requestPermission(kind: PermissionKind): PermissionStatus {
        val deferred = CompletableDeferred<PermissionStatus>()
        if (kind == PermissionKind.SCREEN_RECORDING) {
            permissions.onProjectionResult = { granted ->
                deferred.complete(if (granted) PermissionStatus.GRANTED else PermissionStatus.DENIED)
            }
        } else {
            permissions.onRuntimePermissionResult = { k, status ->
                if (k == kind) deferred.complete(status)
            }
        }
        mainHandler.post {
            permissions.requestPermission(kind, when (kind) {
                PermissionKind.CAMERA -> 1001
                PermissionKind.MICROPHONE -> 1002
                PermissionKind.SCREEN_RECORDING -> 1003
            })
        }
        return deferred.await()
    }

    override suspend fun getCameras(): List<CameraDevice> = discovery.getCameras()
    override suspend fun getMicrophones(): List<MicrophoneDevice> = discovery.getMicrophones()
    override suspend fun getDisplays(): List<DisplayDevice> = discovery.getDisplays()
    override suspend fun getWindows(): List<WindowDevice> = emptyList()
    override suspend fun refreshDevices(): DeviceInventory = discovery.refresh()

    override suspend fun startPreview(configuration: RecordingConfiguration): Long =
        withContext(Dispatchers.Main) { recorder.startPreview(configuration) }

    override suspend fun stopPreview() = withContext(Dispatchers.Main) { recorder.stopPreview() }

    override suspend fun updatePreviewLayout(layoutJson: String) {}

    override suspend fun updatePreviewScript(scriptText: String?) =
        withContext(Dispatchers.Main) { recorder.updatePreviewScript(scriptText) }

    override suspend fun startRecording() = withContext(Dispatchers.Main) { recorder.startRecording() }

    override suspend fun stopRecording(): RecordingResult =
        withContext(Dispatchers.IO) { recorder.stopRecordingInternal() }

    override suspend fun getRecordingStatus(): RecordingStatus = recorder.status()

    override suspend fun getCurrentRecording(): RecordingResult? = null

    override suspend fun disposeRecorder() = withContext(Dispatchers.Main) { recorder.dispose() }

    override suspend fun controlPlayer(command: PlayerCommand) {}

    override fun startTestTimer() {
        stopTestTimer()
        tick = 0L
        val r = object : Runnable {
            override fun run() {
                tick++
                scope.launch {
                    try { flutterApi?.onTimerTick(tick) } catch (_: Exception) {}
                }
                mainHandler.postDelayed(this, 1000)
            }
        }
        timerTask = r
        mainHandler.postDelayed(r, 1000)
    }

    override fun stopTestTimer() {
        timerTask?.let { mainHandler.removeCallbacks(it) }
        timerTask = null
    }
}

class ProjectBridge(
    textures: TextureRegistry,
    private val storage: ProjectStorageService,
    private val analysis: AudioAnalysisService,
    private val exporter: VideoExportService,
) : ProjectApi {
    val player = AndroidPlayerSession(textures)
    private var openProject: JSONObject? = null
    private var savedRevision = 0L

    private fun sourceOffset(project: JSONObject, kind: String): Long {
        val sources = project.optJSONArray("sources") ?: return 0L
        for (i in 0 until sources.length()) {
            val s = sources.optJSONObject(i) ?: continue
            if (s.optString("kind") == kind) return s.optLong("offsetMs", 0L)
        }
        return 0L
    }

    override suspend fun sampleFrames(
        id: String,
        editJson: String,
        source: String,
        times: List<Long>,
        width: Long,
        height: Long,
        png: Boolean,
        quality: Double,
        measure: Boolean,
    ): List<FrameSample> = withContext(Dispatchers.IO) {
        val file = storage.findSourceFile(id, if (source == "webcam") "camera" else "screen")
            ?: return@withContext emptyList()
        val retriever = MediaMetadataRetriever()
        val samples = mutableListOf<FrameSample>()
        try {
            retriever.setDataSource(file.absolutePath)
            val option = if (width <= 240 && height <= 240) {
                MediaMetadataRetriever.OPTION_CLOSEST_SYNC
            } else {
                MediaMetadataRetriever.OPTION_CLOSEST
            }
            for (t in times) {
                val bmp = retriever.getFrameAtTime(t * 1000L, option)
                    ?: continue
                val ratio = minOf(
                    width.toDouble() / bmp.width,
                    height.toDouble() / bmp.height,
                    1.0,
                )
                val tw = (bmp.width * ratio).toInt().coerceAtLeast(16)
                val th = (bmp.height * ratio).toInt().coerceAtLeast(16)
                val scaled = Bitmap.createScaledBitmap(bmp, tw, th, true)
                val out = ByteArrayOutputStream()
                scaled.compress(
                    if (png) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG,
                    (quality * 100).toInt().coerceIn(10, 100),
                    out,
                )
                samples.add(FrameSample(out.toByteArray(), t, scaled.width.toLong(), scaled.height.toLong(), 0.0))
                if (scaled !== bmp) scaled.recycle()
                bmp.recycle()
            }
        } finally {
            try { retriever.release() } catch (_: Exception) {}
        }
        samples
    }

    override suspend fun previewQuality(height: Long) {}
    override suspend fun exportMetadata(): String = exporter.lastMetadata
    override suspend fun mcpCredential(rotate: Boolean): String =
        UUID.randomUUID().toString().replace("-", "") + UUID.randomUUID().toString().replace("-", "")

    override suspend fun analyzeAudio(request: AudioRequest): List<QuietSection> =
        withContext(Dispatchers.IO) {
            val file = storage.findSourceFile(request.projectId, "microphone")
                ?: return@withContext emptyList()
            analysis.analyzeSilence(request, file)
        }

    override fun analysisProgress(operation: String): Double = analysis.progress(operation)
    override fun cancelAnalysis(operation: String) = analysis.cancel(operation)

    override suspend fun analyzeSpeech(request: SpeechRequest): SpeechResult =
        SpeechResult(
            available = false,
            locale = request.locale ?: "en-US",
            segments = emptyList(),
            reason = "On-device speech recognition is currently supported on macOS.",
        )

    override fun speechProgress(operation: String): Double = 0.0

    override fun cancelSpeech(operation: String) {}

    override suspend fun speechAvailability(): String =
        """{"available":false,"supportsOnDevice":false,"authorizationStatus":"unsupported","reason":"On-device speech recognition is currently supported on macOS."}"""

    override suspend fun previewRanges(id: String, editJson: String?) {
        val p = openProject ?: return
        if (p.optString("id") != id) return
        val nextEdit = if (editJson != null) JSONObject(editJson) else p.getJSONObject("edit")
        withContext(Dispatchers.Main) {
            player.updateEdit(nextEdit, p.optLong("duration", 0L))
        }
    }

    override suspend fun projects(): List<String> = withContext(Dispatchers.IO) { storage.listProjects() }
    override suspend fun manage(id: String, action: LibraryAction, name: String): String =
        withContext(Dispatchers.IO) { storage.manage(id, action, name) }
    override suspend fun updateProjectMetadata(
        id: String, name: String?, description: String?, tags: List<String>?,
    ): String = throw FlutterError("unsupported", "Project metadata updates require macOS.", null)

    override suspend fun setPublishTexts(id: String, json: String?): Unit =
        throw FlutterError("unsupported", "Publishing requires macOS.", null)

    private fun unsupportedThumbnail(): Nothing =
        throw FlutterError("unsupported", "Custom project thumbnails require macOS.", null)

    override suspend fun beginThumbnailUpload(
        projectId: String, mimeType: String, expectedBytes: Long,
    ): String = unsupportedThumbnail()

    override suspend fun appendThumbnailChunk(
        uploadId: String, offset: Long, chunk: ByteArray,
    ): Long = unsupportedThumbnail()

    override suspend fun commitThumbnailUpload(uploadId: String): String = unsupportedThumbnail()
    override suspend fun abortThumbnailUpload(uploadId: String) = Unit
    override suspend fun setThumbnailFromAsset(projectId: String, assetId: String): String = unsupportedThumbnail()
    override suspend fun clearProjectThumbnail(projectId: String): Unit = unsupportedThumbnail()
    override suspend fun getProjectThumbnailPath(projectId: String): String? = null
    override suspend fun exportProjectThumbnail(projectId: String, suggestedName: String): String? = null

    override suspend fun importMovie(): String? = null
    override suspend fun importVisualClip(projectId: String): String? = null
    override suspend fun beginVisualUpload(
        projectId: String,
        mimeType: String,
        expectedBytes: Long,
        label: String?,
    ): String {
        throw FlutterError(
            "unsupported",
            "Staged visual upload is currently supported on macOS.",
            null,
        )
    }

    override suspend fun appendVisualChunk(
        uploadId: String,
        offset: Long,
        chunk: ByteArray,
    ): Long {
        throw FlutterError(
            "unsupported",
            "Staged visual upload is currently supported on macOS.",
            null,
        )
    }

    override suspend fun commitVisualUpload(
        uploadId: String,
        origin: String,
        prompt: String?,
        transcriptRef: String?,
    ): String {
        throw FlutterError(
            "unsupported",
            "Staged visual upload is currently supported on macOS.",
            null,
        )
    }

    override suspend fun abortVisualUpload(uploadId: String) = Unit
    override suspend fun chooseBackground(): String? = null
    override suspend fun backgroundPath(id: String): String = ""
    override suspend fun storage(action: FolderAction): String = storage.storageInfo()
    override fun preferences(): String = storage.getPreferences()
    override fun setPreferences(json: String) = storage.setPreferences(json)

    override suspend fun openProject(id: String): String = withContext(Dispatchers.Main) {
        val project = withContext(Dispatchers.IO) {
            storage.loadProject(id) ?: throw IllegalArgumentException("Project not found")
        }
        openProject = project
        savedRevision = 0L

        val screenFile = storage.findSourceFile(id, "screen")
        val cameraFile = storage.findSourceFile(id, "camera")
        val audioFile = storage.findSourceFile(id, "microphone")

        val textureId = player.open(
            screenFile = screenFile,
            cameraFile = cameraFile,
            audioFile = audioFile,
            screenOffsetMs = sourceOffset(project, "screen"),
            cameraOffsetMs = sourceOffset(project, "camera"),
            audioOffsetMs = sourceOffset(project, "microphone"),
            edit = project.getJSONObject("edit"),
            fallbackDurationMs = project.optLong("duration", 0L),
        )

        JSONObject().apply {
            put("project", project)
            put("texture", textureId)
            put("videoWidth", player.videoWidth)
            put("videoHeight", player.videoHeight)
        }.toString()
    }

    override suspend fun updateEdit(id: String, editJson: String, revision: Long) {
        val p = openProject ?: return
        if (p.optString("id") == id) {
            val nextEdit = JSONObject(editJson)
            p.put("edit", nextEdit)
            p.put("modified", System.currentTimeMillis() / 1000.0)
            savedRevision = revision
            withContext(Dispatchers.Main) {
                player.updateEdit(nextEdit, p.optLong("duration", 0L))
            }
        }
    }

    override suspend fun updateScript(id: String, scriptText: String) {
        withContext(Dispatchers.IO) {
            val project = openProject?.takeIf { it.optString("id") == id }
                ?: storage.loadProject(id)
                ?: return@withContext
            val now = System.currentTimeMillis() / 1000.0
            project.remove("scriptText")
            if (scriptText.trim().isEmpty()) {
                project.remove("script")
            } else {
                project.put(
                    "script",
                    JSONObject()
                        .put("text", scriptText)
                        .put("updatedAt", now)
                        .put("version", 1),
                )
            }
            project.put("modified", now)
            storage.saveAtomic(project)
        }
    }

    override suspend fun saveProject() {
        withContext(Dispatchers.IO) {
            openProject?.let { storage.saveAtomic(it) }
        }
    }

    override suspend fun closeProject() {
        withContext(Dispatchers.Main) {
            player.close()
        }
        openProject = null
    }

    override suspend fun editorCommand(action: EditorAction, value: Double) {
        withContext(Dispatchers.Main) {
            when (action) {
                EditorAction.PLAY_PAUSE -> player.togglePlayPause()
                EditorAction.SEEK -> player.seek(value.toLong())
                EditorAction.RATE -> player.setRate(value)
                EditorAction.MUTE -> player.setMuted(value > 0.5)
                else -> {}
            }
        }
    }

    override suspend fun editorStatus(): String = JSONObject().apply {
        put("position", player.positionMs())
        put("playing", player.playing())
        put("saved", savedRevision)
        put("progress", exporter.progress)
        put("saveError", "")
        put("error", "")
    }.toString()

    override suspend fun thumbnail(id: String, timeMs: Long, generation: Long): String =
        withContext(Dispatchers.IO) {
            val out = File(storage.cacheDir(id), "thumb_${timeMs}_$generation.jpg")
            if (out.exists()) return@withContext out.absolutePath
            val file = storage.findSourceFile(id, "screen") ?: storage.findSourceFile(id, "camera")
                ?: return@withContext ""
            val retriever = MediaMetadataRetriever()
            try {
                retriever.setDataSource(file.absolutePath)
                val tUs = (if (timeMs < 0) 500L else timeMs) * 1000L
                val bmp = retriever.getFrameAtTime(tUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    ?: return@withContext ""
                // Preserve exact source aspect ratio (prevents squished portrait thumbnails).
                val maxDim = 320.0
                val ratio = minOf(maxDim / bmp.width, maxDim / bmp.height, 1.0)
                val tw = (bmp.width * ratio).toInt().coerceAtLeast(16)
                val th = (bmp.height * ratio).toInt().coerceAtLeast(16)
                val scaled = Bitmap.createScaledBitmap(bmp, tw, th, true)
                FileOutputStream(out).use { scaled.compress(Bitmap.CompressFormat.JPEG, 82, it) }
                if (scaled !== bmp) scaled.recycle()
                bmp.recycle()
                out.absolutePath
            } catch (_: Exception) {
                ""
            } finally {
                try { retriever.release() } catch (_: Exception) {}
            }
        }

    override suspend fun waveform(id: String): List<Double> = withContext(Dispatchers.IO) {
        val file = storage.findSourceFile(id, "microphone") ?: return@withContext emptyList()
        analysis.waveform(file)
    }

    override suspend fun exportMovie(options: ExportOptions, name: String): String? =
        withContext(Dispatchers.IO) {
            val project = openProject ?: throw IllegalStateException("Open a project first")
            exporter.export(project.getString("id"), project.getJSONObject("edit").toString(), options, name)
        }

    override suspend fun cancelExport() = exporter.cancel()

    override suspend fun createEmptyProject(
        name: String,
        layoutJson: String?,
        scriptText: String?,
    ): String {
        throw FlutterError(
            "unsupported",
            "Multi-clip projects are currently supported on macOS.",
            null,
        )
    }

    override suspend fun createAiPlaceholder(
        projectId: String,
        label: String,
        durationMs: Long,
        width: Long,
        height: Long,
        prompt: String?,
        scriptBeatRef: String?,
        transcriptRef: String?,
    ): String {
        throw FlutterError(
            "unsupported",
            "Multi-clip projects are currently supported on macOS.",
            null,
        )
    }

    override suspend fun importAsset(projectId: String): String? = null

    override suspend fun importAssets(projectId: String): List<String> = emptyList()

    override suspend fun chooseMediaFolder(folder: MediaFolder): MediaFolderInfo? = null

    override suspend fun mediaFolder(folder: MediaFolder): MediaFolderInfo? = null

    override suspend fun forgetMediaFolder(folder: MediaFolder) {}

    override suspend fun importFolderFiles(): List<FolderFile> = emptyList()

    override suspend fun importFolderFile(
        projectId: String,
        path: String,
        label: String?,
        origin: String,
    ): String = throw FlutterError("unsupported", "Folder import is available on macOS.", null)

    override suspend fun voices(): List<VoiceInfo> = emptyList()

    override suspend fun createVoiceAsset(request: VoiceRequest): String =
        throw FlutterError("unsupported", "Voice clips are available on macOS.", null)

    override suspend fun commitAssetUpload(
        uploadId: String,
        origin: String,
        prompt: String?,
        scriptBeatRef: String?,
        transcriptRef: String?,
        replaceClipId: String?,
    ): String {
        throw FlutterError(
            "unsupported",
            "Multi-clip projects are currently supported on macOS.",
            null,
        )
    }

    override suspend fun revealAsset(projectId: String, assetId: String) {
        throw FlutterError(
            "unsupported",
            "Multi-clip projects are currently supported on macOS.",
            null,
        )
    }

    override suspend fun deleteAsset(projectId: String, assetId: String) {
        throw FlutterError(
            "unsupported",
            "Multi-clip projects are currently supported on macOS.",
            null,
        )
    }

    override suspend fun finalizeRecordedAsset(
        projectId: String,
        assetId: String,
        label: String,
        captureMode: String,
    ): String {
        throw FlutterError(
            "unsupported",
            "Multi-clip projects are currently supported on macOS.",
            null,
        )
    }

    override suspend fun getAssetThumbnail(
        projectId: String,
        assetId: String,
        timeMs: Long,
    ): String? = null

    override suspend fun getAssetWaveform(
        projectId: String,
        assetId: String,
    ): List<Double> = emptyList()

    override suspend fun openAssetPreview(
        projectId: String,
        assetId: String,
    ): String = throw FlutterError(
        "unsupported",
        "Native asset video preview is currently supported on macOS.",
        null,
    )

    override suspend fun assetPreviewCommand(
        action: String,
        value: Double,
    ) = Unit

    override suspend fun assetPreviewStatus(): String =
        """{"positionMs":0,"durationMs":0,"playing":false,"muted":false,"volume":1,"ended":false,"error":""}"""

    override suspend fun closeAssetPreview() = Unit

    fun dispose() {
        player.close()
    }
}
