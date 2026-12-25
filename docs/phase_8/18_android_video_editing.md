# 18 — Android Video Editing

- **Storage** (`ProjectStorageService.kt`): App-specific `filesDir/FrameCast/Projects/<UUID>/project.json` with `Backups/previous.json`, atomic temp-file rename writes, and `MediaStore` export to `Movies/FrameCast`.
- **Analysis** (`AudioAnalysisService.kt`): Streaming `MediaExtractor` + `MediaCodec` PCM decoding for waveform peaks and quiet-run silence detection matching macOS `QuietSection`.
- **Export** (`VideoExportService.kt`): `MediaMetadataRetriever` frame stepping across edited `ranges`, `Canvas` layer composition (background color, rounded/circular clip masks, borders), `MediaCodec` H.264 surface encoding, `MediaMuxer`, progress tracking, and cancellation.
- **Bridge** (`ProjectBridge.kt`, `RecorderBridge.kt`, `MainActivity.kt`): Exposes Pigeon `suspend` handlers cleanly off the main thread.
