import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import '../../generated/recorder.g.dart';
import 'capabilities.dart';
import 'services.dart';

// ---- Modern dart:js_interop bindings to globalThis.framecast ----
@JS('framecast.detectCapabilities')
external JSPromise<JSString> _detectCapabilities();
@JS('framecast.checkPermissions')
external JSPromise<JSString> _checkPermissions();
@JS('framecast.requestPermission')
external JSPromise<JSString> _requestPermission(String kind);
@JS('framecast.listDevices')
external JSPromise<JSString> _listDevices();
@JS('framecast.startPreview')
external JSPromise<JSNumber> _startPreview(String configJson);
@JS('framecast.stopPreview')
external JSPromise _stopPreview();
@JS('framecast.updatePreviewLayout')
external void _updatePreviewLayout(String layoutJson);
@JS('framecast.startRecording')
external JSPromise _startRecording();
@JS('framecast.stopRecording')
external JSPromise<JSString> _stopRecording();
@JS('framecast.getRecordingStatus')
external JSString _getRecordingStatus();
@JS('framecast.listProjects')
external JSPromise<JSString> _listProjects();
@JS('framecast.openProject')
external JSPromise<JSString> _openProject(String id);
@JS('framecast.updateEdit')
external JSPromise _updateEdit(String id, String editJson, int revision);
@JS('framecast.saveProject')
external JSPromise _saveProject();
@JS('framecast.closeProject')
external JSPromise _closeProject();
@JS('framecast.editorCommand')
external JSPromise _editorCommand(String action, double value);
@JS('framecast.editorStatus')
external JSString _editorStatus();
@JS('framecast.previewQuality')
external void _previewQuality(int height);
@JS('framecast.previewRanges')
external void _previewRanges(String id, String? editJson);
@JS('framecast.manage')
external JSPromise<JSString> _manage(String id, String action, String name);
@JS('framecast.importMovie')
external JSPromise<JSString?> _importMovie();
@JS('framecast.chooseBackground')
external JSPromise<JSString?> _chooseBackground();
@JS('framecast.backgroundPath')
external JSPromise<JSString> _backgroundPath(String id);
@JS('framecast.storage')
external JSPromise<JSString> _storage(String action);
@JS('framecast.preferences')
external JSString _preferences();
@JS('framecast.setPreferences')
external void _setPreferences(String json);
@JS('framecast.thumbnail')
external JSPromise<JSString> _thumbnail(String id, int timeMs);
@JS('framecast.waveform')
external JSPromise<JSString> _waveform(String id);
@JS('framecast.analyzeAudio')
external JSPromise<JSString> _analyzeAudio(String requestJson);
@JS('framecast.analysisProgress')
external JSNumber _analysisProgress(String operation);
@JS('framecast.cancelAnalysis')
external void _cancelAnalysis(String operation);
@JS('framecast.sampleFrames')
external JSPromise<JSString> _sampleFrames(
  String id,
  String editJson,
  String source,
  String timesJson,
  int width,
  int height,
  bool png,
  double quality,
  bool measure,
);
@JS('framecast.exportMovie')
external JSPromise<JSString?> _exportMovie(String optionsJson, String name);
@JS('framecast.cancelExport')
external void _cancelExport();
@JS('framecast.exportMetadata')
external JSString _exportMetadata();
@JS('framecast.startTestTimer')
external void _startTestTimer();
@JS('framecast.stopTestTimer')
external void _stopTestTimer();

class WebPlatformCapabilitiesService implements PlatformCapabilitiesService {
  PlatformCapabilities _current = _defaultWebCapabilities();

  @override
  PlatformCapabilities current() => _current;

  @override
  Future<PlatformCapabilities> detect() async {
    try {
      final raw = (await _detectCapabilities().toDart).toDart;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final disabled = <String, String>{};
      if (map['screenCapture'] != true) {
        disabled['screenCapture'] =
            'Use desktop Chrome or Edge over HTTPS/localhost for screen capture.';
      }
      if (map['cameraCapture'] != true) {
        disabled['cameraCapture'] = 'Camera API unavailable in this browser.';
      }
      if (map['microphoneCapture'] != true) {
        disabled['microphoneCapture'] =
            'Microphone API unavailable in this browser.';
      }
      if (map['h264Encoding'] != true) {
        disabled['mp4Export'] =
            'WebCodecs H.264 unavailable; exports fall back to WebM.';
      }
      if (map['embeddedMcpServer'] != true) {
        disabled['embeddedMcpServer'] =
            'Browsers cannot bind TCP servers. Pair with the local Dart MCP bridge.';
      }
      disabled['multiClipProjects'] =
          'Multi-clip projects are currently supported on macOS.';
      _current = PlatformCapabilities(
        platform: PlatformKind.web,
        displayName: 'Web Browser',
        screenCapture: map['screenCapture'] == true,
        cameraCapture: map['cameraCapture'] == true,
        microphoneCapture: map['microphoneCapture'] == true,
        simultaneousCapture: map['simultaneousCapture'] == true,
        supportedVideoCodecs: List<String>.from(
          map['supportedVideoCodecs'] ?? const [],
        ),
        supportedAudioCodecs: List<String>.from(
          map['supportedAudioCodecs'] ?? const [],
        ),
        supportedContainers: List<String>.from(
          map['supportedContainers'] ?? const [],
        ),
        supportedExportFormats: List<String>.from(
          map['supportedExportFormats'] ?? const [],
        ),
        h264Encoding: map['h264Encoding'] == true,
        hevcEncoding: map['hevcEncoding'] == true,
        hardwareAcceleration: map['hardwareAcceleration'] == true,
        maxRecordingHeight: (map['maxRecordingHeight'] as num?)?.toInt() ?? 1080,
        maxRecordingFps: (map['maxRecordingFps'] as num?)?.toInt() ?? 30,
        browserStorage: map['browserStorage'] == true,
        persistentDirectoryAccess: map['persistentDirectoryAccess'] == true,
        embeddedMcpServer: false,
        mcpBridgeAvailable: map['mcpBridgeAvailable'] == true,
        backgroundRecordingNote:
            'MediaRecorder continues across tab switches and app switching. Closing this tab stops recording.',
        webglAvailable: map['webglAvailable'] == true,
        webCodecsAvailable: map['webCodecsAvailable'] == true,
        nativeFrameExtraction: map['nativeFrameExtraction'] == true,
        supportsRevealInFileManager: false,
        supportsFileSystemPicker: map['supportsFileSystemPicker'] == true,
        supportsOpfs: map['supportsOpfs'] == true,
        supportsIndexedDb: map['supportsIndexedDb'] == true,
        supportsMediaStore: false,
        supportsLocalNotifications: false,
        supportsMultiClipProjects: false,
        storageLabel: map['supportsOpfs'] == true
            ? 'Browser OPFS + IndexedDB'
            : 'Browser IndexedDB',
        fileManagerLabel: 'Download project JSON',
        disabledReasons: disabled,
      );
    } catch (_) {
      // Retain default web capabilities if JS probe fails early.
    }
    return _current;
  }

  static PlatformCapabilities _defaultWebCapabilities() =>
      const PlatformCapabilities(
        platform: PlatformKind.web,
        displayName: 'Web Browser',
        screenCapture: true,
        cameraCapture: true,
        microphoneCapture: true,
        simultaneousCapture: true,
        supportedVideoCodecs: ['VP9', 'VP8'],
        supportedAudioCodecs: ['Opus'],
        supportedContainers: ['WebM'],
        supportedExportFormats: ['WebM', 'MP4 (when WebCodecs H.264 supported)'],
        h264Encoding: false,
        hevcEncoding: false,
        hardwareAcceleration: false,
        maxRecordingHeight: 1080,
        maxRecordingFps: 30,
        browserStorage: true,
        persistentDirectoryAccess: false,
        embeddedMcpServer: false,
        mcpBridgeAvailable: true,
        backgroundRecordingNote:
            'MediaRecorder continues across tab switches and app switching. Closing this tab stops recording.',
        webglAvailable: true,
        webCodecsAvailable: false,
        nativeFrameExtraction: true,
        supportsRevealInFileManager: false,
        supportsFileSystemPicker: false,
        supportsOpfs: false,
        supportsIndexedDb: true,
        supportsMediaStore: false,
        supportsLocalNotifications: false,
        supportsMultiClipProjects: false,
        storageLabel: 'Browser Storage',
        fileManagerLabel: 'Download project JSON',
        disabledReasons: {
          'embeddedMcpServer':
              'Browsers cannot bind TCP servers. Pair with the local Dart MCP bridge.',
          'multiClipProjects':
              'Multi-clip projects are currently supported on macOS.',
        },
      );
}

PermissionStatus _parsePermission(String raw) => switch (raw) {
  'granted' => PermissionStatus.granted,
  'denied' => PermissionStatus.denied,
  'restricted' => PermissionStatus.restricted,
  'notGranted' => PermissionStatus.notGranted,
  _ => PermissionStatus.notDetermined,
};

RecorderState _parseState(String raw) => switch (raw) {
  'preparing' => RecorderState.preparing,
  'previewing' => RecorderState.previewing,
  'recording' => RecorderState.recording,
  'finalizing' => RecorderState.finalizing,
  'playback' => RecorderState.playback,
  'failed' => RecorderState.failed,
  _ => RecorderState.idle,
};

/// Web implementation of RecorderHostApi backed by browser MediaDevices & MediaRecorder.
class WebRecorderHostApi implements RecorderHostApi {
  Timer? _statusTimer;
  RecorderFlutterApi? _listener;

  void attachListener(RecorderFlutterApi? listener) {
    _listener = listener;
  }

  void _emitState(RecorderState state) => _listener?.onRecordingStateChanged(state);

  void _startPolling() {
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(const Duration(milliseconds: 150), (_) {
      final raw = _getRecordingStatus().toDart;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      _listener?.onRecordingDurationChanged(
        (map['durationMs'] as num?)?.toInt() ?? 0,
      );
      _listener?.onMicrophoneLevelChanged(
        (map['level'] as num?)?.toDouble() ?? 0,
      );
    });
  }

  void _stopPolling() {
    _statusTimer?.cancel();
    _statusTimer = null;
  }

  @override
  Future<SystemInformation> getSystemInformation() async => SystemInformation(
    macOSVersion: 'Web Browser',
    deviceName: 'FrameCast Web',
    processorArchitecture: 'wasm/js',
    availableDisplayCount: 1,
  );

  @override
  Future<String> getNativeVersion() async => '1.0.0-web';

  @override
  Future<RecorderPermissions> checkPermissions() async {
    final raw = (await _checkPermissions().toDart).toDart;
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return RecorderPermissions(
      camera: _parsePermission(map['camera'] as String? ?? ''),
      microphone: _parsePermission(map['microphone'] as String? ?? ''),
      screenRecording: _parsePermission(
        map['screenRecording'] as String? ?? '',
      ),
    );
  }

  @override
  Future<PermissionStatus> requestPermission(PermissionKind kind) async {
    final raw = (await _requestPermission(kind.name).toDart).toDart;
    return _parsePermission(raw);
  }

  @override
  Future<List<CameraDevice>> getCameras() async => (await refreshDevices()).cameras;

  @override
  Future<List<MicrophoneDevice>> getMicrophones() async =>
      (await refreshDevices()).microphones;

  @override
  Future<List<DisplayDevice>> getDisplays() async =>
      (await refreshDevices()).displays;

  @override
  Future<List<WindowDevice>> getWindows() async =>
      (await refreshDevices()).windows;

  @override
  Future<DeviceInventory> refreshDevices() async {
    final raw = (await _listDevices().toDart).toDart;
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return DeviceInventory(
      cameras: [
        for (final c in map['cameras'] as List? ?? const [])
          CameraDevice(id: c['id'] as String, name: c['name'] as String),
      ],
      microphones: [
        for (final m in map['microphones'] as List? ?? const [])
          MicrophoneDevice(id: m['id'] as String, name: m['name'] as String),
      ],
      displays: [
        for (final d in map['displays'] as List? ?? const [])
          DisplayDevice(id: d['id'] as String, name: d['name'] as String),
      ],
      windows: [
        for (final w in map['windows'] as List? ?? const [])
          WindowDevice(id: w['id'] as String, name: w['name'] as String),
      ],
      screenDiscoveryError: map['screenDiscoveryError'] as String?,
    );
  }

  @override
  Future<int> startPreview(RecordingConfiguration configuration) async {
    _emitState(RecorderState.preparing);
    final isCameraOnly = configuration.captureMode == CaptureMode.cameraOnly;
    final payload = jsonEncode({
      'cameraId': configuration.cameraId,
      'microphoneId': configuration.microphoneId,
      'sourceId': isCameraOnly ? '' : configuration.sourceId,
      'kind': configuration.kind.name,
      'layoutJson': configuration.layoutJson,
      'captureHeight': configuration.captureHeight,
      'captureMode': configuration.captureMode?.name,
      'scriptText': configuration.scriptText,
    });
    try {
      final id = (await _startPreview(payload).toDart).toDartInt;
      _listener?.onPreviewReady(id);
      _emitState(RecorderState.previewing);
      _startPolling();
      return id;
    } catch (e) {
      _emitState(RecorderState.idle);
      rethrow;
    }
  }

  @override
  Future<void> stopPreview() async {
    _stopPolling();
    await _stopPreview().toDart;
    _emitState(RecorderState.idle);
  }

  @override
  Future<void> updatePreviewLayout(String layoutJson) async {
    _updatePreviewLayout(layoutJson);
  }

  @override
  Future<void> updatePreviewScript(String? scriptText) async {}

  @override
  Future<void> startRecording() async {
    await _startRecording().toDart;
    _emitState(RecorderState.recording);
    _startPolling();
  }

  @override
  Future<RecordingResult> stopRecording() async {
    _stopPolling();
    _emitState(RecorderState.finalizing);
    final raw = (await _stopRecording().toDart).toDart;
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final result = RecordingResult(
      path: map['path'] as String? ?? '',
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
    );
    _listener?.onRecordingCompleted(result);
    _emitState(RecorderState.playback);
    return result;
  }

  @override
  Future<RecordingStatus> getRecordingStatus() async {
    final raw = _getRecordingStatus().toDart;
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return RecordingStatus(
      state: _parseState(map['state'] as String? ?? 'idle'),
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
      textureId: (map['textureId'] as num?)?.toInt(),
    );
  }

  @override
  Future<RecordingResult?> getCurrentRecording() async => null;

  @override
  Future<void> disposeRecorder() async {
    _stopPolling();
    await _stopPreview().toDart;
    _emitState(RecorderState.idle);
  }

  @override
  Future<void> controlPlayer(PlayerCommand command) async {}

  @override
  Future<void> startTestTimer() async => _startTestTimer();

  @override
  Future<void> stopTestTimer() async => _stopTestTimer();

  @override
  // ignore: non_constant_identifier_names
  String get pigeonVar_messageChannelSuffix => '';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Web implementation of ProjectApi backed by OPFS + IndexedDB + Web Audio + Canvas/WebCodecs.
class WebProjectApi implements ProjectApi {
  final Map<String, String> _scripts = {};

  @override
  Future<List<String>> projects() async {
    final raw = (await _listProjects().toDart).toDart;
    final list = jsonDecode(raw) as List;
    return [
      for (final item in list)
        if (item is Map<String, dynamic> && _scripts.containsKey(item['id']))
          jsonEncode({...item, 'scriptText': _scripts[item['id']]})
        else
          jsonEncode(item),
    ];
  }

  @override
  Future<String> manage(String id, LibraryAction action, String name) async =>
      (await _manage(id, action.name, name).toDart).toDart;

  @override
  Future<String?> importMovie() async => (await _importMovie().toDart)?.toDart;

  @override
  Future<String?> importVisualClip(String projectId) async => null;

  @override
  Future<String> beginVisualUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
    String? label,
  ) async {
    throw UnsupportedError(
      'Staged visual upload is currently supported on macOS.',
    );
  }

  @override
  Future<int> appendVisualChunk(
    String uploadId,
    int offset,
    Uint8List chunk,
  ) async {
    throw UnsupportedError(
      'Staged visual upload is currently supported on macOS.',
    );
  }

  @override
  Future<String> commitVisualUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? transcriptRef,
  ) async {
    throw UnsupportedError(
      'Staged visual upload is currently supported on macOS.',
    );
  }

  @override
  Future<void> abortVisualUpload(String uploadId) async {}

  @override
  Future<String> createEmptyProject(
    String name,
    String? layoutJson,
    String? scriptText,
  ) async {
    throw UnsupportedError(
      'Multi-clip projects are currently supported on macOS.',
    );
  }

  @override
  Future<String> createAiPlaceholder(
    String projectId,
    String label,
    int durationMs,
    int width,
    int height,
    String? prompt,
    String? scriptBeatRef,
    String? transcriptRef,
  ) async {
    throw UnsupportedError(
      'Multi-clip projects are currently supported on macOS.',
    );
  }

  @override
  Future<String?> importAsset(String projectId) async => null;

  @override
  Future<String> commitAssetUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? scriptBeatRef,
    String? transcriptRef,
    String? replaceClipId,
  ) async {
    throw UnsupportedError(
      'Multi-clip projects are currently supported on macOS.',
    );
  }

  @override
  Future<void> revealAsset(String projectId, String assetId) async {
    throw UnsupportedError(
      'Multi-clip projects are currently supported on macOS.',
    );
  }

  @override
  Future<void> deleteAsset(String projectId, String assetId) async {
    throw UnsupportedError(
      'Multi-clip projects are currently supported on macOS.',
    );
  }

  @override
  Future<String> finalizeRecordedAsset(
    String projectId,
    String assetId,
    String label,
    String captureMode,
  ) async {
    throw UnsupportedError(
      'Multi-clip projects are currently supported on macOS.',
    );
  }

  @override
  Future<String?> getAssetThumbnail(
    String projectId,
    String assetId,
    int timeMs,
  ) async => null;

  @override
  Future<List<double>> getAssetWaveform(
    String projectId,
    String assetId,
  ) async => const [];

  @override
  Future<String> openAssetPreview(String projectId, String assetId) async =>
      throw StateError(
        'Native asset video preview is currently supported on macOS.',
      );

  @override
  Future<void> assetPreviewCommand(String action, double value) async {}

  @override
  Future<String> assetPreviewStatus() async =>
      '{"positionMs":0,"durationMs":0,"playing":false,"muted":false,"volume":1,"ended":false,"error":""}';

  @override
  Future<void> closeAssetPreview() async {}

  @override
  Future<String> updateProjectMetadata(
    String id,
    String? name,
    String? description,
    List<String>? tags,
  ) async {
    throw UnsupportedError(
      'Project metadata updates are currently supported on macOS.',
    );
  }

  @override
  Future<String> beginThumbnailUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
  ) async {
    throw UnsupportedError(
      'Custom thumbnail uploads are currently supported on macOS.',
    );
  }

  @override
  Future<int> appendThumbnailChunk(
    String uploadId,
    int offset,
    Uint8List chunk,
  ) async {
    throw UnsupportedError(
      'Custom thumbnail uploads are currently supported on macOS.',
    );
  }

  @override
  Future<String> commitThumbnailUpload(String uploadId) async {
    throw UnsupportedError(
      'Custom thumbnail uploads are currently supported on macOS.',
    );
  }

  @override
  Future<void> abortThumbnailUpload(String uploadId) async {}

  @override
  Future<void> clearProjectThumbnail(String projectId) async {
    throw UnsupportedError(
      'Custom thumbnails are currently supported on macOS.',
    );
  }

  @override
  Future<String?> getProjectThumbnailPath(String projectId) async => null;

  @override
  Future<String?> exportProjectThumbnail(
    String projectId,
    String suggestedName,
  ) async => null;

  @override
  Future<String?> chooseBackground() async =>
      (await _chooseBackground().toDart)?.toDart;

  @override
  Future<String> backgroundPath(String id) async =>
      (await _backgroundPath(id).toDart).toDart;

  @override
  Future<String> storage(FolderAction action) async =>
      (await _storage(action.name).toDart).toDart;

  @override
  Future<String> preferences() async => _preferences().toDart;

  @override
  Future<void> setPreferences(String json) async => _setPreferences(json);

  @override
  Future<String> openProject(String id) async {
    final raw = (await _openProject(id).toDart).toDart;
    final script = _scripts[id];
    if (script == null) return raw;
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final project = map['project'];
    if (project is Map<String, dynamic>) {
      project['scriptText'] = script;
      return jsonEncode(map);
    }
    return raw;
  }

  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {
    await _updateEdit(id, editJson, revision).toDart;
  }

  @override
  Future<void> updateScript(String id, String scriptText) async {
    _scripts[id] = scriptText;
  }

  @override
  Future<void> saveProject() async => await _saveProject().toDart;

  @override
  Future<void> closeProject() async => await _closeProject().toDart;

  @override
  Future<void> editorCommand(EditorAction action, double value) async {
    await _editorCommand(action.name, value).toDart;
  }

  @override
  Future<String> editorStatus() async => _editorStatus().toDart;

  @override
  Future<String> thumbnail(String id, int timeMs, int generation) async =>
      (await _thumbnail(id, timeMs).toDart).toDart;

  @override
  Future<List<double>> waveform(String id) async {
    final raw = (await _waveform(id).toDart).toDart;
    final list = jsonDecode(raw) as List;
    return [for (final v in list) (v as num).toDouble()];
  }

  @override
  Future<String?> exportMovie(ExportOptions options, String name) async {
    final json = jsonEncode({
      'height': options.height,
      'fps': options.fps,
      'hevc': options.hevc,
      'mbps': options.mbps,
      'rangeJson': options.rangeJson,
      'omitAudio': options.omitAudio ?? false,
    });
    return (await _exportMovie(json, name).toDart)?.toDart;
  }

  @override
  Future<void> cancelExport() async => _cancelExport();

  @override
  Future<String> exportMetadata() async => _exportMetadata().toDart;

  @override
  Future<void> previewQuality(int height) async => _previewQuality(height);

  @override
  Future<void> previewRanges(String id, String? editJson) async =>
      _previewRanges(id, editJson);

  @override
  Future<String> mcpCredential(bool rotate) async {
    throw UnsupportedError(
      'Web uses the paired local Dart MCP bridge instead of macOS Keychain.',
    );
  }

  @override
  Future<List<QuietSection>> analyzeAudio(AudioRequest request) async {
    final reqJson = jsonEncode({
      'operation': request.operation,
      'projectId': request.projectId,
      'spans': [
        for (final s in request.spans) {'start': s.start, 'end': s.end},
      ],
      'threshold': request.threshold,
      'minimum': request.minimum,
      'before': request.before,
      'after': request.after,
      'pause': request.pause,
      'adaptive': request.adaptive,
    });
    final raw = (await _analyzeAudio(reqJson).toDart).toDart;
    final list = jsonDecode(raw) as List;
    return [
      for (final s in list)
        QuietSection(
          start: (s['start'] as num).toInt(),
          end: (s['end'] as num).toInt(),
          duration: (s['duration'] as num).toInt(),
          dbfs: (s['dbfs'] as num).toDouble(),
          cutStart: (s['cutStart'] as num).toInt(),
          cutEnd: (s['cutEnd'] as num).toInt(),
        ),
    ];
  }

  @override
  Future<double> analysisProgress(String operation) async =>
      _analysisProgress(operation).toDartDouble;

  @override
  Future<void> cancelAnalysis(String operation) async =>
      _cancelAnalysis(operation);

  @override
  Future<SpeechResult> analyzeSpeech(SpeechRequest request) async =>
      SpeechResult(
        available: false,
        locale: request.locale ?? 'en-US',
        segments: const [],
        reason: 'On-device speech recognition is currently supported on macOS.',
      );

  @override
  Future<double> speechProgress(String operation) async => 0.0;

  @override
  Future<void> cancelSpeech(String operation) async {}

  @override
  Future<String> speechAvailability() async =>
      '{"available":false,"supportsOnDevice":false,"authorizationStatus":"unsupported","reason":"On-device speech recognition is currently supported on macOS."}';

  @override
  Future<List<FrameSample>> sampleFrames(
    String id,
    String editJson,
    String source,
    List<int> times,
    int width,
    int height,
    bool png,
    double quality,
    bool measure,
  ) async {
    final raw = (await _sampleFrames(
      id,
      editJson,
      source,
      jsonEncode(times),
      width,
      height,
      png,
      quality,
      measure,
    ).toDart).toDart;
    final list = jsonDecode(raw) as List;
    return [
      for (final item in list)
        FrameSample(
          image: Uint8List.fromList(base64Decode(item['image'] as String)),
          actualMs: (item['actualMs'] as num).toInt(),
          width: (item['width'] as num).toInt(),
          height: (item['height'] as num).toInt(),
          change: (item['change'] as num).toDouble(),
        ),
    ];
  }

  @override
  // ignore: non_constant_identifier_names
  String get pigeonVar_messageChannelSuffix => '';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void attachWebRecorderListener(
  RecorderHostApi host,
  RecorderFlutterApi? listener,
) {
  if (host is WebRecorderHostApi) {
    host.attachListener(listener);
  }
}

FrameCastPlatformBundle createPlatformBundle() {
  final capsService = WebPlatformCapabilitiesService();
  return FrameCastPlatformBundle(
    capabilitiesService: capsService,
    capabilities: capsService.current(),
    recorderApi: WebRecorderHostApi(),
    projectApi: WebProjectApi(),
    transportFactory: null,
  );
}
