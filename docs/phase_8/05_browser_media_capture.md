# 05 — Browser Media Capture

Implemented in [framecast_media.js](file:///Users/navneetprajapati/experiment/me/sr_tool/web/framecast_media.js).

- **Screen**: `navigator.mediaDevices.getDisplayMedia({ video: { frameRate: { ideal: 30 }, cursor: 'always' }, audio: includeSystemAudio })`. Always requires a direct user gesture and shows the browser's native picker (display / window / tab).
- **Camera**: `navigator.mediaDevices.getUserMedia({ video: { height: { ideal: 720 }, frameRate: { ideal: 30 } }, audio: false })`.
- **Microphone**: Captured independently once with `echoCancellation`, `noiseSuppression`, and `sampleRate: 48000`. Metered using Web Audio API `AnalyserNode`.
- **Codec Negotiation**: Uses `MediaRecorder.isTypeSupported()` preferring VP9/VP8 WebM or H.264 MP4 for video, and Opus WebM or AAC MP4 for audio.
- **Track Termination**: Attaches `track.onended` handlers so clicking the browser's "Stop Sharing" button cleanly marks interruptions and updates preview.
