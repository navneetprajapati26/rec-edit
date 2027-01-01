import 'dart:async';

import '../../features/editor/domain/edit_model.dart';
import '../../generated/recorder.g.dart';
import 'capabilities.dart';

/// Platform-independent permission management contract.
abstract class PermissionService {
  Future<RecorderPermissions> check();
  Future<PermissionStatus> request(PermissionKind kind);
}

/// Platform-independent media device discovery contract.
abstract class DeviceDiscoveryService {
  Future<List<CameraDevice>> getCameras();
  Future<List<MicrophoneDevice>> getMicrophones();
  Future<List<DisplayDevice>> getDisplays();
  Future<List<WindowDevice>> getWindows();
  Future<DeviceInventory> refresh();
}

/// Individual capture source abstractions implemented per platform.
abstract class ScreenCaptureService {
  bool get isSupported;
  bool get isActive;
  Future<void> selectSource({String? sourceId, SourceKind? kind});
  Future<void> stop();
}

abstract class CameraCaptureService {
  bool get isSupported;
  bool get isActive;
  Future<void> selectCamera(String? deviceId);
  Future<void> switchCamera();
  Future<void> stop();
}

abstract class MicrophoneCaptureService {
  bool get isSupported;
  bool get isActive;
  Future<void> selectMicrophone(String? deviceId);
  Stream<double> get levelStream;
  Future<void> stop();
}

/// Coordinated multi-source capture engine.
abstract class MediaCaptureEngine {
  Future<int> startPreview(RecordingConfiguration configuration);
  Future<void> stopPreview();
  Future<void> updatePreviewLayout(Json layout);
  Future<void> dispose();
}

/// Recording session lifecycle independent of widget rendering.
abstract class MediaRecordingService {
  Future<void> startRecording();
  Future<RecordingResult> stopRecording();
  Future<RecordingStatus> getStatus();
  Future<RecordingResult?> getCurrentRecording();
}

/// Synchronized playback over non-destructive retained timeline ranges.
abstract class MediaPlaybackService {
  Future<void> execute(EditorAction action, {double value = 0});
  Future<Json> getStatus();
  Future<void> setPreviewQuality(int height);
  Future<void> previewRanges(String projectId, Json? edit);
}

/// Shared layout geometry and composition service contract.
abstract class VideoCompositionService {
  Json normalizeLayout(Json layout);
  Future<void> applyLayout(Json layout);
}

/// Controlled video export (MP4 H.264/HEVC on native, WebCodecs MP4 / WebM fallback on Web).
abstract class VideoExportService {
  Future<String?> exportMovie(ExportOptions options, String filename);
  Future<void> cancelExport();
  Future<Json> getLastExportMetadata();
}

/// Bounded frame extraction for inspection, thumbnails and MCP screenshots.
abstract class VideoFrameExtractionService {
  Future<List<FrameSample>> sampleFrames({
    required String projectId,
    required Json edit,
    required String source,
    required List<int> timesMs,
    required int width,
    required int height,
    bool png = false,
    double quality = 0.85,
    bool measure = false,
  });
  Future<String> getThumbnail(String projectId, int timeMs, int generation);
}

/// Audio waveform extraction and streaming analysis.
abstract class AudioAnalysisService {
  Future<List<double>> getWaveform(String projectId);
  double getProgress(String operationId);
  void cancel(String operationId);
}

/// Silence detection built on top of local audio analysis.
abstract class SilenceDetectionService {
  Future<List<QuietSection>> analyze(AudioRequest request);
}

/// Persistent project storage (Application Support / OPFS + IndexedDB / Android app files + SAF).
abstract class ProjectStorageService {
  Future<List<Json>> listProjects();
  Future<Json> openProject(String id);
  Future<void> updateEdit(String id, Json edit, int revision);
  Future<void> saveProject();
  Future<void> closeProject();
  Future<String> manage(String id, LibraryAction action, String name);
  Future<Json> inspectStorage(FolderAction action);
  Future<Json> getPreferences();
  Future<void> setPreferences(Json prefs);
}

/// User-authorized file import, background selection, and directory access.
abstract class FileAccessService {
  Future<String?> importMovie();
  Future<String?> chooseBackground();
  Future<String> getBackgroundPath(String id);
  Future<String?> chooseProjectFolder();
}

/// Transport-agnostic MCP channel (loopback HTTP server on native, authenticated WebSocket bridge on Web).
abstract class McpTransportService {
  bool get isRunning;
  List<String> get connectedClients;
  String get statusLabel;
  Future<void> start({int port = 8787, bool rotate = false});
  Future<void> stop();
  void disconnectClients();
  Future<String> testConnection();
}

/// Aggregate platform backend descriptor returned by centralized platform selection.
class RECeditPlatformBundle {
  const RECeditPlatformBundle({
    required this.capabilitiesService,
    required this.capabilities,
    required this.recorderApi,
    required this.projectApi,
    required this.transportFactory,
  });

  final PlatformCapabilitiesService capabilitiesService;
  final PlatformCapabilities capabilities;
  final RecorderHostApi recorderApi;
  final ProjectApi projectApi;
  final McpTransportService Function(
    Future<Json> Function(String client, String name, Json args) invoke,
  )?
  transportFactory;
}
