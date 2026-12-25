# 16 — Android Camera Capture

Implemented in [CameraCaptureService.kt](file:///Users/navneetprajapati/experiment/me/sr_tool/android/app/src/main/kotlin/com/example/sr_tool/CameraCaptureService.kt).

- Uses native `Camera2` on a dedicated `HandlerThread` (`FrameCast-Camera2`).
- Streams live preview directly to a Flutter `TextureRegistry.SurfaceTextureEntry` `Surface` (no pixel copies across Pigeon).
- Simultaneously records an independent H.264 `camera.mp4` via a second `MediaCodec` input `Surface` and `MediaMuxer` when recording starts.
- Device discovery (`DeviceDiscoveryManager.kt`) labels front and rear cameras dynamically.
