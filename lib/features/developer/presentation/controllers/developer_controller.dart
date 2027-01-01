import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../../../core/platform/platform_selection.dart';
import '../../../../generated/recorder.g.dart';
import '../../../studio/presentation/controllers/recording_controller.dart';

final developerControllerProvider = ChangeNotifierProvider.autoDispose(
  (ref) => DeveloperController(ref.read(platformBundleProvider).recorderApi),
);

class DeveloperController extends RecordingController {
  DeveloperController(super.host);

  bool _disposed = false;
  bool busy = false;
  bool running = false;
  int tick = 0;
  String? error;
  String? nativeVersion;
  SystemInformation? information;

  Future<void> loadInformation() => _perform(() async {
    final info = await host.getSystemInformation();
    final version = await host.getNativeVersion();
    information = info;
    nativeVersion = version;
  });

  Future<void> start() => _perform(() async {
    await host.startTestTimer();
    tick = 0;
    running = true;
  });

  Future<void> stop() => _perform(() async {
    await host.stopTestTimer();
    running = false;
  });

  Future<void> _perform(Future<void> Function() action) async {
    if (busy || _disposed) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await action();
    } catch (exception) {
      error = exception.toString();
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void onTimerTick(int tick) {
    if (!running) return;
    this.tick = tick;
    notifyListeners();
  }

  @override
  void onNativeError(String message) {
    error = message;
    running = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (running || busy) {
      unawaited(
        host.stopTestTimer().catchError((Object error) {
          debugPrint('Timer cleanup: $error');
        }),
      );
    }
    super.dispose();
  }
}
