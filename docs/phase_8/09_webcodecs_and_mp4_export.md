# 09 — WebCodecs and MP4 Export

Implemented in [framecast_mp4.js](file:///Users/navneetprajapati/experiment/me/sr_tool/web/framecast_mp4.js) and `exportMovie()` inside [framecast_media.js](file:///Users/navneetprajapati/experiment/me/sr_tool/web/framecast_media.js).

```mermaid
flowchart LR
  SRC["Source Videos + Audio (OPFS / IDB)"] --> SEEK["Timestamp-Driven Seek across Edited Ranges"]
  SEEK --> COMP["Canvas Composition (Layout, Masks, Borders)"]
  COMP --> VENC["WebCodecs VideoEncoder (H.264 avc1)"]
  SRC --> AENC["WebCodecs AudioEncoder (AAC mp4a.40.2)"]
  VENC --> MUX["FrameCastMp4Muxer (ISO BMFF ftyp/moov/mdat)"]
  AENC --> MUX
  MUX --> SAVE["showSaveFilePicker() / Browser Download (.mp4)"]
```

- Uses `VideoEncoder.isConfigSupported()` and `AudioEncoder.isConfigSupported()` before choosing MP4.
- Produces genuine two-pass ISO BMFF MP4 files (`stts`, `stss`, `stsc`, `stsz`, `stco`, `avcC`, `esds`).
- **Honest fallback**: If WebCodecs H.264 is unavailable, exports using `MediaRecorder` on `canvas.captureStream(fps)` and explicitly saves as `.webm` (never renames WebM to MP4).
