# 02 — Platform Service Interfaces

All platform-independent contracts live in [services.dart](file:///Users/navneetprajapati/experiment/me/sr_tool/lib/core/platform/services.dart) and [capabilities.dart](file:///Users/navneetprajapati/experiment/me/sr_tool/lib/core/platform/capabilities.dart).

## Defined Contracts
- `PermissionService`, `DeviceDiscoveryService`
- `ScreenCaptureService`, `CameraCaptureService`, `MicrophoneCaptureService`
- `MediaCaptureEngine`, `MediaRecordingService`
- `MediaPlaybackService`, `VideoCompositionService`, `VideoExportService`
- `VideoFrameExtractionService`, `AudioAnalysisService`, `SilenceDetectionService`
- `ProjectStorageService`, `FileAccessService`, `McpTransportService`
- `PlatformCapabilitiesService`

## Injection Point
`platformBundleProvider` in `lib/core/platform/platform_selection.dart` selects `native_backend.dart` on macOS/Android and `web_backend.dart` on Web. UI tests override `platformBundleProvider` with fakes for deterministic verification.
