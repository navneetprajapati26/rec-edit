import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/platform_selection.dart';
import '../../../../core/workspace/workspace.dart';
import '../../../../generated/recorder.g.dart';

final setupProvider = NotifierProvider.autoDispose<SetupNotifier, SetupState>(
  SetupNotifier.new,
);

/// One snapshot of the recording setup. It never changes: [SetupNotifier]
/// replaces it, so read the provider again after an `await` or an action.
@immutable
class SetupState {
  SetupState({
    this.permissions,
    this.inventory,
    this.busy = false,
    this.error,
    Map<String, String> selection = const {},
    Set<String> disconnected = const {},
    this.captureMode = CaptureMode.screenCamera,
    this.scriptText = '',
  }) : selection = Map.unmodifiable(selection),
       disconnected = Set.unmodifiable(disconnected);

  final RecorderPermissions? permissions;
  final DeviceInventory? inventory;
  final bool busy;
  final String? error;

  /// The chosen device id for 'Camera', 'Microphone', 'Display' or 'Window'.
  final Map<String, String> selection;

  /// Categories whose chosen device has gone.
  final Set<String> disconnected;
  final CaptureMode captureMode;
  final String scriptText;

  /// Nullable fields take a function, so that `error: () => null` (clear it)
  /// differs from leaving `error` out (keep it).
  SetupState copyWith({
    ValueGetter<RecorderPermissions?>? permissions,
    ValueGetter<DeviceInventory?>? inventory,
    bool? busy,
    ValueGetter<String?>? error,
    Map<String, String>? selection,
    Set<String>? disconnected,
    CaptureMode? captureMode,
    String? scriptText,
  }) => SetupState(
    permissions: permissions == null ? this.permissions : permissions(),
    inventory: inventory == null ? this.inventory : inventory(),
    busy: busy ?? this.busy,
    error: error == null ? this.error : error(),
    selection: selection ?? this.selection,
    disconnected: disconnected ?? this.disconnected,
    captureMode: captureMode ?? this.captureMode,
    scriptText: scriptText ?? this.scriptText,
  );

  /// What to record, or null while the setup is not complete.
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
}

class SetupNotifier extends Notifier<SetupState> {
  late RecorderHostApi _host;

  @override
  SetupState build() {
    _host = ref.read(platformBundleProvider).recorderApi;
    // Read, not watch: changing a preference must not reset this setup.
    final prefs = ref.read(workspaceProvider).prefs;
    // `state` cannot change before build() returns, so load right after it.
    // Busy is already true here: call _load, because refresh() would do nothing.
    Future.microtask(_load);
    return SetupState(
      busy: true,
      selection: {
        if ((prefs['camera'] ?? '') != '') 'Camera': prefs['camera'],
        if ((prefs['mic'] ?? '') != '') 'Microphone': prefs['mic'],
      },
    );
  }

  void setCaptureMode(CaptureMode mode) {
    if (state.captureMode == mode) return;
    state = state.copyWith(captureMode: mode);
  }

  void setScriptText(String text) {
    if (state.scriptText == text) return;
    state = state.copyWith(scriptText: text);
  }

  void select(String category, String id) {
    final selection = {...state.selection, category: id};
    if (category == 'Window') selection.remove('Display');
    if (category == 'Display') selection.remove('Window');
    state = state.copyWith(
      selection: selection,
      disconnected: state.disconnected.difference({category}),
    );
  }

  /// Reads the devices again, after asking for the permission in [request].
  Future<void> refresh([PermissionKind? request]) async {
    if (!ref.mounted || state.busy) return;
    state = state.copyWith(busy: true, error: () => null);
    await _load(request);
  }

  Future<void> _load([PermissionKind? request]) async {
    try {
      if (request != null) await _host.requestPermission(request);
      final devices = await _host.refreshDevices();
      final permissions = await _host.checkPermissions();
      // The screen can close while we wait. After that, `state` throws.
      if (!ref.mounted) return;
      final ids = {
        'Camera': devices.cameras.map((d) => d.id),
        'Microphone': devices.microphones.map((d) => d.id),
        'Display': devices.displays.map((d) => d.id),
        'Window': devices.windows.map((d) => d.id),
      };
      // Read `state` here, not before the awaits: the user may have chosen
      // another device in the meantime.
      final selection = {...state.selection};
      final disconnected = {...state.disconnected};
      selection.removeWhere((category, id) {
        if (ids[category]!.contains(id)) return false;
        disconnected.add(category);
        return true;
      });
      state = state.copyWith(
        permissions: () => permissions,
        inventory: () => devices,
        busy: false,
        selection: selection,
        disconnected: disconnected,
      );
    } catch (exception) {
      if (!ref.mounted) return;
      state = state.copyWith(
        inventory: () => null,
        busy: false,
        error: exception.toString,
      );
    }
  }
}
