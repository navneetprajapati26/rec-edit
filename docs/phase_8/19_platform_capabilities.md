# 19 — Platform Capabilities

Centralized in [capabilities.dart](file:///Users/navneetprajapati/experiment/me/sr_tool/lib/core/platform/capabilities.dart) and surfaced via `platformCapabilitiesProvider` in Settings.

| Capability | macOS | Web | Android |
| --- | --- | --- | --- |
| Screen Capture | ScreenCaptureKit | `getDisplayMedia` | `MediaProjection` |
| Camera Capture | AVFoundation | `getUserMedia` | `Camera2` |
| Microphone | AVFoundation | `getUserMedia` + Web Audio | `AudioRecord` |
| Storage | App Support / Custom Folder | OPFS + IndexedDB / FS Access | App Files + MediaStore |
| Export | AVAssetReader/Writer MP4 (H.264/HEVC) | WebCodecs MP4 (or WebM fallback) | MediaCodec MP4 (H.264) |
| MCP Transport | Embedded Loopback HTTP + Bridge | Authenticated WebSocket Bridge | Embedded HTTP + Bridge |
| Background Recording | Supported while minimized | Supported across tab switches | Foreground service notification |
