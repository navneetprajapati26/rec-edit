# 10. Safe MP4 export

ExportDialog in lib/features/editor/presentation/widgets/export_dialog.dart starts with the saved settings. Resolution sets the short side, keeping the project ratio with even dimensions. A portrait 1080p export is 1080 × 1920. The standard YouTube default uses 30 FPS and H.264 at a target 14 Mbps. HEVC, source-rate rounding, other sizes and manual bitrate are available. Actual encoder availability depends on hardware and source format.

ProjectBridge.exportMovie pauses the player, flushes edits and opens NSSavePanel. MovieExport.swift uses AVAssetReaderVideoCompositionOutput and AVAssetReaderAudioMixOutput. This gives explicit control of frame rate, codec and bitrate while reusing EditComposition and LayerRenderer. AVAssetWriter receives the rendered video and PCM audio and writes MP4 with AAC. Silent imports without an audio track remain video-only.

```mermaid
flowchart LR
  Edit[Saved edit] --> Compose[AVMutableComposition]
  Compose --> Video[Video composition]
  Compose --> Audio[Audio mix]
  Video --> Writer[AVAssetWriter]
  Audio --> Writer
  Writer --> Temp[Temporary MP4]
  Temp --> Check[Validate tracks and duration]
  Check --> Publish[Move or replace destination]
```

The export method runs outside the main actor. It drains inputs when ready, uses autoreleasepool around each buffer and checks a lock-protected cancellation flag. Progress comes from video presentation time. Size and remaining time are estimates. A temporary replacement directory keeps work on the destination volume. The app checks playability, requested codec, dimensions, duration tolerance and AAC where applicable before publishing. A cancelled operation removes its temporary work.

## Debug

Inspect reader.error and writer.error for incompatible formats or disk exhaustion. Try 1080p H.264 when a high-resolution setting is unavailable. Test replacement cancellation against a disposable destination. The native test verifies byte equality on cancellation, a decoded output pixel and a second export from flattened media.
