import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/media_widgets.dart';
import '../../../../core/platform/platform_selection.dart';
import '../../../../core/platform/responsive.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/controls.dart';
import '../../../../core/widgets/dialogs.dart';
import '../../../../core/workspace/workspace.dart';
import '../../../../generated/recorder.g.dart';
import '../../../developer/presentation/widgets/developer_panel.dart';
import '../../../editor/domain/edit_model.dart';
import '../../../editor/presentation/controllers/editor_controller.dart';
import '../../../editor/presentation/widgets/layout_controls.dart';
import '../../../editor/presentation/widgets/panels.dart';
import '../../../mcp/application/integration.dart';
import '../../../phone_camera/presentation/widgets/pairing_dialog.dart'
    show PhoneDropPill, SwitchPhoneCameraButton;
import '../../../setup/presentation/controllers/setup_controller.dart';
import '../../../setup/presentation/screens/setup_screen.dart';
import '../controllers/recording_controller.dart';
import '../controllers/session_state.dart';

export '../controllers/recording_controller.dart' show StudioCaptureResult;

class StudioScreen extends ConsumerStatefulWidget {
  const StudioScreen({
    super.key,
    this.targetProjectId,
    this.targetProjectName,
    this.initialCaptureMode,
    this.returnAssetOnFinish = false,
  });

  final String? targetProjectId;
  final String? targetProjectName;
  final CaptureMode? initialCaptureMode;
  final bool returnAssetOnFinish;

  @override
  ConsumerState<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends ConsumerState<StudioScreen> {
  late final workspace = ref.read(workspaceProvider.notifier);

  /// A snapshot: read it again after every change or `await`.
  WorkspaceState get _workspaceState => ref.read(workspaceProvider);
  late Json layout = _initialLayoutForMode(widget.initialCaptureMode);
  late int height = _workspaceState.prefs['capture'] ?? 2160;
  String selected = 'layout';
  bool properties = false;
  bool leaving = false;
  String? attempted;
  bool usesPhone = false;
  String? backgroundId;
  Future<String>? background;
  final view = Workbench();
  bool full = false;
  bool _customCameraOnlyLayout = false;
  bool _customScreenOnlyLayout = false;
  bool _showScriptPanel = false;
  bool _showTeleprompter = false;
  bool _teleprompterAutoScroll = false;
  bool _teleprompterMirror = false;
  double _teleprompterFontSize = 24;
  double _teleprompterSpeed = 36;
  late final TextEditingController _scriptController;
  final ScrollController _teleprompterScroll = ScrollController();
  Timer? _teleprompterTimer;
  late final integration = ref.read(mcpProvider.notifier).service;

  /// `ref` stops working when this screen is gone, but a command may still be
  /// running then. The container lets its caller read the result.
  late final ProviderContainer _container;

  /// A snapshot: read it again after every command or `await`.
  RecordingState get _recording => _container.read(recordingProvider);

  RecorderHostApi get _host => ref.read(platformBundleProvider).recorderApi;

  /// The mode this screen opens with, until the provider has it too. Riverpod
  /// does not allow changing a provider while widgets build, so [initState]
  /// cannot set it there.
  late CaptureMode? _openingMode = widget.initialCaptureMode;

  /// The setup as this screen must show it, also in the first frame.
  SetupState _withOpeningMode(SetupState setup) =>
      setup.copyWith(captureMode: _openingMode);

  SetupState get _setup => _withOpeningMode(ref.read(setupProvider));

  bool get _isInProjectRecording =>
      widget.targetProjectId != null || widget.returnAssetOnFinish;

  Json _initialLayoutForMode(CaptureMode? mode) {
    final fallback =
        _workspaceState.presets[_workspaceState.defaultPreset] ??
        builtins()[tutorial]!;
    if (mode == CaptureMode.cameraOnly) {
      return presetLayout(_workspaceState.presets['Webcam Only'] ?? fallback);
    }
    if (mode == CaptureMode.screenOnly) {
      return presetLayout(_workspaceState.presets['Screen Only'] ?? fallback);
    }
    return presetLayout(fallback);
  }

  @override
  void initState() {
    super.initState();
    _container = ProviderScope.containerOf(context, listen: false);
    integration.recorder = remote;
    final initialMode = widget.initialCaptureMode;
    if (initialMode != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _openingMode = null;
        ref.read(setupProvider.notifier).setCaptureMode(initialMode);
      });
      if (initialMode == CaptureMode.cameraOnly) {
        selected = 'camera';
      } else if (initialMode == CaptureMode.screenOnly) {
        selected = 'screen';
      }
    }
    _scriptController = TextEditingController(text: _setup.scriptText);
  }

  @override
  void dispose() {
    _teleprompterTimer?.cancel();
    _scriptController.dispose();
    _teleprompterScroll.dispose();
    integration.recorder = null;
    super.dispose();
  }

  void _syncTeleprompterTimer() {
    _teleprompterTimer?.cancel();
    _teleprompterTimer = null;
    if (!_showTeleprompter || !_teleprompterAutoScroll) return;
    _teleprompterTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!mounted ||
          !_showTeleprompter ||
          !_teleprompterAutoScroll ||
          !_teleprompterScroll.hasClients) {
        return;
      }
      final maxOffset = _teleprompterScroll.position.maxScrollExtent;
      if (maxOffset <= 0) return;
      final next = (_teleprompterScroll.offset + _teleprompterSpeed * 0.05)
          .clamp(0.0, maxOffset);
      if (next >= maxOffset) {
        _teleprompterScroll.jumpTo(maxOffset);
        setState(() => _teleprompterAutoScroll = false);
        _syncTeleprompterTimer();
      } else {
        _teleprompterScroll.jumpTo(next);
      }
    });
  }

  Future<void> _setCaptureMode(CaptureMode mode) async {
    if (_setup.captureMode == mode) return;
    final session = ref.read(sessionStateProvider);
    if (_recording.changing ||
        updating ||
        session == SessionState.recording ||
        session == SessionState.preparing ||
        session == SessionState.finalizing) {
      return;
    }
    if (session == SessionState.previewing) {
      try {
        await ref.read(recordingProvider.notifier).stopPreview();
      } catch (error) {
        if (mounted) message(context, error);
        return;
      }
      if (!mounted) return;
      if (_recording.problem case final problem?) {
        message(context, problem);
        return;
      }
    }
    attempted = null;
    ref.read(setupProvider.notifier).setCaptureMode(mode);
    if (mode == CaptureMode.cameraOnly) {
      if (!_customCameraOnlyLayout) {
        final webcamPreset = _workspaceState.presets['Webcam Only'];
        if (webcamPreset != null) {
          layout = presetLayout(webcamPreset);
          selected = 'camera';
        }
      }
    } else if (mode == CaptureMode.screenOnly) {
      if (!_customScreenOnlyLayout) {
        final screenPreset = _workspaceState.presets['Screen Only'];
        if (screenPreset != null) {
          layout = presetLayout(screenPreset);
          selected = 'screen';
        }
      }
    } else {
      final defaultPreset =
          _workspaceState.presets[_workspaceState.defaultPreset] ??
          builtins()[tutorial]!;
      layout = presetLayout(defaultPreset);
      selected = 'layout';
      _customCameraOnlyLayout = false;
      _customScreenOnlyLayout = false;
    }
    if (mounted) setState(() {});
  }

  void _onScriptChanged(String text) {
    ref.read(setupProvider.notifier).setScriptText(text);
    if (_recording.state == RecorderState.previewing) {
      unawaited(
        _host
            .updatePreviewScript(text.trim().isEmpty ? null : text)
            .catchError((_) {}),
      );
    }
  }

  Future<void> _startRecording() async {
    final text = _setup.scriptText;
    try {
      await _host.updatePreviewScript(text.trim().isEmpty ? null : text);
    } catch (_) {
      // Proceed with recording even if script sync fails.
    }
    if (!mounted) return;
    await ref.read(recordingProvider.notifier).record();
  }

  Future<Json> remote(String name, Json args) async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) {
      throw const FormatException('Bring Studio to the front');
    }
    // A snapshot: read it again after every change or `await` below.
    var setup = _setup;
    final recorder = ref.read(recordingProvider.notifier);
    if (_recording.changing || updating) {
      throw const FormatException('Recording transition in progress');
    }
    if (name.startsWith('get_available_')) {
      await ref.read(setupProvider.notifier).refresh();
      if (mounted) setup = _setup;
      final inventory = setup.inventory;
      if (inventory == null) {
        throw const FormatException('Device permissions unavailable');
      }
      final List<dynamic> items = switch (name) {
        'get_available_cameras' => inventory.cameras,
        'get_available_microphones' => inventory.microphones,
        'get_available_displays' => inventory.displays,
        _ => inventory.windows,
      };
      return {
        'devices': [
          for (final item in items) {'id': item.id, 'name': item.name},
        ],
      };
    }
    if (name == 'set_recording_configuration') {
      if (_recording.state != RecorderState.idle ||
          args.containsKey('Window') && args.containsKey('Display')) {
        throw const FormatException('Choose one source while idle');
      }
      final inv = setup.inventory;
      if (inv == null) throw const FormatException('Refresh device list');
      for (final k in args.keys) {
        final List<dynamic> list = switch (k) {
          'Camera' => inv.cameras,
          'Microphone' => inv.microphones,
          'Display' => inv.displays,
          _ => inv.windows,
        };
        if (!list.any((d) => d.id == args[k])) {
          throw const FormatException('Unavailable device');
        }
      }
      for (final k in args.keys) {
        ref.read(setupProvider.notifier).select(k, args[k]);
      }
      setup = _setup;
      final c = setup.configuration;
      attempted = jsonEncode([
        c?.cameraId,
        c?.microphoneId,
        c?.kind.name,
        c?.sourceId,
        c?.captureMode?.name,
        height,
      ]);
    }
    if (name == 'start_preview') {
      final c = setup.configuration;
      if (c == null || _recording.state != RecorderState.idle) {
        throw const FormatException('Select available devices first');
      }
      c.layoutJson = jsonEncode(layout);
      c.captureHeight = height;
      if (widget.targetProjectId != null) {
        c.projectId = widget.targetProjectId;
      }
      await recorder.preview(c);
    }
    if (name == 'stop_preview' &&
        _recording.state == RecorderState.previewing) {
      await recorder.stopPreview();
    }
    if (name == 'start_recording') {
      if (_recording.state != RecorderState.previewing) {
        throw const FormatException('Start a visible preview first');
      }
      await _startRecording();
    }
    if (name == 'stop_recording' &&
        _recording.state == RecorderState.recording) {
      await recorder.finish();
    }
    if (_recording.problem != null) {
      throw const FormatException('Check recording setup');
    }
    if (mounted) setup = _setup;
    return {
      'devices': {...setup.selection},
      'captureMode': setup.captureMode.name,
      'status': _recording.state.name,
      'durationMs': _recording.durationMs,
      'captureHeight': height,
    };
  }

  Widget placeholders({bool cameraOnly = false, bool screenOnly = false}) {
    if (layout['imageID'] != backgroundId) {
      backgroundId = layout['imageID'];
      background = backgroundId == null
          ? null
          : workspace.api.backgroundPath(backgroundId!);
    }
    Color color(String hex) => Color(int.parse('ff$hex', radix: 16));
    return LayoutBuilder(
      builder: (_, box) {
        final double scale = box.maxWidth / layout['width'];
        Widget layerBox(String key, IconData icon, String label) {
          final f = layout[key];
          return Positioned(
            left: f['x'] * scale,
            top: f['y'] * scale,
            width: f['width'] * scale,
            height: f['height'] * scale,
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xff1e293b),
                borderRadius: BorderRadius.circular(
                  f['shape'] == 'circle'
                      ? 999.0
                      : f['shape'] == 'rectangle'
                      ? 0.0
                      : f['radius'] * scale,
                ),
                border: Border.all(
                  color: f['border'] > 0
                      ? color(f['borderColor'])
                      : Colors.white12,
                  width: f['border'] > 0 ? f['border'] * scale : 1.0,
                ),
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, color: Colors.white54, size: 28),
                    if (f['width'] * scale > 100) ...[
                      const SizedBox(height: 6),
                      Text(
                        label,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            if (layout['gradient'] != null)
              ColoredBox(color: color(layout['color'])),
            if (background != null)
              FutureBuilder<String>(
                key: ValueKey(backgroundId),
                future: background,
                builder: (_, snapshot) =>
                    snapshot.hasData && snapshot.data!.isNotEmpty
                    ? platformImage(
                        snapshot.data!,
                        fit: BoxFit.cover,
                        cacheWidth: 1440,
                        errorBuilder: (_, _, _) =>
                            const Center(child: Text('Background unavailable')),
                      )
                    : const SizedBox(),
              ),
            if (!cameraOnly && layout['screen']['visible'])
              layerBox('screen', Icons.desktop_windows_rounded, 'Screen'),
            if (!screenOnly && layout['camera']['visible'])
              layerBox('camera', Icons.videocam_rounded, 'Camera'),
          ],
        );
      },
    );
  }

  String? pendingLayout;
  bool updating = false;
  String? layoutError;

  Future<void> changeLayout(void Function(Json) update) async {
    setState(() {
      final currentMode = _setup.captureMode;
      if (currentMode == CaptureMode.cameraOnly) {
        _customCameraOnlyLayout = true;
      } else if (currentMode == CaptureMode.screenOnly) {
        _customScreenOnlyLayout = true;
      }
      update(layout);
    });
    if (ref.read(sessionStateProvider) != SessionState.previewing) return;
    pendingLayout = jsonEncode(layout);
    if (updating) return;
    final host = _host;
    setState(() {
      updating = true;
      layoutError = null;
    });
    try {
      while (mounted && pendingLayout != null) {
        final next = pendingLayout!;
        pendingLayout = null;
        await host.updatePreviewLayout(next);
      }
    } catch (error) {
      layoutError = error.toString();
    } finally {
      if (mounted) setState(() => updating = false);
    }
  }

  Widget _modeAndScriptBar(
    SetupState setup, {
    required bool canSwitchMode,
  }) {
    final isCameraOnly = setup.captureMode == CaptureMode.cameraOnly;
    final isScreenOnly = setup.captureMode == CaptureMode.screenOnly;
    final hasScript = setup.scriptText.trim().isNotEmpty;

    Widget modeButton(CaptureMode mode, IconData icon, String label) {
      final active = setup.captureMode == mode;
      return Material(
        color: active
            ? Theme.of(context).colorScheme.surfaceContainerHigh
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: canSwitchMode ? () => _setCaptureMode(mode) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 14,
                  color: active
                      ? Theme.of(context).colorScheme.onSurface
                      : (canSwitchMode
                            ? Theme.of(context).colorScheme.onSurfaceVariant
                            : Theme.of(context).colorScheme.onSurfaceVariant
                                  .withValues(alpha: 0.45)),
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: active
                          ? Theme.of(context).colorScheme.onSurface
                          : (canSwitchMode
                                ? Theme.of(context).colorScheme.onSurfaceVariant
                                : Theme.of(context).colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.45)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget toggleChip({
      required IconData icon,
      required String label,
      required bool active,
      required VoidCallback onTap,
      bool badge = false,
    }) {
      return Material(
        color: active
            ? Theme.of(context).colorScheme.secondaryContainer
            : Theme.of(context).colorScheme.surface,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                color: active
                    ? accent.withValues(alpha: 0.7)
                    : Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 15,
                  color: active
                      ? accent
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: active
                        ? Theme.of(context).colorScheme.onSurface
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                if (badge) ...[
                  const SizedBox(width: 5),
                  Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      children: [
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: radius,
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: modeButton(
                  CaptureMode.screenCamera,
                  Icons.screen_share_rounded,
                  'Screen + Cam',
                ),
              ),
              Flexible(
                child: modeButton(
                  CaptureMode.screenOnly,
                  Icons.desktop_windows_rounded,
                  'Screen Only',
                ),
              ),
              Flexible(
                child: modeButton(
                  CaptureMode.cameraOnly,
                  Icons.videocam_rounded,
                  'Camera Only',
                ),
              ),
            ],
          ),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            toggleChip(
              icon: Icons.description_outlined,
              label: 'Script',
              active: _showScriptPanel,
              badge: hasScript && !_showScriptPanel,
              onTap: () => setState(() => _showScriptPanel = !_showScriptPanel),
            ),
            toggleChip(
              icon: _showTeleprompter
                  ? Icons.subtitles_rounded
                  : Icons.subtitles_outlined,
              label: 'Teleprompter',
              active: _showTeleprompter,
              onTap: () {
                setState(() {
                  _showTeleprompter = !_showTeleprompter;
                  if (!_showTeleprompter) _teleprompterAutoScroll = false;
                });
                _syncTeleprompterTimer();
              },
            ),
            if (isCameraOnly)
              const StatusPill(
                label: 'No screen source needed',
                color: accent,
                icon: Icons.check_circle_outline_rounded,
              )
            else if (isScreenOnly)
              const StatusPill(
                label: 'No camera needed',
                color: accent,
                icon: Icons.check_circle_outline_rounded,
              ),
          ],
        ),
      ],
    );
  }

  Widget _scriptEditorPanel(SetupState setup, bool isCompact) {
    final trimmed = setup.scriptText.trim();
    final wordCount = trimmed.isEmpty
        ? 0
        : trimmed.split(RegExp(r'\s+')).length;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: radius,
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.description_outlined, size: 15, color: accent),
              const SizedBox(width: 6),
              const Text(
                'Script',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 8),
              Text(
                '$wordCount ${wordCount == 1 ? "word" : "words"}',
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: () {
                  setState(() {
                    _showTeleprompter = !_showTeleprompter;
                    if (!_showTeleprompter) _teleprompterAutoScroll = false;
                  });
                  _syncTeleprompterTimer();
                },
                icon: Icon(
                  _showTeleprompter
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 14,
                ),
                label: Text(
                  _showTeleprompter ? 'Hide prompter' : 'Show prompter',
                  style: const TextStyle(fontSize: 11),
                ),
              ),
              IconButton(
                tooltip: 'Collapse script',
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                onPressed: () => setState(() => _showScriptPanel = false),
                icon: const Icon(Icons.keyboard_arrow_up_rounded),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: isCompact ? 82 : 104,
            child: TextField(
              controller: _scriptController,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: const TextStyle(fontSize: 13, height: 1.4),
              decoration: InputDecoration(
                hintText: 'Write your talking points or script here. It stays out of the camera recording and feeds the teleprompter overlay.',
                hintStyle: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                filled: true,
                fillColor: Theme.of(context).colorScheme.surfaceContainerLowest,
                contentPadding: const EdgeInsets.all(10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ),
              onChanged: _onScriptChanged,
            ),
          ),
        ],
      ),
    );
  }

  Widget _teleprompterOverlay() {
    final text = _scriptController.text.trim().isEmpty
        ? 'Open Script above to add lines for the teleprompter.'
        : _scriptController.text;
    final hasScript = _scriptController.text.trim().isNotEmpty;
    return LayoutBuilder(
      builder: (_, box) {
        final maxH = (box.maxHeight * 0.46).clamp(130.0, 260.0);
        final maxW = (box.maxWidth - 28).clamp(220.0, 680.0);
        return Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: EdgeInsets.only(top: full ? 16 : 48, left: 12, right: 12),
            child: Container(
              width: maxW,
              constraints: BoxConstraints(maxHeight: maxH),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white24),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 4, 4, 2),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.subtitles_rounded,
                          size: 14,
                          color: Colors.white70,
                        ),
                        const SizedBox(width: 6),
                        const Text(
                          'Teleprompter',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.white70,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: _teleprompterAutoScroll
                              ? 'Pause auto-scroll'
                              : 'Auto-scroll',
                          visualDensity: VisualDensity.compact,
                          iconSize: 18,
                          color: _teleprompterAutoScroll
                              ? accent
                              : Colors.white70,
                          onPressed: hasScript
                              ? () {
                                  setState(
                                    () => _teleprompterAutoScroll =
                                        !_teleprompterAutoScroll,
                                  );
                                  _syncTeleprompterTimer();
                                }
                              : null,
                          icon: Icon(
                            _teleprompterAutoScroll
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Scroll to top',
                          visualDensity: VisualDensity.compact,
                          iconSize: 17,
                          color: Colors.white70,
                          onPressed: () {
                            if (_teleprompterScroll.hasClients) {
                              _teleprompterScroll.animateTo(
                                0,
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOut,
                              );
                            }
                          },
                          icon: const Icon(Icons.vertical_align_top_rounded),
                        ),
                        IconButton(
                          tooltip: 'Mirror horizontally',
                          visualDensity: VisualDensity.compact,
                          iconSize: 17,
                          color: _teleprompterMirror ? accent : Colors.white70,
                          onPressed: () => setState(
                            () => _teleprompterMirror = !_teleprompterMirror,
                          ),
                          icon: const Icon(Icons.flip_rounded),
                        ),
                        IconButton(
                          tooltip: 'Hide teleprompter',
                          visualDensity: VisualDensity.compact,
                          iconSize: 17,
                          color: Colors.white70,
                          onPressed: () {
                            setState(() {
                              _showTeleprompter = false;
                              _teleprompterAutoScroll = false;
                            });
                            _syncTeleprompterTimer();
                          },
                          icon: const Icon(Icons.visibility_off_rounded),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: Colors.white12),
                  Flexible(
                    child: Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.diagonal3Values(
                        _teleprompterMirror ? -1 : 1,
                        1,
                        1,
                      ),
                      child: SingleChildScrollView(
                        controller: _teleprompterScroll,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Text(
                          text,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: _teleprompterFontSize,
                            height: 1.45,
                            fontWeight: hasScript
                                ? FontWeight.w500
                                : FontWeight.w400,
                            color: hasScript ? Colors.white : Colors.white54,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const Divider(height: 1, color: Colors.white12),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 2,
                    ),
                    child: Row(
                      children: [
                        const Text(
                          'A',
                          style: TextStyle(fontSize: 11, color: Colors.white70),
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 2,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 6,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 12,
                              ),
                            ),
                            child: Slider(
                              min: 14,
                              max: 44,
                              value: _teleprompterFontSize,
                              onChanged: (v) =>
                                  setState(() => _teleprompterFontSize = v),
                            ),
                          ),
                        ),
                        const Text(
                          'A',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Colors.white70,
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Icon(
                          Icons.speed_rounded,
                          size: 14,
                          color: Colors.white70,
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 2,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 6,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 12,
                              ),
                            ),
                            child: Slider(
                              min: 10,
                              max: 120,
                              value: _teleprompterSpeed,
                              onChanged: (v) =>
                                  setState(() => _teleprompterSpeed = v),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionStateProvider);
    // Not the level and the duration: they change many times a second.
    final (:changing, :textureId, :movie, :problem) = ref.watch(
      recordingProvider.select(
        (r) => (
          changing: r.changing,
          textureId: r.textureId,
          movie: r.movie,
          problem: r.problem,
        ),
      ),
    );
    final recorder = ref.read(recordingProvider.notifier);
    final setup = _withOpeningMode(ref.watch(setupProvider));
    final isCameraOnly = setup.captureMode == CaptureMode.cameraOnly;
    final isScreenOnly = setup.captureMode == CaptureMode.screenOnly;
    final config = setup.configuration;
    final idle = session == SessionState.idle;
    final recording = session == SessionState.recording;
    final previewing = session == SessionState.previewing;
    final failed = session == SessionState.failed;
    final locked = changing;
    final canSwitchMode = (idle || previewing) && !locked && !updating;

    if (session == SessionState.playback &&
        movie != null &&
        !locked &&
        !leaving) {
      leaving = true;
      final segments =
          Uri.tryParse(movie.path)?.pathSegments ??
          Uri.file(movie.path).pathSegments;
      final parsedId = segments.length >= 3
          ? segments.reversed.elementAt(2)
          : (segments.isNotEmpty ? segments.last : '');
      final captureMode = setup.captureMode;
      final targetProjectId = widget.targetProjectId;
      final returnAsset = _isInProjectRecording;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final problem = _recording.problem;
        await recorder.reset();
        if (!context.mounted) return;
        if (problem != null) message(context, problem);
        if (returnAsset) {
          final fallbackAssetStem = segments.isNotEmpty
              ? segments.last.replaceFirst(RegExp(r'\.[^.]+$'), '')
              : '';
          final result = StudioCaptureResult(
            projectId: targetProjectId ?? movie.projectId ?? parsedId,
            assetId: (movie.assetId != null && movie.assetId!.isNotEmpty)
                ? movie.assetId!
                : fallbackAssetStem,
            captureMode: captureMode,
            durationMs: movie.durationMs,
            path: movie.path,
          );
          Navigator.pop(context, result);
        } else {
          Navigator.pop(context, parsedId);
        }
      });
    }

    void preview() {
      if (config == null) return;
      config.layoutJson = jsonEncode(layout);
      config.captureHeight = height;
      if (widget.targetProjectId != null) {
        config.projectId = widget.targetProjectId;
      }
      usesPhone =
          config.captureMode != CaptureMode.screenOnly &&
          config.cameraId.startsWith('phone:');
      recorder.preview(config);
    }

    final source = jsonEncode([
      config?.cameraId,
      config?.microphoneId,
      config?.kind.name,
      config?.sourceId,
      config?.captureMode?.name,
      height,
    ]);
    if (idle && config != null && !locked && !leaving && attempted != source) {
      attempted = source;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !leaving &&
            ref.read(sessionStateProvider) == SessionState.idle) {
          setState(() {
            properties = true;
            layoutError = null;
          });
          preview();
        }
      });
    }

    Future<void> setupMedia() async {
      if (previewing) await recorder.stopPreview();
      if (mounted) setState(() => properties = false);
    }

    final canLeave = !locked && (idle || failed || previewing);
    final caps =
        ref.watch(platformCapabilitiesProvider).asData?.value ??
        ref.read(platformBundleProvider).capabilities;
    final metrics = ResponsiveMetrics.of(context);
    final isCompact = metrics.size.width < 840;
    final wideDesktop = metrics.size.width > 1120;

    void openStudioSheet(
      String title,
      Widget Function(BuildContext ctx, StateSetter setSheetState) builder,
    ) {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: SizedBox(
            height: metrics.size.height * 0.78,
            child: StatefulBuilder(
              builder: (sheetCtx, setSheetState) => Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 8, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  const Divider(),
                  Expanded(child: builder(sheetCtx, setSheetState)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final previewStage = ClipRRect(
      borderRadius: BorderRadius.circular(full ? 0 : 18),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xff0d1721),
          borderRadius: BorderRadius.circular(full ? 0 : 18),
          border: full
              ? null
              : Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Monitor(
              view,
              LayerCanvas(
                snap: view.snap,
                safe: view.safe && !full,
                layout: layout,
                selected: previewing || idle ? selected : '',
                editable: (previewing || idle) && !locked,
                select: (key) => setState(() {
                  selected = key;
                  properties = true;
                }),
                change: changeLayout,
                begin: () {},
                end: () {},
                child: ColoredBox(
                  color: Color(int.parse('ff${layout['color']}', radix: 16)),
                  child: Center(
                    child: switch (session) {
                      SessionState.recording || SessionState.previewing
                          when textureId != null =>
                        SizedBox.expand(
                          child: platformPreviewSurface(
                            textureId: textureId,
                            surfaceKind: 'studio',
                            layout: layout,
                          ),
                        ),
                      SessionState.idle => placeholders(
                        cameraOnly: isCameraOnly,
                        screenOnly: isScreenOnly,
                      ),
                      SessionState.failed => const Text(
                        'Recording session ended',
                      ),
                      _ => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 12),
                          Text(
                            session == SessionState.preparing
                                ? 'Starting preview…'
                                : 'Saving project…',
                          ),
                        ],
                      ),
                    },
                  ),
                ),
              ),
              () => setState(() {}),
              full: full,
            ),
            if (recording)
              Positioned(
                top: full ? 12 : 52,
                left: 12,
                child: _RecordingTime(
                  (time) => StatusPill(
                    label: 'REC  $time',
                    color: recordRed,
                    icon: Icons.circle,
                  ),
                ),
              )
            else if (previewing)
              Positioned(
                top: full ? 12 : 52,
                left: 12,
                child: const StatusPill(
                  label: 'LIVE',
                  color: success,
                  icon: Icons.circle,
                ),
              ),
            if (usesPhone && (recording || previewing))
              Positioned(
                top: full ? 44 : 84,
                left: 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SwitchPhoneCameraButton(),
                    PhoneDropPill(recording: recording),
                  ],
                ),
              ),
            if (_showTeleprompter) _teleprompterOverlay(),
          ],
        ),
      ),
    );

    Widget mobileRecordButton() {
      final enabled =
          !locked && !updating && (!previewing || layoutError == null);
      return GestureDetector(
        onTap: enabled
            ? (recording
                  ? recorder.finish
                  : previewing
                  ? _startRecording
                  : () => openStudioSheet(
                      'Media setup',
                      (_, _) => const SetupScreen(),
                    ))
            : null,
        child: Container(
          width: 70,
          height: 70,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: recording ? recordRed : Colors.white70,
              width: 3,
            ),
          ),
          padding: const EdgeInsets.all(5),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            decoration: BoxDecoration(
              color: enabled
                  ? (recording || previewing ? recordRed : accent)
                  : Theme.of(context).colorScheme.onSurfaceVariant,
              borderRadius: BorderRadius.circular(recording ? 12 : 999),
            ),
            child: recording
                ? const Icon(Icons.stop_rounded, color: Colors.white, size: 28)
                : previewing
                ? const SizedBox.shrink()
                : const Icon(
                    Icons.videocam_rounded,
                    color: Colors.white,
                    size: 26,
                  ),
          ),
        ),
      );
    }

    Widget rightPanel() => SizedBox(
      width: wideDesktop ? 328 : 292,
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: wideDesktop
                    ? const Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 6,
                          ),
                          child: Text(
                            'Layout & presets',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      )
                    : Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerLowest,
                          borderRadius: radius,
                          border: Border.all(
                            color: Theme.of(context).colorScheme.outlineVariant,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Material(
                                color: !(properties || previewing)
                                    ? Theme.of(context)
                                          .colorScheme
                                          .surfaceBright
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(9),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(9),
                                  onTap: locked || updating ? null : setupMedia,
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 8),
                                    child: Center(
                                      child: Text(
                                        'Media setup',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: Material(
                                color: (properties || previewing)
                                    ? Theme.of(context)
                                          .colorScheme
                                          .surfaceBright
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(9),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(9),
                                  onTap: () =>
                                      setState(() => properties = true),
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 8),
                                    child: Center(
                                      child: Text(
                                        'Layout',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
              Expanded(
                child: properties || previewing || wideDesktop
                    ? SingleChildScrollView(
                        padding: const EdgeInsets.all(14),
                        child: LayoutControls(
                          layout: layout,
                          selected: selected,
                          select: (v) => setState(() => selected = v),
                          change: changeLayout,
                        ),
                      )
                    : const SetupScreen(),
              ),
            ],
          ),
        ),
      ),
    );

    return PopScope(
      canPop: idle || leaving,
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              // Clean modern header
              Container(
                height: isCompact ? 54 : 58,
                padding: EdgeInsets.symmetric(horizontal: isCompact ? 8 : 14),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  border: Border(
                    bottom: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back to library',
                      onPressed: canLeave
                          ? () async {
                              leaving = true;
                              if (!idle) await recorder.reset();
                              if (context.mounted) Navigator.pop(context);
                            }
                          : null,
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (recording)
                            _RecordingTime(
                              (time) => Text(
                                'Recording  ·  $time',
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            )
                          else
                            Text(
                              widget.targetProjectId != null
                                  ? 'Add recording to project'
                                  : 'New recording',
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          if (widget.targetProjectId != null)
                            Text(
                              'Recording into project: ${widget.targetProjectName ?? widget.targetProjectId}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: accent,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (idle && !isCompact)
                      IconButton(
                        tooltip: 'Developer tools',
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => const Dialog(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: SingleChildScrollView(
                                child: DeveloperPanel(),
                              ),
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.code_rounded),
                      ),
                    IconButton(
                      tooltip: 'Fullscreen monitor',
                      onPressed: () {
                        setState(() => full = !full);
                        workspace.api.editorCommand(EditorAction.fullscreen, 0);
                      },
                      icon: Icon(
                        full
                            ? Icons.fullscreen_exit_rounded
                            : Icons.fullscreen_rounded,
                      ),
                    ),
                    if (!isCompact && caps.isMacOS)
                      IconButton(
                        tooltip: 'Minimize',
                        onPressed: () async {
                          try {
                            await workspace.api.editorCommand(
                              EditorAction.minimize,
                              0,
                            );
                          } catch (error) {
                            if (context.mounted) {
                              message(context, error.toString());
                            }
                          }
                        },
                        icon: const Icon(Icons.minimize_rounded),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    if (idle && !full && wideDesktop)
                      SizedBox(
                        width: 300,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surface,
                            border: Border(
                              right: BorderSide(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant,
                              ),
                            ),
                          ),
                          child: SetupScreen(),
                        ),
                      ),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.all(
                          full ? 0 : (isCompact ? 10 : 16),
                        ),
                        child: Column(
                          children: [
                            if (!full) ...[
                              _modeAndScriptBar(
                                setup,
                                canSwitchMode: canSwitchMode,
                              ),
                              const SizedBox(height: 8),
                              if (_showScriptPanel) ...[
                                _scriptEditorPanel(setup, isCompact),
                                const SizedBox(height: 8),
                              ],
                            ],
                            Expanded(child: previewStage),
                            if (idle && config == null)
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: Text(
                                  isCameraOnly
                                      ? 'Choose Camera and Microphone in Media setup for live preview'
                                      : isScreenOnly
                                      ? 'Choose a Display or Window and Microphone in Media setup for live preview'
                                      : 'Choose sources in Media setup for live preview',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            if (layoutError != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  layoutError!,
                                  style: const TextStyle(
                                    color: recordRed,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            if (problem != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  problem,
                                  maxLines: 3,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme
                                        .legible(warn),
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            if (!full) ...[
                              const SizedBox(height: 12),
                              if (isCompact)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .surface,
                                    borderRadius: cardRadius,
                                    border: Border.all(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .outlineVariant,
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (previewing || recording) ...[
                                        Row(
                                          children: [
                                            const Icon(
                                              Icons.mic_rounded,
                                              size: 16,
                                              color: accent,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: ClipRRect(
                                                borderRadius: pillRadius,
                                                child: const _MicrophoneLevel(),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 12),
                                      ],
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceEvenly,
                                        children: [
                                          Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              IconButton.filledTonal(
                                                style: IconButton.styleFrom(
                                                  backgroundColor:
                                                      Theme.of(context)
                                                          .colorScheme
                                                          .surfaceContainerHigh,
                                                  minimumSize: const Size(
                                                    48,
                                                    48,
                                                  ),
                                                ),
                                                onPressed: locked || updating
                                                    ? null
                                                    : () => openStudioSheet(
                                                        'Media setup',
                                                        (_, _) =>
                                                            const SetupScreen(),
                                                      ),
                                                icon: const Icon(
                                                  Icons.tune_rounded,
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                'Sources',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                              ),
                                            ],
                                          ),
                                          mobileRecordButton(),
                                          Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              IconButton.filledTonal(
                                                style: IconButton.styleFrom(
                                                  backgroundColor:
                                                      Theme.of(context)
                                                          .colorScheme
                                                          .surfaceContainerHigh,
                                                  minimumSize: const Size(
                                                    48,
                                                    48,
                                                  ),
                                                ),
                                                onPressed: () => openStudioSheet(
                                                  'Layout & presets',
                                                  (
                                                    _,
                                                    setSheetState,
                                                  ) => SingleChildScrollView(
                                                    padding:
                                                        const EdgeInsets.all(
                                                          16,
                                                        ),
                                                    child: LayoutControls(
                                                      layout: layout,
                                                      selected: selected,
                                                      select: (v) {
                                                        setState(
                                                          () => selected = v,
                                                        );
                                                        setSheetState(() {});
                                                      },
                                                      change: (mutate) {
                                                        changeLayout(mutate);
                                                        setSheetState(() {});
                                                      },
                                                    ),
                                                  ),
                                                ),
                                                icon: const Icon(
                                                  Icons.dashboard_rounded,
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                'Layout',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                )
                              else
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .surface,
                                    borderRadius: cardRadius,
                                    border: Border.all(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .outlineVariant,
                                    ),
                                  ),
                                  child: Wrap(
                                    spacing: 12,
                                    runSpacing: 8,
                                    alignment: WrapAlignment.center,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (idle) ...[
                                        if (config != null)
                                          FilledButton.icon(
                                            icon: const Icon(
                                              Icons.play_arrow_rounded,
                                              size: 18,
                                            ),
                                            onPressed: locked
                                                ? null
                                                : () {
                                                    setState(() {
                                                      properties = true;
                                                      layoutError = null;
                                                    });
                                                    preview();
                                                  },
                                            label: const Text(
                                              'Resume live view',
                                            ),
                                          ),
                                        Container(
                                          width: 100,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .surfaceContainer,
                                            borderRadius: radius,
                                            border: Border.all(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .outline,
                                            ),
                                          ),
                                          child: choices(
                                            height,
                                            resolutions,
                                            (v) => setState(() => height = v),
                                          ),
                                        ),
                                      ],
                                      if (previewing || recording) ...[
                                        const Icon(
                                          Icons.mic_rounded,
                                          size: 18,
                                          color: accent,
                                        ),
                                        SizedBox(
                                          width: 110,
                                          child: ClipRRect(
                                            borderRadius: pillRadius,
                                            child: const _MicrophoneLevel(),
                                          ),
                                        ),
                                        if (previewing)
                                          OutlinedButton(
                                            onPressed: locked || updating
                                                ? null
                                                : setupMedia,
                                            child: const Text('Change setup'),
                                          ),
                                        FilledButton.icon(
                                          style: FilledButton.styleFrom(
                                            backgroundColor: recordRed,
                                            foregroundColor: Colors.white,
                                            minimumSize: const Size(140, 42),
                                          ),
                                          onPressed:
                                              locked ||
                                                  updating ||
                                                  (previewing &&
                                                      layoutError != null)
                                              ? null
                                              : recording
                                              ? recorder.finish
                                              : _startRecording,
                                          icon: Icon(
                                            recording
                                                ? Icons.stop_rounded
                                                : Icons.fiber_manual_record,
                                            size: 16,
                                          ),
                                          label: Text(
                                            recording
                                                ? 'Stop recording'
                                                : 'Record',
                                          ),
                                        ),
                                      ],
                                      if (failed)
                                        FilledButton(
                                          onPressed: locked
                                              ? null
                                              : recorder.reset,
                                          child: const Text('Return to setup'),
                                        ),
                                      if (session == SessionState.preparing &&
                                          !locked)
                                        TextButton(
                                          onPressed: recorder.stopPreview,
                                          child: const Text('Cancel'),
                                        ),
                                    ],
                                  ),
                                ),
                              const SizedBox(height: 6),
                              Text(
                                '30 fps  ·  AAC 48 kHz  ·  ${caps.storageLabel}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if ((idle || previewing) && !full && !isCompact)
                      rightPanel(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shows the recorded time. It rebuilds alone, not with the whole studio.
class _RecordingTime extends ConsumerWidget {
  const _RecordingTime(this.builder);

  final Widget Function(String time) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) => builder(
    timestamp(ref.watch(recordingProvider.select((r) => r.durationMs))),
  );
}

/// The microphone meter. It rebuilds alone, not with the whole studio.
class _MicrophoneLevel extends ConsumerWidget {
  const _MicrophoneLevel();

  @override
  Widget build(BuildContext context, WidgetRef ref) => LinearProgressIndicator(
    value: ref.watch(recordingProvider.select((r) => r.level)),
    minHeight: 6,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
  );
}
