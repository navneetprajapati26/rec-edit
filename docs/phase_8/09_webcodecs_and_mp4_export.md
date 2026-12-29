# 09 — WebCodecs and MP4 Export

Implemented in [recedit_mp4.js](file:///Users/navneetprajapati/experiment/me/sr_tool/web/recedit_mp4.js) and `exportMovie()` inside [recedit_media.js](file:///Users/navneetprajapati/experiment/me/sr_tool/web/recedit_media.js).

```mermaid
flowchart LR
  SRC["Source Videos + Audio (OPFS / IDB)"] --> SEEK["Decode in order (recedit_frames.js), or seek"]
  SEEK --> COMP["Canvas Composition (Layout, Masks, Borders)"]
  COMP --> VENC["WebCodecs VideoEncoder (H.264 avc1)"]
  SRC --> AENC["WebCodecs AudioEncoder (AAC mp4a.40.2)"]
  VENC --> MUX["RECeditMp4Muxer (ISO BMFF ftyp/moov/mdat)"]
  AENC --> MUX
  MUX --> SAVE["showSaveFilePicker() / Browser Download (.mp4)"]
```

- `recedit_frames.js` reads VP8/VP9 WebM and H.264 MP4/MOV files in order with `VideoDecoder`. Other files (HEVC, AV1, HDR, rotated, fragmented MP4) seek a `<video>` element for each frame, which is slower.
- Uses `VideoEncoder.isConfigSupported()` and `AudioEncoder.isConfigSupported()` before choosing MP4.
- Produces genuine two-pass ISO BMFF MP4 files (`stts`, `stss`, `stsc`, `stsz`, `stco`, `avcC`, `esds`).
- **Honest fallback**: If WebCodecs H.264 is unavailable, exports using `MediaRecorder` on `canvas.captureStream(fps)` and explicitly saves as `.webm` (never renames WebM to MP4).
