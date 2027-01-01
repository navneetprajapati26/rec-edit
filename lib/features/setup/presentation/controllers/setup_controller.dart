import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../../../core/platform/platform_selection.dart';
import '../../../../core/workspace/workspace.dart';
import '../../../../generated/recorder.g.dart';

final setupProvider = ChangeNotifierProvider.autoDispose(
  (ref) => SetupController(
    ref.read(platformBundleProvider).recorderApi,
    ref.read(workspaceProvider).prefs,
  )..refresh(),
);

class SetupController extends ChangeNotifier {
  SetupController(this.host, [Map<String, dynamic> defaults = const {}]) {
    if ((defaults['camera'] ?? '') != '') {
      selection['Camera'] = defaults['camera'];
    }
    if ((defaults['mic'] ?? '') != '') {
      selection['Microphone'] = defaults['mic'];
    }
  }
  final RecorderHostApi host;
  RecorderPermissions? permissions;
  DeviceInventory? inventory;
  bool busy = false;
  bool _disposed = false;
  String? error;
  final selection = <String, String>{};
  final disconnected = <String>{};
  CaptureMode captureMode = CaptureMode.screenCamera;
  String scriptText = '';

  void setCaptureMode(CaptureMode mode, {bool notify = true}) {
    if (captureMode == mode) return;
    captureMode = mode;
    if (notify) notifyListeners();
  }

  void setScriptText(String text) {
    if (scriptText == text) return;
    scriptText = text;
    notifyListeners();
  }

  void select(String category, String id) {
    if (category == 'Window') selection.remove('Display');
    if (category == 'Display') selection.remove('Window');
    selection[category] = id;
    disconnected.remove(category);
    notifyListeners();
  }

  RecordingConfiguration? get configuration {
    final camera = selection['Camera'];
    final microphone = selection['Microphone'];
    final window = selection['Window'];
    final source = window ?? selection['Display'];
    if (busy || error != null || microphone == null) {
      return null;
    }
    final normalizedScript = scriptText.trim().isEmpty ? null : scriptText;
    if (captureMode == CaptureMode.cameraOnly) {
      if (camera == null) return null;
      return RecordingConfiguration(
        cameraId: camera,
        microphoneId: microphone,
        sourceId: '',
        kind: SourceKind.display,
        captureMode: CaptureMode.cameraOnly,
        scriptText: normalizedScript,
      );
    }
    if (source == null) {
      return null;
    }
    if (captureMode == CaptureMode.screenOnly) {
      return RecordingConfiguration(
        cameraId: '',
        microphoneId: microphone,
        sourceId: source,
        kind: window == null ? SourceKind.display : SourceKind.window,
        captureMode: CaptureMode.screenOnly,
        scriptText: normalizedScript,
      );
    }
    if (camera == null) {
      return null;
    }
    return RecordingConfiguration(
      cameraId: camera,
      microphoneId: microphone,
      sourceId: source,
      kind: window == null ? SourceKind.display : SourceKind.window,
      captureMode: CaptureMode.screenCamera,
      scriptText: normalizedScript,
    );
  }

  Future<void> refresh([PermissionKind? request]) async {
    if (busy || _disposed) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      if (request != null) await host.requestPermission(request);
      final devices = await host.refreshDevices();
      permissions = await host.checkPermissions();
      inventory = devices;
      final ids = {
        'Camera': devices.cameras.map((d) => d.id),
        'Microphone': devices.microphones.map((d) => d.id),
        'Display': devices.displays.map((d) => d.id),
        'Window': devices.windows.map((d) => d.id),
      };
      selection.removeWhere((category, id) {
        if (ids[category]!.contains(id)) return false;
        disconnected.add(category);
        return true;
      });
    } catch (exception) {
      inventory = null;
      error = exception.toString();
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
