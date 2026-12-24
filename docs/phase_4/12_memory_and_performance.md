# 12. Reviewing a recording session

The main risks are retaining producer-owned surfaces, blocking the UI and letting encoder delays accumulate.

| Resource | Owner and limit |
| --- | --- |
| Capture session | CameraCaptureManager owns one session with two input devices. Dedicated callbacks feed the synchronizer. |
| Screen stream | ScreenCaptureManager owns one SCStream and cancels its availability monitor on stop. |
| Input buffers | FrameSynchronizer keeps up to four camera images, three screen images and 32 microphone buffers. |
| Composed output | VideoCompositor reuses CIContext, background and two masks. The pool allocation threshold is nine images. |
| Preview | PreviewTexture keeps one latest buffer and coalesces platform notifications. The engine retains its own reference. |
| Encoding | VideoWriter checks input readiness on the serial render queue and reports errors before handing off the file. |
| Playback | PlayerFactory keeps a weak MovieView reference. The view releases its player and observers. |

FrameSynchronizer uses @unchecked Sendable. This places the concurrency proof on the author. Producers access input collections through the lock. Timer state, composition and writer mutation belong to the serial queue. Do not hold the lock during Core Image rendering. autoreleasepool drains temporary Objective-C objects at each tick. Weak captures in timers and observers break ownership cycles.

## Diagnose performance

Run the debug build and inspect Console for the FrameCast process. Every five seconds the log reports camera, screen, composed and written FPS. Input overflow, pool pressure and skipped deadlines contribute to drops. The writer counter tracks input readiness drops. The timing difference is latest audio PTS minus video PTS in seconds. The file location is logged when writing starts.

Compare a static desktop, scrolling code, minimized recording and repeated preview cycles. A static screen may have a low input rate. A low composed rate under motion points to GPU load or pool pressure. Written FPS below composed FPS suggests encoder pressure. Use Instruments Allocations to look for continuing growth across sessions and Time Profiler to inspect queue load. Activity assertions limit App Nap during live work. Sleep and forced termination remain possible. Real hardware throughput and long-duration drift require measurement.
