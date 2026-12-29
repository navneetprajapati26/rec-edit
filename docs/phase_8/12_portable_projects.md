# 12 — Portable Projects

Implemented in [portable_project.dart](file:///Users/navneetprajapati/experiment/me/sr_tool/lib/core/platform/portable_project.dart).

- Format identifier: `recedit-portable-project` (`framecast-portable-project` in older files), `formatVersion: 2`.
- Stores safe relative asset paths (`Media/screen.webm`, `Media/sources.mov`, `Media/camera.mp4`) — rejects absolute paths (`/`, `\`) and path traversal (`..`).
- Preserves resolution-independent layout coordinates, `initialLayout`, retained `ranges`, track offsets, MIME types, codecs, and timestamps across macOS, Web, and Android.
