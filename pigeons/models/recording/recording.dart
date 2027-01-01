enum RecorderState {
  idle,
  preparing,
  previewing,
  recording,
  finalizing,
  playback,
  failed,
}

enum SourceKind { display, window }

enum CaptureMode { screenCamera, screenOnly, cameraOnly }

enum PlayerCommand { toggle, replay, reveal }

class RecordingConfiguration {
  RecordingConfiguration({
    required this.cameraId,
    required this.microphoneId,
    required this.kind,
    required this.sourceId,
    this.layoutJson,
    this.captureHeight,
    this.captureMode,
    this.scriptText,
    this.projectId,
    this.targetAssetId,
  });
  String cameraId;
  String microphoneId;
  SourceKind kind;
  String sourceId;
  String? layoutJson;
  int? captureHeight;
  CaptureMode? captureMode;
  String? scriptText;
  String? projectId;
  String? targetAssetId;
}

class RecordingResult {
  RecordingResult({
    required this.path,
    required this.durationMs,
    this.projectId,
    this.assetId,
  });
  String path;
  int durationMs;
  String? projectId;
  String? assetId;
}

class RecordingStatus {
  RecordingStatus({
    required this.state,
    required this.durationMs,
    this.textureId,
  });
  RecorderState state;
  int durationMs;
  int? textureId;
}

class RecordingError {
  RecordingError({required this.message, required this.stage});
  String message;
  RecorderState stage;
}
