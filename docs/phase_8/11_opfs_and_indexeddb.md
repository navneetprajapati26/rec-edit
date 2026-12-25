# 11 — OPFS and IndexedDB

- `writeChunk(projectId, kind, index, blob, mimeType)` attempts to append directly into an OPFS file handle (`createWritable({ keepExistingData: index > 0 })`, `seek(existing.size)`), avoiding holding multi-gigabyte recordings in RAM.
- If OPFS is unavailable or throws (e.g., restricted browser context), chunks fall back seamlessly to the IndexedDB `chunks` object store keyed by `[projectId, kind, index]`.
- `readMediaBlob()` reads OPFS first, then IndexedDB `media`, then reassembles IndexedDB `chunks`.
- `saveProject()` always writes the previous version to the `backups` store before overwriting `projects`, mirroring macOS backup safety.
