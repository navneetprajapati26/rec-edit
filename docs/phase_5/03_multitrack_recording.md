# 3. Recording three tracks

Start in Media/Recording/FrameSynchronizer.swift. The Phase 4 producers still deliver timestamped images and PCM. CameraCaptureManager uses one AVFoundation session for camera and microphone. ScreenCaptureManager uses the selected SCContentFilter, excludes FrameCast on display capture and preserves the cursor.

The synchronizer converts both clocks to host time, selects samples on a 30 Hz grid and holds the last complete desktop during static content. Its input lock protects bounded arrays. The serial render queue owns writer mutation. The screen and camera sizes come from actual buffers. The recording resolution preference caps screen capture. Camera capture still prefers 720p.

```mermaid
flowchart LR
  Capture[Camera and desktop] --> Scheduler[FrameSynchronizer]
  Scheduler --> Preview[LayerRenderer and Flutter texture]
  Scheduler --> Desktop[H.264 screen input]
  Scheduler --> Camera[H.264 camera input]
  Audio[Timestamped PCM] --> AAC[AAC input]
  Desktop --> MOV[sources.mov]
  Camera --> MOV
  AAC --> MOV
```

VideoWriter.swift uses two AVAssetWriterInputPixelBufferAdaptors on the same writer. Both pictures get the same output tick. The source buffers retain their independent content. The writer uses one startSession epoch. firstSampleOffsets records the selected inputs' original host-time offsets from this epoch. A static desktop may predate the start. trackOffsets describes the stored media timeline. Audio retains its converted sample time. The editor uses the movie's timing directly, avoiding double application of offsets.

If either video input is busy, that tick is skipped as a pair. Repeated stalls trigger the existing timeout. Inspect debug FPS, drops and A/V timing under motion. Verify long takes and memory on actual hardware. Two H.264 encoders can cost more bandwidth and power than the Phase 4 writer.
