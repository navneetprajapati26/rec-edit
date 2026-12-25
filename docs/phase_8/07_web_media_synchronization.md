# 07 — Web Media Synchronization

- A single monotonic origin is captured via `performance.now()` when recording starts.
- Each track records its actual `offsetMs = Math.round(performance.now() - origin)` and `durationMs` upon `onstop`.
- Track durations are validated against decoded `<video>.duration` when opened in the editor.
- Diagnostic skew metadata (`syncDiagnostics.maxOffsetDiffMs`, `interrupted`) is stored in `project.json`.
- Editor playback maps edited timestamps through shared `ranges` to source timestamps and subtracts each source's `offsetMs` before syncing `<video>` and `<audio>` elements.
