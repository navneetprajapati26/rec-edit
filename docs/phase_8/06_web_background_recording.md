# 06 — Web Background Recording

Recording does **not** depend on Flutter animation frames, `requestAnimationFrame`, or canvas redraw loops.

- Each selected `MediaStream` feeds its own browser-native `MediaRecorder` instance with `recorder.start(1000)`.
- Chunks flush asynchronously every ~1 second to OPFS (or IndexedDB fallback) in `framecast_storage.js`.
- `visibilitychange` records visibility transitions in `project.visibilityEvents` without pausing capture.
- `beforeunload` warns the user if they attempt to close the tab during an active recording.
- **Browser limitation**: Closing the tab, killing Chrome, or OS sleep terminates capture; this is documented explicitly in Settings and capability metadata.
