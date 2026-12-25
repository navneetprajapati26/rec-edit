package com.example.sr_tool

import android.graphics.SurfaceTexture
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Surface
import io.flutter.view.TextureRegistry
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.math.abs

/**
 * Real synchronized Android multi-layer playback engine rendering BOTH screen.mp4
 * and camera.mp4 onto independent Flutter SurfaceTextures, plus synchronized
 * microphone.m4a audio. Flutter composites both textures live using the shared
 * layout JSON (so switching to Mobile Reels / Shorts 9:16, dragging, resizing,
 * rounding corners, and cutting work together smoothly at 60 fps).
 */
class AndroidPlayerSession(
    private val textures: TextureRegistry,
) {
    private val mainHandler = Handler(Looper.getMainLooper())

    private var screenEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var screenSurface: Surface? = null
    private var screenPlayer: MediaPlayer? = null
    private var screenPrepared = false

    private var cameraEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var cameraSurface: Surface? = null
    private var cameraPlayer: MediaPlayer? = null
    private var cameraPrepared = false

    private var audioPlayer: MediaPlayer? = null

    private var ranges: List<Pair<Long, Long>> = emptyList()
    private var editedDurationMs: Long = 0L
    private var screenOffsetMs: Long = 0L
    private var cameraOffsetMs: Long = 0L
    private var audioOffsetMs: Long = 0L
    private var currentEditedMs: Long = 0L
    private var volume: Float = 1.0f
    private var editMuted: Boolean = false
    private var previewMuted: Boolean = false
    private var playbackRate: Float = 1.0f
    private var isPlaying: Boolean = false
    private var tickRunnable: Runnable? = null

    @Volatile var screenWidth: Int = 1280
        private set
    @Volatile var screenHeight: Int = 720
        private set
    @Volatile var cameraWidth: Int = 720
        private set
    @Volatile var cameraHeight: Int = 1280
        private set

    fun screenTextureId(): Long? = screenEntry?.id()
    fun cameraTextureId(): Long? = cameraEntry?.id()

    // Compatibility helpers for single-texture callers.
    val videoWidth: Int get() = if (screenEntry != null) screenWidth else cameraWidth
    val videoHeight: Int get() = if (screenEntry != null) screenHeight else cameraHeight

    private fun inspectVideoSize(file: File): Pair<Int, Int> {
        return try {
            val retriever = MediaMetadataRetriever()
            retriever.setDataSource(file.absolutePath)
            val rawW = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 1280
            val rawH = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 720
            val rot = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            retriever.release()
            if (rot == 90 || rot == 270) Pair(rawH, rawW) else Pair(rawW, rawH)
        } catch (_: Exception) {
            Pair(1280, 720)
        }
    }

    private fun createVideoTrack(
        file: File,
        isScreen: Boolean,
        offsetMs: Long,
    ): Triple<TextureRegistry.SurfaceTextureEntry, Surface, MediaPlayer> {
        val (dispW, dispH) = inspectVideoSize(file)
        if (isScreen) {
            screenWidth = dispW
            screenHeight = dispH
        } else {
            cameraWidth = dispW
            cameraHeight = dispH
        }
        val entry = textures.createSurfaceTexture()
        val st: SurfaceTexture = entry.surfaceTexture()
        st.setDefaultBufferSize(dispW, dispH)
        val surface = Surface(st)
        val player = MediaPlayer().apply {
            setDataSource(file.absolutePath)
            setSurface(surface)
            setVolume(0f, 0f)
            isLooping = false
            setOnPreparedListener { mp ->
                if (isScreen) screenPrepared = true else cameraPrepared = true
                val target = maxOf(0L, sourceAtEdited(currentEditedMs) - offsetMs)
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        mp.seekTo(target, MediaPlayer.SEEK_CLOSEST)
                    } else {
                        mp.seekTo(target.toInt())
                    }
                } catch (_: Exception) {}
            }
            setOnCompletionListener {
                if (isScreen || screenPlayer == null) {
                    this@AndroidPlayerSession.isPlaying = false
                    stopTicker()
                    try { cameraPlayer?.pause() } catch (_: Exception) {}
                    try { audioPlayer?.pause() } catch (_: Exception) {}
                }
            }
            prepareAsync()
        }
        return Triple(entry, surface, player)
    }

    fun open(
        screenFile: File?,
        cameraFile: File?,
        audioFile: File?,
        screenOffsetMs: Long,
        cameraOffsetMs: Long,
        audioOffsetMs: Long,
        edit: JSONObject,
        fallbackDurationMs: Long,
    ): Long {
        close()
        this.screenOffsetMs = screenOffsetMs
        this.cameraOffsetMs = cameraOffsetMs
        this.audioOffsetMs = audioOffsetMs
        updateEdit(edit, fallbackDurationMs)

        if (screenFile != null && screenFile.exists() && screenFile.length() > 0L) {
            try {
                val (e, s, p) = createVideoTrack(screenFile, isScreen = true, offsetMs = screenOffsetMs)
                screenEntry = e
                screenSurface = s
                screenPlayer = p
            } catch (_: Exception) {}
        }

        if (cameraFile != null && cameraFile.exists() && cameraFile.length() > 0L) {
            try {
                val (e, s, p) = createVideoTrack(cameraFile, isScreen = false, offsetMs = cameraOffsetMs)
                cameraEntry = e
                cameraSurface = s
                cameraPlayer = p
            } catch (_: Exception) {}
        }

        if (audioFile != null && audioFile.exists() && audioFile.length() > 0L) {
            try {
                audioPlayer = MediaPlayer().apply {
                    setDataSource(audioFile.absolutePath)
                    isLooping = false
                    setOnPreparedListener { applyVolume() }
                    prepareAsync()
                }
            } catch (_: Exception) {
                audioPlayer = null
            }
        } else {
            applyVolume()
        }

        return screenEntry?.id() ?: cameraEntry?.id() ?: 0L
    }

    fun updateEdit(edit: JSONObject, fallbackDurationMs: Long = editedDurationMs) {
        val parsed = mutableListOf<Pair<Long, Long>>()
        val arr = edit.optJSONArray("ranges") ?: JSONArray()
        var total = 0L
        for (i in 0 until arr.length()) {
            val r = arr.optJSONArray(i) ?: continue
            val a = r.optLong(0, 0L)
            val b = r.optLong(1, 0L)
            if (b > a) {
                parsed.add(Pair(a, b))
                total += (b - a)
            }
        }
        if (parsed.isEmpty() && fallbackDurationMs > 0L) {
            parsed.add(Pair(0L, fallbackDurationMs))
            total = fallbackDurationMs
        }
        ranges = parsed
        editedDurationMs = total
        volume = edit.optDouble("volume", 1.0).toFloat().coerceIn(0f, 1f)
        editMuted = edit.optBoolean("muted", false)
        currentEditedMs = currentEditedMs.coerceIn(0L, maxOf(0L, editedDurationMs))
        applyVolume()
    }

    private fun applyVolume() {
        val effective = if (editMuted || previewMuted) 0f else volume
        if (audioPlayer != null) {
            try { audioPlayer?.setVolume(effective, effective) } catch (_: Exception) {}
            try { screenPlayer?.setVolume(0f, 0f) } catch (_: Exception) {}
            try { cameraPlayer?.setVolume(0f, 0f) } catch (_: Exception) {}
        } else {
            try { screenPlayer?.setVolume(effective, effective) } catch (_: Exception) {}
        }
    }

    private fun sourceAtEdited(editedMs: Long): Long {
        if (ranges.isEmpty()) return editedMs
        var offset = editedMs.coerceIn(0L, editedDurationMs)
        for ((a, b) in ranges) {
            val len = b - a
            if (offset < len) return a + offset
            offset -= len
        }
        return ranges.last().second
    }

    private fun editedAtSource(sourceMs: Long): Long? {
        var cursor = 0L
        for ((a, b) in ranges) {
            if (sourceMs in a until b) return cursor + (sourceMs - a)
            cursor += (b - a)
        }
        return if (ranges.isNotEmpty() && sourceMs >= ranges.last().second) cursor else null
    }

    private fun seekPlayer(mp: MediaPlayer?, sourceMs: Long, offsetMs: Long) {
        if (mp == null) return
        val target = maxOf(0L, sourceMs - offsetMs)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                mp.seekTo(target, MediaPlayer.SEEK_CLOSEST)
            } else {
                mp.seekTo(target.toInt())
            }
        } catch (_: Exception) {}
    }

    fun togglePlayPause() {
        if (isPlaying) pause() else play()
    }

    fun play() {
        if (screenPlayer == null && cameraPlayer == null && audioPlayer == null) return
        if (currentEditedMs >= editedDurationMs - 40L && editedDurationMs > 0L) {
            seek(0L)
        }
        val srcMs = sourceAtEdited(currentEditedMs)
        seekPlayer(screenPlayer, srcMs, screenOffsetMs)
        seekPlayer(cameraPlayer, srcMs, cameraOffsetMs)
        seekPlayer(audioPlayer, srcMs, audioOffsetMs)
        applyRate()
        applyVolume()
        try { screenPlayer?.start() } catch (_: Exception) {}
        try { cameraPlayer?.start() } catch (_: Exception) {}
        try { audioPlayer?.start() } catch (_: Exception) {}
        isPlaying = true
        startTicker()
    }

    fun pause() {
        isPlaying = false
        stopTicker()
        try { if (screenPlayer?.isPlaying == true) screenPlayer?.pause() } catch (_: Exception) {}
        try { if (cameraPlayer?.isPlaying == true) cameraPlayer?.pause() } catch (_: Exception) {}
        try { if (audioPlayer?.isPlaying == true) audioPlayer?.pause() } catch (_: Exception) {}
    }

    fun seek(editedMs: Long) {
        currentEditedMs = editedMs.coerceIn(0L, maxOf(0L, editedDurationMs))
        val srcMs = sourceAtEdited(currentEditedMs)
        seekPlayer(screenPlayer, srcMs, screenOffsetMs)
        seekPlayer(cameraPlayer, srcMs, cameraOffsetMs)
        seekPlayer(audioPlayer, srcMs, audioOffsetMs)
    }

    fun setRate(rate: Double) {
        playbackRate = rate.toFloat().coerceIn(0.25f, 3.0f)
        if (isPlaying) applyRate()
    }

    private fun applyRate() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val params = PlaybackParams().apply { speed = playbackRate }
            try { screenPlayer?.playbackParams = params } catch (_: Exception) {}
            try { cameraPlayer?.playbackParams = params } catch (_: Exception) {}
            try { audioPlayer?.playbackParams = params } catch (_: Exception) {}
        }
    }

    fun setMuted(muted: Boolean) {
        previewMuted = muted
        applyVolume()
    }

    private fun startTicker() {
        stopTicker()
        val r = object : Runnable {
            override fun run() {
                if (!isPlaying) return
                val master = if (screenPlayer != null && screenPrepared) screenPlayer else cameraPlayer
                val masterOffset = if (master === screenPlayer) screenOffsetMs else cameraOffsetMs
                if (master != null && (screenPrepared || cameraPrepared)) {
                    val srcMs = master.currentPosition.toLong() + masterOffset
                    val mapped = editedAtSource(srcMs)
                    if (mapped != null) {
                        currentEditedMs = mapped
                        // Sync secondary camera track if drift exceeds 140ms.
                        if (master === screenPlayer) {
                            cameraPlayer?.let { cp ->
                                if (cameraPrepared) {
                                    val expected = maxOf(0L, srcMs - cameraOffsetMs)
                                    if (abs(cp.currentPosition.toLong() - expected) > 140L) {
                                        try { cp.seekTo(expected.toInt()) } catch (_: Exception) {}
                                    }
                                }
                            }
                        }
                        audioPlayer?.let { ap ->
                            val expected = maxOf(0L, srcMs - audioOffsetMs)
                            if (abs(ap.currentPosition.toLong() - expected) > 120L) {
                                try { ap.seekTo(expected.toInt()) } catch (_: Exception) {}
                            }
                        }
                    } else if (srcMs < (ranges.lastOrNull()?.second ?: 0L)) {
                        val nextRange = ranges.firstOrNull { it.first > srcMs }
                        if (nextRange != null) {
                            seekPlayer(screenPlayer, nextRange.first, screenOffsetMs)
                            seekPlayer(cameraPlayer, nextRange.first, cameraOffsetMs)
                            seekPlayer(audioPlayer, nextRange.first, audioOffsetMs)
                        } else {
                            pause()
                            currentEditedMs = editedDurationMs
                            return
                        }
                    } else {
                        pause()
                        currentEditedMs = editedDurationMs
                        return
                    }
                }
                mainHandler.postDelayed(this, 60)
            }
        }
        tickRunnable = r
        mainHandler.postDelayed(r, 60)
    }

    private fun stopTicker() {
        tickRunnable?.let { mainHandler.removeCallbacks(it) }
        tickRunnable = null
    }

    fun playing(): Boolean = isPlaying
    fun positionMs(): Long = currentEditedMs

    fun close() {
        pause()
        screenPrepared = false
        cameraPrepared = false
        try { screenPlayer?.release() } catch (_: Exception) {}
        try { cameraPlayer?.release() } catch (_: Exception) {}
        try { audioPlayer?.release() } catch (_: Exception) {}
        screenPlayer = null
        cameraPlayer = null
        audioPlayer = null
        try { screenSurface?.release() } catch (_: Exception) {}
        try { cameraSurface?.release() } catch (_: Exception) {}
        screenSurface = null
        cameraSurface = null
        try { screenEntry?.release() } catch (_: Exception) {}
        try { cameraEntry?.release() } catch (_: Exception) {}
        screenEntry = null
        cameraEntry = null
    }
}
