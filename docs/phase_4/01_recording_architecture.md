# 1. One preview and recording pipeline

A second renderer could produce different framing or timing from the preview. FrameCast renders once in Swift. Flutter handles controls and displays the result.

```mermaid
flowchart LR
  UI[StudioScreen] --> Controller[RecordingController]
  Controller <-->|Pigeon| Bridge[RecorderBridge]
  Bridge --> Manager[RecordingManager]
  Manager --> Screen[ScreenCaptureManager]
  Manager --> AV[CameraCaptureManager]
  Screen --> Sync[FrameSynchronizer]
  AV --> Sync
  Sync --> CI[VideoCompositor]
  CI -->|same buffer| Texture[PreviewTexture]
  CI -->|same buffer| Writer[VideoWriter]
  Sync -->|timestamped PCM| Writer
  Writer -->|validated MOV| Player[MovieView]
```

Start with lib/features/studio/studio_screen.dart. The studio watches the existing Riverpod developerControllerProvider. DeveloperController inherits the recording commands and event handlers in recording_controller.dart. One receiver owns both sets of Pigeon callbacks. The original timer remains available in Developer tools.

In macos/Runner, MainFlutterWindow.swift registers RecorderBridge.swift. Its startPreview method forwards the selected IDs to Media/Recording/RecordingManager.swift. Swift's async throws means a method can suspend and fail. The caller writes try await. A waiting call leaves the main actor available to update the UI.

The manager owns a set of services per preview. AVFoundation supplies two inputs and ScreenCaptureKit supplies one. The render queue samples them independently of Flutter's frame rate. When a recording finishes the manager releases those services, validates the tracks and supplies the URL to AVKit.

## Debug the boundary

Read getRecordingStatus before investigating a blank preview. Preparing means the compositor has yet to publish a complete frame. Previewing with a blank widget points to texture registration or notification. A failure before preparing suggests the selection, platform channel or command guard. Compare the debug log counters described in chapter 12.
