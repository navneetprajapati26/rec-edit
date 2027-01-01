import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../core/platform/platform_selection.dart';
import '../../../../generated/recorder.g.dart';

/// Returned by `StudioScreen` when recording directly into an existing
/// multi-clip project (`targetProjectId != null` or `returnAssetOnFinish`).
class StudioCaptureResult {
  const StudioCaptureResult({
    required this.projectId,
    required this.assetId,
    required this.captureMode,
    required this.durationMs,
    this.path,
  });

  final String projectId;
  final String assetId;
  final CaptureMode captureMode;
  final int durationMs;
  final String? path;

  String get captureModeWire => switch (captureMode) {
    CaptureMode.screenCamera => 'screen_camera',
    CaptureMode.screenOnly => 'screen_only',
    CaptureMode.cameraOnly => 'camera_only',
  };

  Map<String, dynamic> toJson() => {
    'projectId': projectId,
    'assetId': assetId,
    'captureMode': captureModeWire,
    'durationMs': durationMs,
    if (path != null) 'path': path,
  };
}

abstract class RecordingController extends ChangeNotifier
    implements RecorderFlutterApi {
  RecordingController(this.host) {
    if (kIsWeb) {
      attachWebRecorderListener(host, this);
    } else {
      RecorderFlutterApi.setUp(this);
    }
    unawaited(_restore());
  }

  final RecorderHostApi host;
  RecorderState state = RecorderState.idle;
  int? textureId;
  int durationMs = 0;
  double level = 0;
  RecordingResult? movie;
  String? problem;
  bool changing = false;
  bool _closed = false;

  Future<void> _restore() async {
    try {
      final status = await host.getRecordingStatus();
      if (_closed || changing) return;
      state = status.state;
      textureId = status.textureId;
      durationMs = status.durationMs;
      if (state == RecorderState.playback) {
        movie = await host.getCurrentRecording();
      }
      if (!_closed) notifyListeners();
    } catch (error) {
      debugPrint('Recorder status unavailable: $error');
    }
  }

  Future<void> _command(Future<void> Function() action) async {
    if (changing || _closed) return;
    changing = true;
    problem = null;
    notifyListeners();
    try {
      await action();
    } catch (error) {
      problem ??= error.toString();
    } finally {
      changing = false;
      if (!_closed) notifyListeners();
    }
  }

  Future<void> preview(RecordingConfiguration config) => _command(() async {
    durationMs = 0;
    textureId = await host.startPreview(config);
  });
  Future<void> stopPreview() => _command(host.stopPreview);
  Future<void> record() => _command(host.startRecording);
  Future<void> finish() => _command(() async {
    movie = await host.stopRecording();
  });
  Future<void> player(PlayerCommand command) =>
      _command(() => host.controlPlayer(command));
  Future<void> reset() => _command(() async {
    await host.disposeRecorder();
    movie = null;
    durationMs = 0;
    textureId = null;
    level = 0;
  });

  @override
  void onRecordingStateChanged(RecorderState state) {
    this.state = state;
    if (state == RecorderState.idle || state == RecorderState.failed) {
      textureId = null;
      level = 0;
    }
    notifyListeners();
  }

  @override
  void onPreviewReady(int textureId) {
    this.textureId = textureId;
    notifyListeners();
  }

  @override
  void onRecordingDurationChanged(int durationMs) {
    this.durationMs = durationMs;
    notifyListeners();
  }

  @override
  void onMicrophoneLevelChanged(double level) {
    this.level = level;
    notifyListeners();
  }

  @override
  void onRecordingCompleted(RecordingResult result) {
    movie = result;
    durationMs = result.durationMs;
    notifyListeners();
  }

  @override
  void onRecordingError(RecordingError error) {
    problem = error.message;
    notifyListeners();
  }

  @override
  void onDeviceDisconnected(String device) {
    problem = device;
    notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    if (kIsWeb) {
      attachWebRecorderListener(host, null);
    } else {
      RecorderFlutterApi.setUp(null);
    }
    super.dispose();
  }
}
