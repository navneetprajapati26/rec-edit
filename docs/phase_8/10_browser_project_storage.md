# 10 — Browser Project Storage

Implemented in [framecast_storage.js](file:///Users/navneetprajapati/experiment/me/sr_tool/web/framecast_storage.js).

## Hierarchy
- **OPFS (`FrameCast/Projects/<id>/Media/*.webm|mp4`)**: Large video/audio files and incremental chunks.
- **IndexedDB (`framecast-db-v2`)**: Project index, metadata backups (`backups` store), background image blobs, directory handles, and chunk fallback when OPFS writable isn't available.
- **localStorage**: Small UI preferences only (`framecast_preferences`). Never stores video or Base64 blobs.
- **Legacy migration**: Automatically detects and surfaces projects created in the earlier prototype `framecast-projects` database.
- **Quota & Persistence**: Calls `navigator.storage.estimate()` and supports `navigator.storage.persist()` and optional `showDirectoryPicker()`.
