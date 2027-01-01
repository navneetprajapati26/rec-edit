# 01 — Cross-Platform Architecture

RECedit shares a single Flutter codebase across **macOS**, **Web**, and **Android**. Platform-specific code is strictly isolated behind Dart conditional imports (`dart.library.js_interop`).

```mermaid
flowchart TD
  UI["Shared Responsive Flutter UI (Library / Studio / Editor / Settings)"]
  RP["Riverpod State & Editing Models (WorkspaceNotifier, EditorController, McpNotifier)"]
  PS["platform_selection.dart (Conditional Import Boundary)"]
  NAT["native_backend.dart (Pigeon Host APIs)"]
  WEB["web_backend.dart (dart:js_interop)"]
  MAC["macOS Swift (ScreenCaptureKit, AVFoundation, Core Image)"]
  AND["Android Kotlin (MediaProjection, Camera2, AudioRecord, MediaCodec)"]
  BRW["Browser APIs (MediaRecorder, WebCodecs, Web Audio, OPFS, IndexedDB)"]

  UI --> RP
  RP --> PS
  PS --> NAT
  PS --> WEB
  NAT --> MAC
  NAT --> AND
  WEB --> BRW
```

## Key Design Rules
- Only 4 files in `lib/` import `dart:io`: `native_backend.dart`, `media_widgets_io.dart`, `server_io.dart`, and `bridge_client_io.dart`.
- Generated Pigeon classes (`RecorderHostApi`, `ProjectApi`) remain intact for macOS Swift and Android Kotlin; `WebRecorderHostApi` and `WebProjectApi` implement those exact contracts in pure Dart + `dart:js_interop`.
- Shared editing logic (`edit_model.dart`, `commands.dart`, `proposal.dart`, `portable_project.dart`) never depends on OS paths or platform plugins.
