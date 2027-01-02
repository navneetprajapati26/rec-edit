import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/services.dart' show BinaryMessenger;

import '../../features/editor/domain/edit_model.dart'
    show maxDescriptionBytes, maxDescriptionChars, normalizeProjectTags;
import '../../generated/recorder.g.dart';
import 'capabilities.dart';
import 'services.dart';

// ---- Modern dart:js_interop bindings to globalThis.recedit ----
@JS('recedit.detectCapabilities')
external JSPromise<JSString> _detectCapabilities();
@JS('recedit.checkPermissions')
external JSPromise<JSString> _checkPermissions();
@JS('recedit.requestPermission')
external JSPromise<JSString> _requestPermission(String kind);
@JS('recedit.listDevices')
external JSPromise<JSString> _listDevices();
@JS('recedit.startPreview')
external JSPromise<JSNumber> _startPreview(String configJson);
@JS('recedit.stopPreview')
external JSPromise _stopPreview();
@JS('recedit.updatePreviewLayout')
external void _updatePreviewLayout(String layoutJson);
@JS('recedit.startRecording')
external JSPromise _startRecording();
@JS('recedit.stopRecording')
external JSPromise<JSString> _stopRecording();
@JS('recedit.getRecordingStatus')
external JSString _getRecordingStatus();
@JS('recedit.listProjects')
external JSPromise<JSString> _listProjects();
@JS('recedit.openProject')
external JSPromise<JSString> _openProject(String id);
@JS('recedit.updateEdit')
external JSPromise _updateEdit(String id, String editJson, int revision);
@JS('recedit.saveProject')
external JSPromise _saveProject();
@JS('recedit.closeProject')
external JSPromise _closeProject();
@JS('recedit.editorCommand')
external JSPromise _editorCommand(String action, double value);
@JS('recedit.editorStatus')
external JSString _editorStatus();
@JS('recedit.previewQuality')
external void _previewQuality(int height);
@JS('recedit.previewRanges')
external void _previewRanges(String id, String? editJson);
@JS('recedit.updateMetadata')
external JSPromise<JSString> _updateMetadata(String id, String patch);
@JS('recedit.setThumbnail')
external JSPromise<JSString> _setThumbnail(
  String id,
  JSUint8Array bytes,
  String mime,
);
@JS('recedit.setThumbnailFromAsset')
external JSPromise<JSString> _setThumbnailFromAsset(String id, String assetId);
@JS('recedit.clearThumbnail')
external JSPromise _clearThumbnail(String id);
@JS('recedit.customThumbnail')
external JSPromise<JSString?> _customThumbnail(String id);
@JS('recedit.downloadThumbnail')
external JSPromise<JSString?> _downloadThumbnail(String id, String name);
@JS('recedit.speechAvailability')
external JSPromise<JSString> _speechAvailability(String locale);
@JS('recedit.analyzeSpeech')
external JSPromise<JSString> _analyzeSpeech(
  String operation,
  String id,
  String ranges,
  String locale,
  String? assetId,
);
@JS('recedit.cancelSpeech')
external void _cancelSpeech(String operation);
@JS('recedit.speechProgress')
external double _speechProgress(String operation);
@JS('recedit.createContainer')
external JSPromise<JSString> _createContainer(
  String name,
  String? layout,
  String? script,
);
@JS('recedit.importAsset')
external JSPromise<JSString?> _importAsset(String projectId);
@JS('recedit.importAssets')
external JSPromise<JSString> _importAssets(String projectId);
@JS('recedit.registerPlaceholder')
external JSPromise<JSString> _registerPlaceholder(String id, String asset);
@JS('recedit.assetAction')
external JSPromise<JSString?> _assetAction(
  String id,
  String asset,
  String action,
  int time,
);
@JS('recedit.finalizeRecording')
external JSPromise<JSString> _finalizeRecording(
  String id,
  String asset,
  String label,
  String mode,
);
@JS('recedit.assetPlayerCommand')
external JSPromise _assetPlayerCommand(String action, double value);
@JS('recedit.assetPlayerStatus')
external JSString _assetPlayerStatus();
@JS('recedit.closeAssetPlayer')
external void _closeAssetPlayer();
@JS('recedit.finishUpload')
external JSPromise<JSString> _finishUpload(
  String id,
  String mime,
  JSUint8Array bytes,
  String options,
);
@JS('recedit.importVisual')
external JSPromise<JSString?> _importVisual(String id);
@JS('recedit.manage')
external JSPromise<JSString> _manage(String id, String action, String name);
@JS('recedit.importMovie')
external JSPromise<JSString?> _importMovie();
@JS('recedit.chooseBackground')
external JSPromise<JSString?> _chooseBackground();
@JS('recedit.backgroundPath')
external JSPromise<JSString> _backgroundPath(String id);
@JS('recedit.storage')
external JSPromise<JSString> _storage(String action);
@JS('recedit.preferences')
external JSString _preferences();
@JS('recedit.setPreferences')
external void _setPreferences(String json);
@JS('recedit.thumbnail')
external JSPromise<JSString> _thumbnail(String id, int timeMs);
@JS('recedit.waveform')
external JSPromise<JSString> _waveform(String id);
@JS('recedit.analyzeAudio')
external JSPromise<JSString> _analyzeAudio(String requestJson);
@JS('recedit.analysisProgress')
external JSNumber _analysisProgress(String operation);
@JS('recedit.cancelAnalysis')
external void _cancelAnalysis(String operation);
@JS('recedit.sampleFrames')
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
@JS('recedit.exportMovie')
external JSPromise<JSString?> _exportMovie(String optionsJson, String name);
@JS('recedit.cancelExport')
external void _cancelExport();
@JS('recedit.exportMetadata')
external JSString _exportMetadata();
@JS('recedit.startTestTimer')
external void _startTestTimer();
@JS('recedit.stopTestTimer')
external void _stopTestTimer();

@JS('RECeditPhone.startPairing')
external JSPromise<JSString> _startPairing();
@JS('RECeditPhone.disconnect')
external void _disconnectPhone();
@JS('RECeditPhone.switchCamera')
external void _switchPhoneCamera();
@JS('RECeditPhone.status')
external JSString _phoneStatus();
@JS('RECeditPhone.listen')
external void _listenToPhone(JSFunction callback);

PhoneLinkStatus _parsePhone(String raw) {
  final map = jsonDecode(raw) as Map<String, dynamic>;
  return PhoneLinkStatus(
    state: PhoneLinkState.values.byName(map['state'] as String),
    code: map['code'] as String?,
    expiresInMs: (map['expiresInMs'] as num?)?.toInt(),
    cameraId: map['cameraId'] as String?,
    deviceName: map['deviceName'] as String?,
    message: map['message'] as String?,
  );
}

/// A phone as the camera of the web app. See web/recedit_phone.js.
class WebPhoneCameraApi implements PhoneCameraApi {
  @override
  // ignore: non_constant_identifier_names
  final BinaryMessenger? pigeonVar_binaryMessenger = null;
  @override
  // ignore: non_constant_identifier_names
  final String pigeonVar_messageChannelSuffix = '';

  @override
  Future<PhoneLinkStatus> startPairing() async =>
      _parsePhone((await _startPairing().toDart).toDart);
  @override
  Future<void> disconnectPhone() async => _disconnectPhone();
  @override
  Future<PhoneLinkStatus> phoneLinkStatus() async =>
      _parsePhone(_phoneStatus().toDart);
  @override
  Future<void> switchPhoneCamera() async => _switchPhoneCamera();
}

PhoneCameraApi createPhoneCameraApi() => WebPhoneCameraApi();

void attachPhoneCameraEvents(PhoneCameraEvents events) => _listenToPhone(
  ((JSString status) => events.onPhoneLinkChanged(
    _parsePhone(status.toDart),
  )).toJS,
);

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
        disabled['screenCapture'] = 'Use desktop Chrome or Edge over HTTPS/localhost for screen capture.';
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
        disabled['embeddedMcpServer'] = 'Browsers cannot bind TCP servers. Pair with the local Dart MCP bridge.';
      }
      final phoneUnavailable = map['phoneUnavailable'] as String?;
      if (phoneUnavailable != null) {
        disabled['phoneAsCamera'] = phoneUnavailable;
      }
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
        maxRecordingHeight:
            (map['maxRecordingHeight'] as num?)?.toInt() ?? 1080,
        maxRecordingFps: (map['maxRecordingFps'] as num?)?.toInt() ?? 30,
        browserStorage: map['browserStorage'] == true,
        persistentDirectoryAccess: map['persistentDirectoryAccess'] == true,
        embeddedMcpServer: false,
        mcpBridgeAvailable: map['mcpBridgeAvailable'] == true,
        backgroundRecordingNote: 'MediaRecorder continues across tab switches and app switching. Closing this tab stops recording.',
        webglAvailable: map['webglAvailable'] == true,
        webCodecsAvailable: map['webCodecsAvailable'] == true,
        nativeFrameExtraction: map['nativeFrameExtraction'] == true,
        supportsRevealInFileManager: false,
        supportsFileSystemPicker: map['supportsFileSystemPicker'] == true,
        supportsOpfs: map['supportsOpfs'] == true,
        supportsIndexedDb: map['supportsIndexedDb'] == true,
        supportsMediaStore: false,
        supportsLocalNotifications: false,
        supportsMultiClipProjects: true,
        storageLabel: map['supportsOpfs'] == true
            ? 'Browser OPFS + IndexedDB'
            : 'Browser IndexedDB',
        fileManagerLabel: 'Download project JSON',
        phoneAsCamera: phoneUnavailable == null,
        supportsLoudness: true,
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
        supportsLoudness: true,
        displayName: 'Web Browser',
        screenCapture: true,
        cameraCapture: true,
        microphoneCapture: true,
        simultaneousCapture: true,
        supportedVideoCodecs: ['VP9', 'VP8'],
        supportedAudioCodecs: ['Opus'],
        supportedContainers: ['WebM'],
        supportedExportFormats: [
          'WebM',
          'MP4 (when WebCodecs H.264 supported)',
        ],
        h264Encoding: false,
        hevcEncoding: false,
        hardwareAcceleration: false,
        maxRecordingHeight: 1080,
        maxRecordingFps: 30,
        browserStorage: true,
        persistentDirectoryAccess: false,
        embeddedMcpServer: false,
        mcpBridgeAvailable: true,
        backgroundRecordingNote: 'MediaRecorder continues across tab switches and app switching. Closing this tab stops recording.',
        webglAvailable: true,
        webCodecsAvailable: false,
        nativeFrameExtraction: true,
        supportsRevealInFileManager: false,
        supportsFileSystemPicker: false,
        supportsOpfs: false,
        supportsIndexedDb: true,
        supportsMediaStore: false,
        supportsLocalNotifications: false,
        supportsMultiClipProjects: true,
        storageLabel: 'Browser Storage',
        fileManagerLabel: 'Download project JSON',
        disabledReasons: {
          'embeddedMcpServer': 'Browsers cannot bind TCP servers. Pair with the local Dart MCP bridge.',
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

  void _emitState(RecorderState state) =>
      _listener?.onRecordingStateChanged(state);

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
    deviceName: 'RECedit Web',
    processorArchitecture: 'wasm/js',
    availableDisplayCount: 1,
  );

  @override
  Future<String> getNativeVersion() async => '1.4.0-web';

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
  Future<List<CameraDevice>> getCameras() async =>
      (await refreshDevices()).cameras;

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
      'projectId': configuration.projectId,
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
      projectId: map['projectId'] as String?,
      assetId: map['assetId'] as String?,
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
    );
    final warning = map['folderWarning'] as String?;
    if (warning != null) {
      _listener?.onRecordingError(
        RecordingError(message: warning, stage: RecorderState.finalizing),
      );
    }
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
  Future<String?> importVisualClip(String projectId) async =>
      (await _importVisual(projectId).toDart)?.toDart;

  final _visualUploads =
      <
        String,
        ({
          String project,
          String mime,
          String? label,
          int size,
          BytesBuilder bytes,
        })
      >{};

  Future<String> _finishVisual(String id, Map<String, dynamic> options) async {
    final upload = _visualUploads.remove(id);
    if (upload == null || upload.bytes.length != upload.size) {
      throw const FormatException('Incomplete visual upload.');
    }
    return (await _finishUpload(
      upload.project,
      upload.mime,
      upload.bytes.takeBytes().toJS,
      jsonEncode({...options, 'label': upload.label}),
    ).toDart).toDart;
  }

  @override
  Future<String> beginVisualUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
    String? label,
  ) async {
    if (_visualUploads.length >= 4 ||
        expectedBytes <= 0 ||
        expectedBytes > 50 * 1024 * 1024 ||
        !const {
          'video/mp4',
          'video/quicktime',
          'video/x-m4v',
          'audio/mp4',
          'audio/mpeg',
          'audio/wav',
        }.contains(mimeType)) {
      throw const FormatException('Invalid visual upload.');
    }
    final id = 'visual-${++_nextUpload}';
    _visualUploads[id] = (
      project: projectId,
      mime: mimeType,
      label: label,
      size: expectedBytes,
      bytes: BytesBuilder(),
    );
    return id;
  }

  @override
  Future<int> appendVisualChunk(
    String uploadId,
    int offset,
    Uint8List chunk,
  ) async {
    final upload = _visualUploads[uploadId];
    if (upload == null ||
        offset != upload.bytes.length ||
        chunk.isEmpty ||
        chunk.length > 65536 ||
        offset + chunk.length > upload.size) {
      throw const FormatException('Invalid visual chunk.');
    }
    upload.bytes.add(chunk);
    return upload.bytes.length;
  }

  @override
  Future<String> commitVisualUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? transcriptRef,
  ) async {
    return _finishVisual(uploadId, {
      'visual': true,
      'origin': origin,
      'prompt': ?prompt,
      'transcriptRef': ?transcriptRef,
    });
  }

  @override
  Future<void> abortVisualUpload(String uploadId) async {
    _visualUploads.remove(uploadId);
  }

  @override
  Future<String> createEmptyProject(
    String name,
    String? layoutJson,
    String? scriptText,
  ) async =>
      (await _createContainer(name, layoutJson, scriptText).toDart).toDart;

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
  ) async => (await _registerPlaceholder(
    projectId,
    jsonEncode({
      'kind': 'ai_placeholder',
      'label': label.trim().isEmpty ? 'Placeholder' : label.trim(),
      'mediaDurationMs': durationMs,
      'width': width,
      'height': height,
      'fps': 30,
      'channels': 0,
      'audioRate': 0,
      'tracks': {},
      'origin': 'placeholder',
      'metadata': {
        'prompt': ?prompt,
        'scriptBeatRef': ?scriptBeatRef,
        'transcriptRef': ?transcriptRef,
      },
    }),
  ).toDart).toDart;

  @override
  Future<String?> importAsset(String projectId) async =>
      (await _importAsset(projectId).toDart)?.toDart;

  @override
  Future<List<String>> importAssets(String projectId) async {
    final raw = (await _importAssets(projectId).toDart).toDart;
    return [for (final asset in jsonDecode(raw) as List) jsonEncode(asset)];
  }

  @override
  Future<MediaFolderInfo?> chooseMediaFolder(MediaFolder folder) async => null;

  @override
  Future<MediaFolderInfo?> mediaFolder(MediaFolder folder) async => null;

  @override
  Future<void> forgetMediaFolder(MediaFolder folder) async {}

  @override
  Future<List<FolderFile>> importFolderFiles() async => const [];

  @override
  Future<String> importFolderFile(
    String projectId,
    String path,
    String? label,
    String origin,
  ) async =>
      throw UnsupportedError('Folder import is available in the Mac app.');

  @override
  Future<List<VoiceInfo>> voices() async => const [];

  @override
  Future<String> createVoiceAsset(VoiceRequest request) async =>
      throw UnsupportedError('Voice clips are available in the Mac app.');

  @override
  Future<String> commitAssetUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? scriptBeatRef,
    String? transcriptRef,
    String? replaceClipId,
  ) async {
    return _finishVisual(uploadId, {
      'origin': origin,
      'prompt': ?prompt,
      'transcriptRef': ?transcriptRef,
      'scriptBeatRef': ?scriptBeatRef,
      'replaceClipId': ?replaceClipId,
    });
  }

  @override
  Future<void> revealAsset(String projectId, String assetId) async {
    await _assetAction(projectId, assetId, 'reveal', 0).toDart;
  }

  @override
  Future<void> deleteAsset(String projectId, String assetId) async {
    await _assetAction(projectId, assetId, 'delete', 0).toDart;
  }

  @override
  Future<String> finalizeRecordedAsset(
    String projectId,
    String assetId,
    String label,
    String captureMode,
  ) async => (await _finalizeRecording(
    projectId,
    assetId,
    label,
    captureMode,
  ).toDart).toDart;

  @override
  Future<String?> getAssetThumbnail(
    String projectId,
    String assetId,
    int timeMs,
  ) async => (await _assetAction(
    projectId,
    assetId,
    'thumbnail',
    timeMs,
  ).toDart)?.toDart;

  @override
  Future<List<double>> getAssetWaveform(
    String projectId,
    String assetId,
  ) async {
    final raw = await _assetAction(projectId, assetId, 'waveform', 0).toDart;
    return (jsonDecode(raw?.toDart ?? '[]') as List)
        .cast<num>()
        .map((n) => n.toDouble())
        .toList();
  }

  @override
  Future<String> openAssetPreview(String projectId, String assetId) async =>
      (await _assetAction(projectId, assetId, 'preview', 0).toDart)!.toDart;

  @override
  Future<void> assetPreviewCommand(String action, double value) async {
    await _assetPlayerCommand(action, value).toDart;
  }

  @override
  Future<String> assetPreviewStatus() async => _assetPlayerStatus().toDart;

  @override
  Future<void> closeAssetPreview() async => _closeAssetPlayer();

  @override
  Future<String> updateProjectMetadata(
    String id,
    String? name,
    String? description,
    List<String>? tags,
  ) async {
    if (name != null && name.trim().isEmpty) {
      throw const FormatException('Project name cannot be empty.');
    }
    if (description != null &&
        (description.length > maxDescriptionChars ||
            utf8.encode(description).length > maxDescriptionBytes)) {
      throw const FormatException('Project description is too long.');
    }
    return (await _updateMetadata(
      id,
      jsonEncode({
        if (name != null) 'name': name.trim(),
        'description': ?description,
        if (tags != null) 'tags': normalizeProjectTags(tags),
      }),
    ).toDart).toDart;
  }

  @override
  Future<void> setPublishTexts(String id, String? json) =>
      throw UnsupportedError('Publishing needs the Mac app.');

  final _thumbnailUploads =
      <String, ({String project, String mime, int size, BytesBuilder data})>{};
  int _nextUpload = 0;

  @override
  Future<String> beginThumbnailUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
  ) async {
    if (!const {'image/png', 'image/jpeg', 'image/webp'}.contains(mimeType) ||
        expectedBytes < 1 ||
        expectedBytes > 10 * 1024 * 1024 ||
        _thumbnailUploads.length >= 4) {
      throw const FormatException(
        'Invalid thumbnail upload or too many active uploads.',
      );
    }
    final id = 'thumbnail-${++_nextUpload}';
    _thumbnailUploads[id] = (
      project: projectId,
      mime: mimeType,
      size: expectedBytes,
      data: BytesBuilder(),
    );
    return id;
  }

  @override
  Future<int> appendThumbnailChunk(
    String uploadId,
    int offset,
    Uint8List chunk,
  ) async {
    final upload = _thumbnailUploads[uploadId];
    if (upload == null ||
        offset != upload.data.length ||
        chunk.isEmpty ||
        chunk.length > 65536 ||
        offset + chunk.length > upload.size) {
      throw const FormatException('Invalid thumbnail chunk.');
    }
    upload.data.add(chunk);
    return upload.data.length;
  }

  @override
  Future<String> commitThumbnailUpload(String uploadId) async {
    final upload = _thumbnailUploads.remove(uploadId);
    if (upload == null || upload.data.length != upload.size) {
      throw const FormatException('Incomplete thumbnail.');
    }
    return (await _setThumbnail(
      upload.project,
      upload.data.takeBytes().toJS,
      upload.mime,
    ).toDart).toDart;
  }

  @override
  Future<void> abortThumbnailUpload(String uploadId) async {
    _thumbnailUploads.remove(uploadId);
  }

  @override
  Future<String> setThumbnailFromAsset(
    String projectId,
    String assetId,
  ) async =>
      (await _setThumbnailFromAsset(projectId, assetId).toDart).toDart;

  @override
  Future<void> clearProjectThumbnail(String projectId) async {
    await _clearThumbnail(projectId).toDart;
  }

  @override
  Future<String?> getProjectThumbnailPath(String projectId) async =>
      (await _customThumbnail(projectId).toDart)?.toDart;

  @override
  Future<String?> exportProjectThumbnail(
    String projectId,
    String suggestedName,
  ) async =>
      (await _downloadThumbnail(projectId, suggestedName).toDart)?.toDart;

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
      'targetLufs': options.targetLufs,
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
      'assetId': request.assetId,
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
  Future<SpeechResult> analyzeSpeech(SpeechRequest request) async {
    final locale = request.locale ?? 'en-US';
    final raw = await _analyzeSpeech(
      request.operation,
      request.projectId,
      jsonEncode([
        for (final span in request.spans) [span.start, span.end],
      ]),
      locale,
      request.assetId,
    ).toDart;
    final result = jsonDecode(raw.toDart) as Map;
    return SpeechResult(
      available: result['available'] as bool,
      locale: locale,
      reason: result['reason'] as String?,
      segments: [
        for (final item in result['segments'] as List)
          SpeechSegment(
            start: item['start'] as int,
            end: item['end'] as int,
            text: item['text'] as String,
          ),
      ],
    );
  }

  @override
  Future<double> speechProgress(String operation) async =>
      _speechProgress(operation);

  @override
  Future<void> cancelSpeech(String operation) async => _cancelSpeech(operation);

  @override
  Future<String> speechAvailability() async =>
      (await _speechAvailability('en-US').toDart).toDart;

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

RECeditPlatformBundle createPlatformBundle() {
  final capsService = WebPlatformCapabilitiesService();
  return RECeditPlatformBundle(
    capabilitiesService: capsService,
    capabilities: capsService.current(),
    recorderApi: WebRecorderHostApi(),
    projectApi: WebProjectApi(),
    transportFactory: null,
  );
}
