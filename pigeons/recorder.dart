import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/generated/recorder.g.dart',
    swiftOut: 'macos/Runner/Recorder.g.swift',
    dartPackageName: 'sr_tool',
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

enum PlayerCommand { toggle, replay, reveal }

class RecordingConfiguration {
  RecordingConfiguration({
    required this.cameraId,
    required this.microphoneId,
    required this.kind,
    required this.sourceId,
  });
  String cameraId;
  String microphoneId;
  SourceKind kind;
  String sourceId;
}

class RecordingResult {
  RecordingResult({required this.path, required this.durationMs});
  String path;
  int durationMs;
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
