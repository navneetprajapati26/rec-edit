import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/platform_selection.dart';
import '../../../../generated/recorder.g.dart';

/// Not `autoDispose`: the timer and the last result stay when the panel closes.
final developerProvider = NotifierProvider<DeveloperNotifier, DeveloperState>(
  DeveloperNotifier.new,
);

/// One snapshot of the developer panel. [DeveloperNotifier] replaces it.
@immutable
class DeveloperState {
  const DeveloperState({
    this.busy = false,
    this.running = false,
    this.tick = 0,
    this.error,
    this.nativeVersion,
    this.information,
  });

  final bool busy;
  final bool running;
  final int tick;
  final String? error;
  final String? nativeVersion;
  final SystemInformation? information;

  /// Nullable fields take a function, so that `error: () => null` (clear it)
  /// differs from leaving `error` out (keep it).
  DeveloperState copyWith({
    bool? busy,
    bool? running,
    int? tick,
    ValueGetter<String?>? error,
    ValueGetter<String?>? nativeVersion,
    ValueGetter<SystemInformation?>? information,
  }) => DeveloperState(
    busy: busy ?? this.busy,
    running: running ?? this.running,
    tick: tick ?? this.tick,
    error: error == null ? this.error : error(),
    nativeVersion: nativeVersion == null ? this.nativeVersion : nativeVersion(),
    information: information == null ? this.information : information(),
  );
}

/// Only one object can receive the events of the recorder: `RecordingNotifier`.
/// It calls [onTimerTick] and [onNativeError] here.
class DeveloperNotifier extends Notifier<DeveloperState> {
  late RecorderHostApi _host;

  @override
  DeveloperState build() {
    final host = _host = ref.read(platformBundleProvider).recorderApi;
    // `state` cannot be read in onDispose, so remember the latest one.
    var latest = const DeveloperState();
    listenSelf((_, next) => latest = next);
    ref.onDispose(() {
      if (!latest.running && !latest.busy) return;
      unawaited(
        host.stopTestTimer().catchError((Object error) {
          debugPrint('Timer cleanup: $error');
        }),
      );
    });
    return latest;
  }

  Future<void> loadInformation() => _perform(() async {
    final info = await _host.getSystemInformation();
    final version = await _host.getNativeVersion();
    if (!ref.mounted) return;
    state = state.copyWith(
      information: () => info,
      nativeVersion: () => version,
    );
  });

  Future<void> start() => _perform(() async {
    await _host.startTestTimer();
    if (!ref.mounted) return;
    state = state.copyWith(tick: 0, running: true);
  });

  Future<void> stop() => _perform(() async {
    await _host.stopTestTimer();
    if (!ref.mounted) return;
    state = state.copyWith(running: false);
  });

  Future<void> _perform(Future<void> Function() action) async {
    if (!ref.mounted || state.busy) return;
    state = state.copyWith(busy: true, error: () => null);
    try {
      await action();
      if (!ref.mounted) return;
      state = state.copyWith(busy: false);
    } catch (exception) {
      if (!ref.mounted) return;
      state = state.copyWith(busy: false, error: exception.toString);
    }
  }

  void onTimerTick(int tick) {
    if (!state.running) return;
    state = state.copyWith(tick: tick);
  }

  void onNativeError(String message) {
    state = state.copyWith(error: () => message, running: false);
  }
}
