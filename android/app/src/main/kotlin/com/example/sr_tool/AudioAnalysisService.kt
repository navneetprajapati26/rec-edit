package com.example.sr_tool

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.log10
import kotlin.math.sqrt

/**
 * Streaming local audio waveform & silence analyzer using MediaExtractor + MediaCodec.
 */
class AudioAnalysisService {
    private val progressMap = ConcurrentHashMap<String, Double>()
    private val cancelledSet = ConcurrentHashMap.newKeySet<String>()

    fun progress(operation: String): Double = progressMap[operation] ?: 1.0

    fun cancel(operation: String) {
        cancelledSet.add(operation)
    }

    fun waveform(audioFile: File, buckets: Int = 240): List<Double> {
        if (!audioFile.exists() || audioFile.length() == 0L) return emptyList()
        val peaks = mutableListOf<Double>()
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(audioFile.absolutePath)
            val trackIdx = (0 until extractor.trackCount).firstOrNull { i ->
                extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return emptyList()
            val format = extractor.getTrackFormat(trackIdx)
            val mime = format.getString(MediaFormat.KEY_MIME) ?: return emptyList()
            extractor.selectTrack(trackIdx)
            codec = MediaCodec.createDecoderByType(mime).apply {
                configure(format, null, null, 0)
                start()
            }
            val info = MediaCodec.BufferInfo()
            val energies = mutableListOf<Double>()
            var eos = false
            while (!eos) {
                val inIdx = codec.dequeueInputBuffer(5000)
                if (inIdx >= 0) {
                    val buf = codec.getInputBuffer(inIdx)!!
                    val size = extractor.readSampleData(buf, 0)
                    if (size < 0) {
                        codec.queueInputBuffer(inIdx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        eos = true
                    } else {
                        codec.queueInputBuffer(inIdx, 0, size, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
                val outIdx = codec.dequeueOutputBuffer(info, 5000)
                if (outIdx >= 0) {
                    val buf = codec.getOutputBuffer(outIdx)!!
                    if (info.size > 1) {
                        var sum = 0.0
                        val samples = info.size / 2
                        for (i in 0 until samples step 4) {
                            val lo = buf.get(info.offset + i * 2).toInt() and 0xff
                            val hi = buf.get(info.offset + i * 2 + 1).toInt()
                            val v = ((hi shl 8) or lo).toShort() / 32768.0
                            sum += v * v
                        }
                        energies.add(minOf(1.0, sum / maxOf(1, samples / 4) * 4.0))
                    }
                    codec.releaseOutputBuffer(outIdx, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
            if (energies.isEmpty()) return emptyList()
            val step = maxOf(1, energies.size / buckets)
            var i = 0
            while (i < energies.size && peaks.size < buckets) {
                val end = minOf(energies.size, i + step)
                peaks.add(energies.subList(i, end).maxOrNull() ?: 0.0)
                i += step
            }
        } catch (_: Exception) {
            return emptyList()
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            try { codec?.release() } catch (_: Exception) {}
            extractor.release()
        }
        return peaks
    }

    fun analyzeSilence(request: AudioRequest, audioFile: File): List<QuietSection> {
        val op = request.operation
        progressMap[op] = 0.0
        cancelledSet.remove(op)
        val quiet = mutableListOf<QuietSection>()
        try {
            val peaks = waveform(audioFile, 400)
            if (peaks.isEmpty()) return emptyList()
            val totalDuration = request.spans.maxOfOrNull { it.end } ?: 1L
            val bucketMs = maxOf(1L, totalDuration / peaks.size)
            var runStart: Long? = null
            var dbSum = 0.0
            var dbCount = 0
            for (span in request.spans) {
                var t = span.start
                while (t < span.end) {
                    if (cancelledSet.contains(op)) return emptyList()
                    val idx = ((t * peaks.size) / maxOf(1L, totalDuration)).toInt().coerceIn(0, peaks.size - 1)
                    val rms = sqrt(peaks[idx])
                    val db = if (rms > 1e-6) 20.0 * log10(rms) else -90.0
                    if (db < request.threshold) {
                        if (runStart == null) { runStart = t; dbSum = 0.0; dbCount = 0 }
                        dbSum += db
                        dbCount++
                    } else if (runStart != null) {
                        val dur = t - runStart
                        if (dur >= request.minimum) {
                            val cs = runStart + request.before
                            val ce = t - request.after - request.pause
                            if (ce > cs) {
                                quiet.add(QuietSection(runStart, t, dur, dbSum / maxOf(1, dbCount), cs, ce))
                            }
                        }
                        runStart = null
                    }
                    t += bucketMs
                    progressMap[op] = minOf(1.0, t.toDouble() / maxOf(1L, totalDuration))
                }
            }
            progressMap[op] = 1.0
        } finally {
            cancelledSet.remove(op)
        }
        return quiet
    }
}
