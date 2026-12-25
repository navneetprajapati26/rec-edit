# 14 — Android MediaProjection

Implemented in [ScreenCaptureService.kt](file:///Users/navneetprajapati/experiment/me/sr_tool/android/app/src/main/kotlin/com/example/sr_tool/ScreenCaptureService.kt) and [PermissionManager.kt](file:///Users/navneetprajapati/experiment/me/sr_tool/android/app/src/main/kotlin/com/example/sr_tool/PermissionManager.kt).

- Uses Android's official `MediaProjectionManager.createScreenCaptureIntent()` consent flow in `MainActivity`.
- Single-use consent tokens are cleared immediately after consumption on Android 14+ (API 34+).
- Registers `MediaProjection.Callback.onStop()` to safely finalize `screen.mp4` when the user or OS revokes capture.
- Creates a `VirtualDisplay` feeding a hardware `MediaCodec` H.264 input `Surface` into `MediaMuxer`.
