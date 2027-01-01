# 2. Editing without changing media

The working model in lib/features/editor/domain/edit_model.dart contains layout, retained source ranges, volume and mute state. EditorController sends a revision of that model through ProjectApi.updateEdit. EditorSession.swift validates the same fields as EditState. ProjectStorageService writes only the document and invalidates the thumbnail.

```mermaid
flowchart LR
  Media[Read-only sources] --> Plan[EditComposition]
  Edits[EditState] --> Plan
  Plan --> Player[AVPlayerItem]
  Plan --> Export[MovieExport]
  Edits --> Metadata[project.json]
```

A Swift struct has value semantics. EditorSession.apply builds a candidate from the current project. When retained ranges change, it waits for a new AVMutableComposition before installing the candidate. A small layout change replaces the video instructions on the existing player item. Changing gain replaces the audio mix. Underlying files stay untouched.

A flattened movie has one picture. Its complete frame fills the canvas. The inspector disables independent layer editing and Swift rejects altered layouts for that project. Trimming, microphone gain where audio exists, seeking and export use the common pipeline.

## Debug

Compare the UUID, ranges and editedDuration in project.json before and after a cut. Reopening should reproduce the edit. An unchanged source file with a new project modification time is expected. Restore the original timeline with Reset all cuts. Reset layout affects geometry and background, leaving ranges and sound intact.
