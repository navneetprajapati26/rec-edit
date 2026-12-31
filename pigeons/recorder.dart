import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/generated/recorder.g.dart',
    swiftOut: 'macos/Runner/Recorder.g.swift',
    kotlinOut: 'android/app/src/main/kotlin/com/recedit/xyz/Recorder.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.recedit.xyz'),
    dartPackageName: 'recedit',
  ),
)
class SystemInformation {
  SystemInformation({
    required this.macOSVersion,
    required this.deviceName,
    required this.processorArchitecture,
    required this.availableDisplayCount,
  });

  String macOSVersion;
  String deviceName;
  String processorArchitecture;
  int availableDisplayCount;
}

enum PermissionKind { camera, microphone, screenRecording }

enum PermissionStatus { notDetermined, denied, restricted, granted, notGranted }

class RecorderPermissions {
  RecorderPermissions({
    required this.camera,
    required this.microphone,
    required this.screenRecording,
  });
  PermissionStatus camera;
  PermissionStatus microphone;
  PermissionStatus screenRecording;
}

class CameraDevice {
  CameraDevice({required this.id, required this.name});
  String id;
  String name;
}

class MicrophoneDevice {
  MicrophoneDevice({required this.id, required this.name});
  String id;
  String name;
}

class DisplayDevice {
  DisplayDevice({required this.id, required this.name});
  String id;
  String name;
}

class WindowDevice {
  WindowDevice({required this.id, required this.name});
  String id;
  String name;
}

class DeviceInventory {
  DeviceInventory({
    required this.cameras,
    required this.microphones,
    required this.displays,
    required this.windows,
    required this.screenDiscoveryError,
  });
  List<CameraDevice> cameras;
  List<MicrophoneDevice> microphones;
  List<DisplayDevice> displays;
  List<WindowDevice> windows;
  String? screenDiscoveryError;
}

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

@HostApi()
abstract class RecorderHostApi {
  SystemInformation getSystemInformation();
  String getNativeVersion();
  RecorderPermissions checkPermissions();
  @async
  PermissionStatus requestPermission(PermissionKind kind);
  @async
  List<CameraDevice> getCameras();
  @async
  List<MicrophoneDevice> getMicrophones();
  @async
  List<DisplayDevice> getDisplays();
  @async
  List<WindowDevice> getWindows();
  @async
  DeviceInventory refreshDevices();
  @async
  int startPreview(RecordingConfiguration configuration);
  @async
  void stopPreview();
  @async
  void updatePreviewLayout(String layoutJson);
  @async
  void updatePreviewScript(String? scriptText);
  @async
  void startRecording();
  @async
  RecordingResult stopRecording();
  @async
  RecordingStatus getRecordingStatus();
  @async
  RecordingResult? getCurrentRecording();
  @async
  void disposeRecorder();
  @async
  void controlPlayer(PlayerCommand command);
  void startTestTimer();
  void stopTestTimer();
}

@FlutterApi()
abstract class RecorderFlutterApi {
  void onPreviewReady(int textureId);
  void onRecordingStateChanged(RecorderState state);
  void onRecordingDurationChanged(int durationMs);
  void onMicrophoneLevelChanged(double level);
  void onRecordingCompleted(RecordingResult result);
  void onRecordingError(RecordingError error);
  void onDeviceDisconnected(String device);
  void onTimerTick(int tick);
  void onNativeError(String message);
}

enum LibraryAction {
  rename,
  duplicate,
  trash,
  restore,
  deletePermanently,
  reveal,
  recover,
}

enum FolderAction { choose, useDefault, reveal, inspect }

enum EditorAction {
  playPause,
  seek,
  rate,
  mute,
  fullscreen,
  minimize,
  reveal,
  openExport,
  revealExport,
}

class ExportOptions {
  ExportOptions({
    required this.height,
    required this.fps,
    required this.hevc,
    required this.mbps,
    this.rangeJson,
    this.omitAudio,
    this.targetLufs,
    this.toExportFolder,
  });
  int height;
  int fps;
  bool hevc;
  int mbps;
  String? rangeJson;
  bool? omitAudio;

  /// Integrated loudness of the exported sound, for example -14. Null keeps the mix.
  double? targetLufs;

  /// Save in the approved export folder, under a free name, without a save panel.
  bool? toExportFolder;
}

/// A folder the user approved in a system dialog. Its path never leaves the app.
enum MediaFolder { imports, exports }

class MediaFolderInfo {
  MediaFolderInfo({required this.name, required this.available});
  String name;
  bool available;
}

class FolderFile {
  FolderFile({
    required this.path,
    required this.kind,
    required this.bytes,
    required this.modifiedMs,
  });

  /// Relative to the approved folder.
  String path;

  /// video, audio or image.
  String kind;
  int bytes;
  int modifiedMs;
}

class VoiceInfo {
  VoiceInfo({
    required this.id,
    required this.name,
    required this.language,
    required this.quality,
  });
  String id;
  String name;
  String language;

  /// standard, enhanced or premium.
  String quality;
}

class VoiceRequest {
  VoiceRequest({
    required this.projectId,
    required this.text,
    this.voiceId,
    this.language,
    this.rate,
    this.pitch,
    this.label,
  });
  String projectId;
  String text;
  String? voiceId;
  String? language;

  /// Speed relative to the voice's normal speed, 0.5 to 2.
  double? rate;

  /// 0.5 to 2.
  double? pitch;
  String? label;
}

@HostApi()
abstract class ProjectApi {
  @async
  List<FrameSample> sampleFrames(
    String id,
    String editJson,
    String source,
    List<int> times,
    int width,
    int height,
    bool png,
    double quality,
    bool measure,
  );
  @async
  void previewQuality(int height);
  @async
  String exportMetadata();

  @async
  String mcpCredential(bool rotate);
  @async
  List<QuietSection> analyzeAudio(AudioRequest request);
  double analysisProgress(String operation);
  void cancelAnalysis(String operation);
  @async
  SpeechResult analyzeSpeech(SpeechRequest request);
  double speechProgress(String operation);
  void cancelSpeech(String operation);
  @async
  String speechAvailability();
  @async
  void previewRanges(String id, String? editJson);

  @async
  List<String> projects();
  @async
  String manage(String id, LibraryAction action, String name);
  @async
  String? importMovie();
  @async
  String? importVisualClip(String projectId);
  @async
  String beginVisualUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
    String? label,
  );
  @async
  int appendVisualChunk(String uploadId, int offset, Uint8List chunk);
  @async
  String commitVisualUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? transcriptRef,
  );
  @async
  void abortVisualUpload(String uploadId);
  @async
  String? chooseBackground();
  @async
  String backgroundPath(String id);
  @async
  String storage(FolderAction action);
  String preferences();
  void setPreferences(String json);
  @async
  String openProject(String id);
  @async
  void updateEdit(String id, String editJson, int revision);
  @async
  void updateScript(String id, String scriptText);
  @async
  void saveProject();
  @async
  void closeProject();
  @async
  void editorCommand(EditorAction action, double value);
  @async
  String editorStatus();
  @async
  String thumbnail(String id, int timeMs, int generation);
  @async
  List<double> waveform(String id);
  @async
  String? exportMovie(ExportOptions options, String name);
  @async
  void cancelExport();

  // Phase 10: Multi-clip projects & asset pool
  @async
  String createEmptyProject(String name, String? layoutJson, String? scriptText);
  @async
  String createAiPlaceholder(
    String projectId,
    String label,
    int durationMs,
    int width,
    int height,
    String? prompt,
    String? scriptBeatRef,
    String? transcriptRef,
  );
  @async
  String? importAsset(String projectId);

  /// Like [importAsset], for several files. Returns the added assets.
  @async
  List<String> importAssets(String projectId);

  /// Asks the user for a folder. Null when they cancel.
  @async
  MediaFolderInfo? chooseMediaFolder(MediaFolder folder);
  @async
  MediaFolderInfo? mediaFolder(MediaFolder folder);
  @async
  void forgetMediaFolder(MediaFolder folder);

  /// Usable media in the approved import folder.
  @async
  List<FolderFile> importFolderFiles();
  @async
  String importFolderFile(
    String projectId,
    String path,
    String? label,
    String origin,
  );
  @async
  List<VoiceInfo> voices();

  /// Speaks the text with a system voice, on this device, into an audio asset.
  @async
  String createVoiceAsset(VoiceRequest request);
  @async
  String commitAssetUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? scriptBeatRef,
    String? transcriptRef,
    String? replaceClipId,
  );
  @async
  void revealAsset(String projectId, String assetId);
  @async
  void deleteAsset(String projectId, String assetId);
  @async
  String finalizeRecordedAsset(
    String projectId,
    String assetId,
    String label,
    String captureMode,
  );
  @async
  String? getAssetThumbnail(String projectId, String assetId, int timeMs);
  @async
  List<double> getAssetWaveform(String projectId, String assetId);
  @async
  String openAssetPreview(String projectId, String assetId);
  @async
  void assetPreviewCommand(String action, double value);
  @async
  String assetPreviewStatus();
  @async
  void closeAssetPreview();

  // Phase 11: Project YouTube metadata & custom thumbnail
  @async
  String updateProjectMetadata(
    String id,
    String? name,
    String? description,
    List<String>? tags,
  );
  @async
  String beginThumbnailUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
  );
  @async
  int appendThumbnailChunk(String uploadId, int offset, Uint8List chunk);
  @async
  String commitThumbnailUpload(String uploadId);
  @async
  void abortThumbnailUpload(String uploadId);
  @async
  void clearProjectThumbnail(String projectId);
  @async
  String? getProjectThumbnailPath(String projectId);
  @async
  String? exportProjectThumbnail(String projectId, String suggestedName);
}

@FlutterApi()
abstract class EditorLifecycle {
  @async
  void flushEdits();
}

class AudioSpan {
  AudioSpan({required this.start, required this.end});
  int start;
  int end;
}

class AudioRequest {
  AudioRequest({
    required this.operation,
    required this.projectId,
    required this.spans,
    required this.threshold,
    required this.minimum,
    required this.before,
    required this.after,
    required this.pause,
    required this.adaptive,
    this.assetId,
  });
  String operation;
  String projectId;
  List<AudioSpan> spans;
  double threshold;
  int minimum;
  int before;
  int after;
  int pause;
  bool adaptive;

  /// The asset the spans belong to. Null uses the first audible clip.
  String? assetId;
}

class QuietSection {
  QuietSection({
    required this.start,
    required this.end,
    required this.duration,
    required this.dbfs,
    required this.cutStart,
    required this.cutEnd,
  });
  int start;
  int end;
  int duration;
  double dbfs;
  int cutStart;
  int cutEnd;
}

class SpeechRequest {
  SpeechRequest({
    required this.operation,
    required this.projectId,
    required this.spans,
    this.locale,
    this.assetId,
  });
  String operation;
  String projectId;
  List<AudioSpan> spans;
  String? locale;

  /// The asset the spans belong to. Null uses the first audible clip.
  String? assetId;
}

class SpeechSegment {
  SpeechSegment({
    required this.start,
    required this.end,
    required this.text,
    this.confidence,
    this.energyPeak,
  });
  int start;
  int end;
  String text;
  double? confidence;
  double? energyPeak;
}

class SpeechResult {
  SpeechResult({
    required this.available,
    required this.locale,
    required this.segments,
    this.reason,
  });
  bool available;
  String locale;
  List<SpeechSegment> segments;
  String? reason;
}

@FlutterApi()
abstract class McpLifecycle {
  @async
  void stopServer();
}

class FrameSample {
  FrameSample({
    required this.image,
    required this.actualMs,
    required this.width,
    required this.height,
    required this.change,
  });
  Uint8List image;
  int actualMs;
  int width;
  int height;
  double change;
}

// Phone as the camera. The laptop shows a code; the phone scans it and connects.

/// reconnecting: the link dropped and the same phone may come back without a new code.
enum PhoneLinkState { idle, waiting, connected, reconnecting, expired, lost }

class PhoneLinkStatus {
  PhoneLinkStatus({
    required this.state,
    this.code,
    this.expiresInMs,
    this.cameraId,
    this.deviceName,
    this.message,
  });
  PhoneLinkState state;
  String? code;
  int? expiresInMs;
  String? cameraId;
  String? deviceName;
  String? message;
}

/// Laptop side. Only the Mac app sets this up.
@HostApi()
abstract class PhoneCameraApi {
  @async
  PhoneLinkStatus startPairing();
  @async
  void disconnectPhone();
  @async
  PhoneLinkStatus phoneLinkStatus();

  /// Asks the phone to change between its front and back camera.
  @async
  void switchPhoneCamera();
}

@FlutterApi()
abstract class PhoneCameraEvents {
  void onPhoneLinkChanged(PhoneLinkStatus status);
}

enum WebcamState { idle, scanning, connecting, sending, reconnecting, failed }

class WebcamStatus {
  WebcamStatus({
    required this.state,
    this.textureId,
    required this.width,
    required this.height,
    this.laptopName,
    this.message,
    this.canSwitch = false,
  });
  WebcamState state;
  int? textureId;
  int width;
  int height;
  String? laptopName;
  String? message;

  /// The phone has both a front and a back camera.
  bool canSwitch;
}

/// Phone side. Only the Android app sets this up.
@HostApi()
abstract class WebcamApi {
  @async
  WebcamStatus startWebcam();
  @async
  void stopWebcam();
  @async
  void switchCamera();
}

@FlutterApi()
abstract class WebcamEvents {
  void onWebcamChanged(WebcamStatus status);
}
