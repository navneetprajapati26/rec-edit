# 20 — Testing and Performance

## Memory & Resource Discipline
- **No raw frames across Dart/Pigeon/JS**: macOS uses `FlutterTexture` pixel buffers; Android uses `SurfaceTextureEntry`; Web attaches DOM `<video>`/`<canvas>` directly inside `HtmlElementView`.
- **Incremental Web chunk persistence**: `MediaRecorder.start(1000)` flushes chunks directly to OPFS/IndexedDB rather than accumulating an unbounded RAM array.
- **Object URL lifecycle**: `closeProject()` revokes every created `URL.createObjectURL()` handle.
- **WebCodecs cleanup**: `VideoFrame.close()` and `AudioData.close()` are called immediately after every `encode()` call.
- **Android Bitmap cleanup**: `VideoExportService` calls `bmp.recycle()` after each frame draw.
- **Disposal safety**: When `mcpProvider` is disposed, `Integration` passes `notify: false` to `bridge.disconnect()` so Riverpod teardown never triggers post-dispose notifications.

## Verification
See [TESTING.md](file:///Users/navneetprajapati/experiment/me/sr_tool/TESTING.md) for executed automated checks and pending manual hardware acceptance tests.
