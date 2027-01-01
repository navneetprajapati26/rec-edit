# 12. Following a complete tutorial

Start with lib/main.dart, then follow library/presentation/screens/library_screen.dart and studio/presentation/screens/studio_screen.dart under lib/features. The Riverpod workspaceProvider provides project summaries, settings and presets. recordingProvider and setupProvider handle device choices. New recording configurations carry a layout snapshot and a screen resolution limit.

```mermaid
flowchart TD
  Library[Recording library] --> Studio[Studio]
  Studio --> Manager[RecordingManager]
  Manager --> Capture[Existing capture sessions]
  Capture --> Sync[FrameSynchronizer]
  Sync --> Live[Live texture]
  Sync --> Sources[Three-track MOV]
  Sources --> Store[ProjectStorageService]
  Store --> Editor[EditorSession]
  Library --> Editor
  Editor --> Timeline[EditComposition]
  Timeline --> Preview[AVPlayer and texture]
  Timeline --> Export[MovieExport]
  Editor --> Store
```

## Boundaries

pigeons/recorder.dart declares RecorderHostApi and ProjectApi. Their generated bindings live in lib/generated and macos/Runner. RecorderBridge registers recording controls. MainFlutterWindow registers ProjectBridge with the same binary messenger. Project metadata and snapshots use versioned JSON. Commands and export settings use typed Pigeon methods. EditorLifecycle provides a reverse call when macOS requests shutdown.

The Swift main actor owns UI, panel presentation and player lifetime. The storage actor owns filesystem changes. Capture queues hand off bounded buffers to the native scheduler. The editor compositor serializes Core Image work. The export reader and writer run off the UI thread. Flutter receives texture IDs, metadata, file paths, waveform peaks and status.

## Investigating a problem

Check the source first, then project.json, then EditComposition, then the destination. A problem visible in preview and export suggests a shared range or layout issue. A correct preview with an incorrect MP4 points to output settings, dimensions or encoding. A library-only issue may be a cached thumbnail. See DEVELOPMENT.md for the executed checks, hardware acceptance list and storage locations.
