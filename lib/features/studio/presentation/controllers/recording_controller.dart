import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/platform_selection.dart';
import '../../../../generated/recorder.g.dart';
import '../../../developer/presentation/controllers/developer_controller.dart';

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

/// Not `autoDispose`: once the studio has opened, this lives as long as the app.
/// Opening the studio again shows the same state, such as the last problem.
final recordingProvider = NotifierProvider<RecordingNotifier, RecordingState>(
  RecordingNotifier.new,
);

/// One snapshot of the recorder. It never changes: [RecordingNotifier] replaces
/// it, so read the provider again after an `await` or a command.
///
/// [level] and [durationMs] change many times a second. Watch them only in the
/// small widgets that show them.
@immutable
class RecordingState {
  const RecordingState({
    this.state = RecorderState.idle,
    this.textureId,
    this.durationMs = 0,
    this.level = 0,
    this.movie,
    this.problem,
    this.changing = false,
  });

  final RecorderState state;
  final int? textureId;
  final int durationMs;
  final double level;
  final RecordingResult? movie;
  final String? problem;

  /// True while a command runs. Other commands do nothing until it is done.
  final bool changing;

  /// Nullable fields take a function, so that `movie: () => null` (clear it)
  /// differs from leaving `movie` out (keep it).
  RecordingState copyWith({
    RecorderState? state,
    ValueGetter<int?>? textureId,
    int? durationMs,
    double? level,
    ValueGetter<RecordingResult?>? movie,
    ValueGetter<String?>? problem,
    bool? changing,
  }) => RecordingState(
    state: state ?? this.state,
    textureId: textureId == null ? this.textureId : textureId(),
    durationMs: durationMs ?? this.durationMs,
    level: level ?? this.level,
    movie: movie == null ? this.movie : movie(),
    problem: problem == null ? this.problem : problem(),
    changing: changing ?? this.changing,
  );
}

/// The only receiver of [RecorderFlutterApi]. It passes the events of the
/// developer panel on to [DeveloperNotifier].
class RecordingNotifier extends Notifier<RecordingState>
    implements RecorderFlutterApi {
  late RecorderHostApi _host;
  bool _quiet = false;

  @override
  RecordingState build() {
    final host = _host = ref.read(platformBundleProvider).recorderApi;
    if (kIsWeb) {
      attachWebRecorderListener(host, this);
    } else {
      RecorderFlutterApi.setUp(this);
    }
    ref.onDispose(() {
      if (kIsWeb) {
        attachWebRecorderListener(host, null);
      } else {
        RecorderFlutterApi.setUp(null);
      }
    });
    // `state` cannot change before build() returns, so restore right after it.
    Future.microtask(_restore);
    return const RecordingState();
  }

  @override
  bool updateShouldNotify(RecordingState previous, RecordingState next) =>
      !_quiet && super.updateShouldNotify(previous, next);

  Future<void> _restore() async {
    try {
      final status = await _host.getRecordingStatus();
      if (!ref.mounted || state.changing) return;
      final playback = status.state == RecorderState.playback;
      // Without its movie, playback looks like "Saving project…". So store it
      // now, for events that arrive meanwhile, but tell the screen only when
      // the movie is here too.
      _quiet = playback;
      state = state.copyWith(
        state: status.state,
        textureId: () => status.textureId,
        durationMs: status.durationMs,
      );
      _quiet = false;
      if (!playback) return;
      final movie = await _host.getCurrentRecording();
      if (!ref.mounted) return;
      state = state.copyWith(movie: () => movie);
    } catch (error) {
      debugPrint('Recorder status unavailable: $error');
    }
  }

  /// Runs one command at a time. Events can arrive while [action] waits, so it
  /// must copy `state` as it is after the wait, never a copy from before.
  Future<void> _command(Future<void> Function() action) async {
    if (!ref.mounted || state.changing) return;
    state = state.copyWith(changing: true, problem: () => null);
    String? failure;
    try {
      await action();
    } catch (error) {
      failure = error.toString();
    }
    if (!ref.mounted) return;
    // A problem the recorder reported itself says more than the failed call.
    final problem = state.problem ?? failure;
    state = state.copyWith(changing: false, problem: () => problem);
  }

  Future<void> preview(RecordingConfiguration config) => _command(() async {
    state = state.copyWith(durationMs: 0);
    final textureId = await _host.startPreview(config);
    if (!ref.mounted) return;
    state = state.copyWith(textureId: () => textureId);
  });
  Future<void> stopPreview() => _command(() => _host.stopPreview());
  Future<void> record() => _command(() => _host.startRecording());
  Future<void> finish() => _command(() async {
    final movie = await _host.stopRecording();
    if (!ref.mounted) return;
    state = state.copyWith(movie: () => movie);
  });
  Future<void> player(PlayerCommand command) =>
      _command(() => _host.controlPlayer(command));
  Future<void> reset() => _command(() async {
    await _host.disposeRecorder();
    if (!ref.mounted) return;
    state = state.copyWith(
      movie: () => null,
      durationMs: 0,
      textureId: () => null,
      level: 0,
    );
  });

  @override
  void onRecordingStateChanged(RecorderState state) {
    if (!ref.mounted) return;
    final ended = state == RecorderState.idle || state == RecorderState.failed;
    this.state = this.state.copyWith(
      state: state,
      textureId: ended ? () => null : null,
      level: ended ? 0 : null,
    );
  }

  @override
  void onPreviewReady(int textureId) {
    if (!ref.mounted) return;
    state = state.copyWith(textureId: () => textureId);
  }

  @override
  void onRecordingDurationChanged(int durationMs) {
    if (!ref.mounted) return;
    state = state.copyWith(durationMs: durationMs);
  }

  @override
  void onMicrophoneLevelChanged(double level) {
    if (!ref.mounted) return;
    state = state.copyWith(level: level);
  }

  @override
  void onRecordingCompleted(RecordingResult result) {
    if (!ref.mounted) return;
    state = state.copyWith(movie: () => result, durationMs: result.durationMs);
  }

  @override
  void onRecordingError(RecordingError error) {
    if (!ref.mounted) return;
    state = state.copyWith(problem: () => error.message);
  }

  @override
  void onDeviceDisconnected(String device) {
    if (!ref.mounted) return;
    state = state.copyWith(problem: () => device);
  }

  @override
  void onTimerTick(int tick) {
    if (!ref.mounted) return;
    ref.read(developerProvider.notifier).onTimerTick(tick);
  }

  @override
  void onNativeError(String message) {
    if (!ref.mounted) return;
    ref.read(developerProvider.notifier).onNativeError(message);
  }
}
