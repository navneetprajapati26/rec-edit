# 17 — Android Video Encoding

- **Screen**: H.264 (`video/avc`) `COLOR_FormatSurface`, 8 Mbps (1080p+) / 4.5 Mbps (<1080p), 30 fps, 2 s I-frame interval.
- **Camera**: H.264 (`video/avc`) `COLOR_FormatSurface`, 3 Mbps, 30 fps, 2 s I-frame interval.
- **Audio** (`AudioCaptureService.kt`): `AudioRecord` 48 kHz mono PCM16 -> `MediaCodec` AAC-LC 128 kbps -> `microphone.m4a`, with real-time RMS level callbacks to Flutter.
- All three sources share a monotonic `SystemClock.elapsedRealtimeNanos()` origin and record individual `offsetMs` in `project.json`.
