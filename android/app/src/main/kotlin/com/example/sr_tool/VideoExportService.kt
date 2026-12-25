package com.example.sr_tool

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.min

/**
 * Exports a composited H.264 MP4 from independent screen/camera recordings using
 * MediaMetadataRetriever + Canvas layout rendering + MediaCodec + MediaMuxer.
 * Saves the finalized output to Android MediaStore (Movies/FrameCast).
 */
class VideoExportService(private val storage: ProjectStorageService) {
    private val cancelled = AtomicBoolean(false)
    @Volatile var progress: Double = 0.0
    @Volatile var lastMetadata: String = "{}"

    fun cancel() {
        cancelled.set(true)
    }

    fun export(
        projectId: String,
        editJson: String,
        options: ExportOptions,
        displayName: String,
    ): String? {
        cancelled.set(false)
        progress = 0.0
        val edit = JSONObject(editJson)
        val layout = edit.optJSONObject("layout") ?: storage.defaultTutorialLayout()
        val ranges = if (!options.rangeJson.isNullOrBlank()) {
            JSONArray(options.rangeJson)
        } else {
            edit.optJSONArray("ranges") ?: JSONArray()
        }
        var totalMs = 0L
        val parsedRanges = mutableListOf<Pair<Long, Long>>()
        for (i in 0 until ranges.length()) {
            val r = ranges.getJSONArray(i)
            val a = r.getLong(0)
            val b = r.getLong(1)
            if (b > a) {
                parsedRanges.add(Pair(a, b))
                totalMs += (b - a)
            }
        }
        if (totalMs <= 0L) throw IllegalArgumentException("Nothing to export")

        val cw = layout.optDouble("width", 1920.0)
        val ch = layout.optDouble("height", 1080.0)
        val factor = options.height.toDouble() / min(cw, ch)
        val outW = (((cw * factor) / 2.0).toInt() * 2).coerceAtLeast(16)
        val outH = (((ch * factor) / 2.0).toInt() * 2).coerceAtLeast(16)
        val fps = options.fps.toInt().coerceIn(1, 60)
        val bitrate = (options.mbps.toInt().coerceIn(1, 80)) * 1_000_000

        val screenFile = storage.findSourceFile(projectId, "screen")
        val cameraFile = storage.findSourceFile(projectId, "camera")
        val audioFile = if (options.omitAudio == true) null else storage.findSourceFile(projectId, "microphone")
        val screenRetriever = screenFile?.let {
            MediaMetadataRetriever().apply { setDataSource(it.absolutePath) }
        }
        val cameraRetriever = cameraFile?.let {
            MediaMetadataRetriever().apply { setDataSource(it.absolutePath) }
        }

        // Prepare optional audio extractor to mux microphone.m4a into exported MP4.
        var audioExtractor: MediaExtractor? = null
        var audioFormat: MediaFormat? = null
        var audioTrackIndex = -1
        if (audioFile != null && audioFile.exists() && audioFile.length() > 0L) {
            try {
                val ex = MediaExtractor()
                ex.setDataSource(audioFile.absolutePath)
                val idx = (0 until ex.trackCount).firstOrNull { i ->
                    ex.getTrackFormat(i).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
                }
                if (idx != null) {
                    ex.selectTrack(idx)
                    audioExtractor = ex
                    audioFormat = ex.getTrackFormat(idx)
                } else {
                    ex.release()
                }
            } catch (_: Exception) {
                audioExtractor = null
            }
        }

        val tmpOut = File(storage.cacheDir(projectId), "export_tmp.mp4")
        if (tmpOut.exists()) tmpOut.delete()

        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, outW, outH).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
        }
        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val inputSurface = codec.createInputSurface()
        codec.start()
        val muxer = MediaMuxer(tmpOut.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var trackIndex = -1
        var muxerStarted = false
        val info = MediaCodec.BufferInfo()

        fun drain(endOfStream: Boolean) {
            if (endOfStream) {
                try { codec.signalEndOfInputStream() } catch (_: Exception) {}
            }
            while (true) {
                val idx = codec.dequeueOutputBuffer(info, if (endOfStream) 10_000 else 0)
                when {
                    idx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        if (!muxerStarted) {
                            trackIndex = muxer.addTrack(codec.outputFormat)
                            if (audioFormat != null) {
                                audioTrackIndex = muxer.addTrack(audioFormat!!)
                            }
                            muxer.start()
                            muxerStarted = true
                        }
                    }
                    idx >= 0 -> {
                        val buf = codec.getOutputBuffer(idx)!!
                        if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) info.size = 0
                        if (info.size > 0 && muxerStarted) {
                            buf.position(info.offset)
                            buf.limit(info.offset + info.size)
                            muxer.writeSampleData(trackIndex, buf, info)
                        }
                        codec.releaseOutputBuffer(idx, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                    }
                    else -> break
                }
            }
        }

        try {
            val totalFrames = maxOf(1, ((totalMs * fps) / 1000L).toInt())
            val bgColor = parseHex(layout.optString("color", "0D1721"))
            val scale = min(outW / cw, outH / ch).toFloat()

            for (i in 0 until totalFrames) {
                if (cancelled.get()) return null
                val editedMs = (i * 1000L) / fps
                val srcMs = mapSourceMs(parsedRanges, editedMs)
                val canvas = inputSurface.lockCanvas(null)
                canvas.drawColor(bgColor)
                screenRetriever?.getFrameAtTime(srcMs * 1000L, MediaMetadataRetriever.OPTION_CLOSEST)?.let { bmp ->
                    drawLayer(canvas, bmp, layout.optJSONObject("screen"), scale)
                    bmp.recycle()
                }
                cameraRetriever?.getFrameAtTime(srcMs * 1000L, MediaMetadataRetriever.OPTION_CLOSEST)?.let { bmp ->
                    drawLayer(canvas, bmp, layout.optJSONObject("camera"), scale)
                    bmp.recycle()
                }
                inputSurface.unlockCanvasAndPost(canvas)
                drain(false)
                progress = (i + 1).toDouble() / totalFrames
            }
            drain(true)
            // Mux retained microphone audio samples cleanly into exported MP4.
            if (muxerStarted && audioExtractor != null && audioTrackIndex >= 0 && !cancelled.get()) {
                val buf = ByteBuffer.allocate(256 * 1024)
                val aInfo = MediaCodec.BufferInfo()
                var outTimeOffsetUs = 0L
                for ((startMs, endMs) in parsedRanges) {
                    val startUs = startMs * 1000L
                    val endUs = endMs * 1000L
                    audioExtractor.seekTo(startUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                    while (!cancelled.get()) {
                        val size = audioExtractor.readSampleData(buf, 0)
                        if (size < 0) break
                        val sampleUs = audioExtractor.sampleTime
                        if (sampleUs > endUs) break
                        if (sampleUs >= startUs) {
                            aInfo.offset = 0
                            aInfo.size = size
                            aInfo.presentationTimeUs = outTimeOffsetUs + (sampleUs - startUs)
                            aInfo.flags = 0
                            muxer.writeSampleData(audioTrackIndex, buf, aInfo)
                        }
                        audioExtractor.advance()
                    }
                    outTimeOffsetUs += (endUs - startUs)
                }
            }
        } finally {
            try { audioExtractor?.release() } catch (_: Exception) {}
            try { screenRetriever?.release() } catch (_: Exception) {}
            try { cameraRetriever?.release() } catch (_: Exception) {}
            try { inputSurface.release() } catch (_: Exception) {}
            try { codec.stop() } catch (_: Exception) {}
            try { codec.release() } catch (_: Exception) {}
            if (muxerStarted) {
                try { muxer.stop() } catch (_: Exception) {}
            }
            try { muxer.release() } catch (_: Exception) {}
        }

        if (cancelled.get() || !tmpOut.exists() || tmpOut.length() == 0L) {
            tmpOut.delete()
            return null
        }

        val galleryUri = storage.saveToGallery(tmpOut, displayName)
        lastMetadata = JSONObject().apply {
            put("path", galleryUri)
            put("width", outW)
            put("height", outH)
            put("fps", fps)
            put("bytes", tmpOut.length())
            put("durationMs", totalMs)
            put("format", "MP4 (H.264)")
        }.toString()
        tmpOut.delete()
        progress = 1.0
        return galleryUri
    }

    private fun mapSourceMs(ranges: List<Pair<Long, Long>>, editedMs: Long): Long {
        var offset = editedMs
        for ((a, b) in ranges) {
            val len = b - a
            if (offset < len) return a + offset
            offset -= len
        }
        return ranges.last().second
    }

    private fun drawLayer(canvas: Canvas, bmp: Bitmap, layer: JSONObject?, scale: Float) {
        if (layer == null || !layer.optBoolean("visible", true)) return
        val x = layer.optDouble("x", 0.0).toFloat() * scale
        val y = layer.optDouble("y", 0.0).toFloat() * scale
        val w = layer.optDouble("width", 1920.0).toFloat() * scale
        val h = layer.optDouble("height", 1080.0).toFloat() * scale
        val fill = layer.optBoolean("fill", false)
        val rect = RectF(x, y, x + w, y + h)
        val shape = layer.optString("shape", "rounded")
        val radius = layer.optDouble("radius", 32.0).toFloat() * scale
        val path = Path()
        when (shape) {
            "circle" -> path.addOval(rect, Path.Direction.CW)
            "rectangle" -> path.addRect(rect, Path.Direction.CW)
            else -> path.addRoundRect(rect, radius, radius, Path.Direction.CW)
        }
        // Compute proper aspect-fit or aspect-fill destination rectangle (no distortion!).
        val srcAspect = bmp.width.toFloat() / maxOf(1, bmp.height).toFloat()
        val dstAspect = w / maxOf(1f, h)
        var dx = x
        var dy = y
        var dw = w
        var dh = h
        if (fill) {
            if (srcAspect > dstAspect) {
                dw = h * srcAspect
                dx = x + (w - dw) / 2f
            } else {
                dh = w / srcAspect
                dy = y + (h - dh) / 2f
            }
        } else {
            if (srcAspect > dstAspect) {
                dh = w / srcAspect
                dy = y + (h - dh) / 2f
            } else {
                dw = h * srcAspect
                dx = x + (w - dw) / 2f
            }
        }
        val dstRect = RectF(dx, dy, dx + dw, dy + dh)
        canvas.save()
        canvas.clipPath(path)
        canvas.drawColor(parseHex(layer.optString("matte", "0D1721")))
        canvas.drawBitmap(bmp, null, dstRect, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
        canvas.restore()
        val border = layer.optDouble("border", 0.0).toFloat() * scale
        if (border > 0f) {
            val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = border
                color = parseHex(layer.optString("borderColor", "FFFFFF"))
            }
            canvas.drawPath(path, stroke)
        }
    }

    private fun parseHex(hex: String): Int = try {
        val clean = hex.removePrefix("#")
        Color.parseColor("#$clean")
    } catch (_: Exception) {
        Color.rgb(13, 23, 33)
    }
}
