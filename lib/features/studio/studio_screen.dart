import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/media_widgets.dart';
import '../../core/platform/platform_selection.dart';
import '../../core/platform/responsive.dart';
import '../../generated/recorder.g.dart';
import '../developer/developer_controller.dart';
import '../developer/developer_panel.dart';
import '../editor/edit_model.dart';
import '../editor/editor_controller.dart';
import '../editor/layout_controls.dart';
import '../editor/panels.dart';
import '../library/workspace.dart';
import '../mcp/integration.dart';
import '../setup/setup_controller.dart';
import '../setup/setup_screen.dart';
import 'session_state.dart';

class StudioScreen extends ConsumerStatefulWidget {
  const StudioScreen({super.key});
  @override
  ConsumerState<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends ConsumerState<StudioScreen> {
  late final workspace = ref.read(workspaceProvider);
  late Json layout = clone(workspace.presets[workspace.defaultPreset]!);
  late int height = workspace.prefs['capture'] ?? 2160;
  String selected = 'layout';
  bool properties = false;
  bool leaving = false;
  String? attempted;
  String? backgroundId;
  Future<String>? background;
  final view = Workbench();
  bool full = false;
  late final integration = ref.read(integrationProvider);
  @override
  void initState() {
    super.initState();
    integration.recorder = remote;
  }

  @override
  void dispose() {
    integration.recorder = null;
    super.dispose();
  }

  Future<Json> remote(String name, Json args) async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) {
      throw const FormatException('Bring Studio to the front');
    }
    final setup = ref.read(setupProvider),
        ctrl = ref.read(developerControllerProvider);
    if (ctrl.changing || updating) {
      throw const FormatException('Recording transition in progress');
    }
    if (name.startsWith('get_available_')) {
      await setup.refresh();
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
      if (ctrl.state != RecorderState.idle ||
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
        setup.select(k, args[k]);
      }
      final c = setup.configuration;
      attempted = jsonEncode([
        c?.cameraId,
        c?.microphoneId,
        c?.kind.name,
        c?.sourceId,
        height,
      ]);
    }
    if (name == 'start_preview') {
      final c = setup.configuration;
      if (c == null || ctrl.state != RecorderState.idle) {
        throw const FormatException('Select available devices first');
      }
      c.layoutJson = jsonEncode(layout);
      c.captureHeight = height;
      await ctrl.preview(c);
    }
    if (name == 'stop_preview' && ctrl.state == RecorderState.previewing) {
      await ctrl.stopPreview();
    }
    if (name == 'start_recording') {
      if (ctrl.state != RecorderState.previewing) {
        throw const FormatException('Start a visible preview first');
      }
      await ctrl.record();
    }
    if (name == 'stop_recording' && ctrl.state == RecorderState.recording) {
      await ctrl.finish();
    }
    if (ctrl.problem != null) {
      throw const FormatException('Check recording setup');
    }
    return {
      'devices': setup.selection,
      'status': ctrl.state.name,
      'durationMs': ctrl.durationMs,
      'captureHeight': height,
    };
  }

  Widget placeholders() {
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
            if (layout['screen']['visible'])
              layerBox('screen', Icons.desktop_windows_rounded, 'Screen'),
            if (layout['camera']['visible'])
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
    setState(() => update(layout));
    if (ref.read(sessionStateProvider) != SessionState.previewing) return;
    pendingLayout = jsonEncode(layout);
    if (updating) return;
    final host = ref.read(developerControllerProvider).host;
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

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionStateProvider);
    final ctrl = ref.watch(developerControllerProvider);
    final setup = ref.watch(setupProvider);
    final config = setup.configuration;
    final idle = session == SessionState.idle;
    final recording = session == SessionState.recording;
    final previewing = session == SessionState.previewing;
    final failed = session == SessionState.failed;
    final locked = ctrl.changing;

    if (session == SessionState.playback &&
        ctrl.movie != null &&
        !locked &&
        !leaving) {
      leaving = true;
      final segments = Uri.tryParse(ctrl.movie!.path)?.pathSegments ??
          Uri.file(ctrl.movie!.path).pathSegments;
      final id = segments.length >= 3
          ? segments.reversed.elementAt(2)
          : (segments.isNotEmpty ? segments.last : '');
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final problem = ctrl.problem;
        await ctrl.reset();
        if (context.mounted) {
          if (problem != null) message(context, problem);
          Navigator.pop(context, id);
        }
      });
    }

    void preview() {
      if (config == null) return;
      config.layoutJson = jsonEncode(layout);
      config.captureHeight = height;
      ctrl.preview(config);
    }

    final source = jsonEncode([
      config?.cameraId,
      config?.microphoneId,
      config?.kind.name,
      config?.sourceId,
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
      if (previewing) await ctrl.stopPreview();
      if (mounted) setState(() => properties = false);
    }

    final canLeave = !locked && (idle || failed || previewing);
    final caps = ref.watch(platformCapabilitiesProvider).asData?.value ??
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
          border: full ? null : Border.all(color: line),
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
                      SessionState.recording ||
                      SessionState.previewing
                          when ctrl.textureId != null =>
                        SizedBox.expand(
                          child: platformPreviewSurface(
                            textureId: ctrl.textureId,
                            surfaceKind: 'studio',
                            layout: layout,
                          ),
                        ),
                      SessionState.idle => placeholders(),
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
                child: StatusPill(
                  label: 'REC  ${timestamp(ctrl.durationMs)}',
                  color: recordRed,
                  icon: Icons.circle,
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
                  ? ctrl.finish
                  : previewing
                  ? ctrl.record
                  : () => openStudioSheet('Media setup', (_, _) => const SetupScreen()))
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
                  : muted,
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
        color: panel,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(left: BorderSide(color: line)),
          ),
          child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: wideDesktop
                ? const Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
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
                      color: appBackground,
                      borderRadius: radius,
                      border: Border.all(color: line),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Material(
                            color: !(properties || previewing)
                                ? elevated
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
                                ? elevated
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(9),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(9),
                              onTap: () => setState(() => properties = true),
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
                decoration: const BoxDecoration(
                  color: panel,
                  border: Border(bottom: BorderSide(color: line)),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back to library',
                      onPressed: canLeave
                          ? () async {
                              leaving = true;
                              if (!idle) await ctrl.reset();
                              if (context.mounted) Navigator.pop(context);
                            }
                          : null,
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        recording
                            ? 'Recording  ·  ${timestamp(ctrl.durationMs)}'
                            : 'New recording',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge,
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
                      const SizedBox(
                        width: 300,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: panel,
                            border: Border(right: BorderSide(color: line)),
                          ),
                          child: SetupScreen(),
                        ),
                      ),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.all(full ? 0 : (isCompact ? 10 : 16)),
                        child: Column(
                          children: [
                            Expanded(child: previewStage),
                            if (idle && config == null)
                              const Padding(
                                padding: EdgeInsets.only(top: 10),
                                child: Text(
                                  'Choose sources in Media setup for live preview',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: muted, fontSize: 12),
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
                            if (ctrl.problem != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  ctrl.problem!,
                                  maxLines: 3,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: warn,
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
                                    color: panel,
                                    borderRadius: cardRadius,
                                    border: Border.all(color: line),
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
                                                child: LinearProgressIndicator(
                                                  value: ctrl.level,
                                                  minHeight: 6,
                                                  backgroundColor: elevated,
                                                ),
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
                                                  backgroundColor: elevated,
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
                                              const Text(
                                                'Sources',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: muted,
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
                                                  backgroundColor: elevated,
                                                  minimumSize: const Size(
                                                    48,
                                                    48,
                                                  ),
                                                ),
                                                onPressed: () => openStudioSheet(
                                                  'Layout & presets',
                                                  (_, setSheetState) =>
                                                      SingleChildScrollView(
                                                        padding:
                                                            const EdgeInsets.all(
                                                              16,
                                                            ),
                                                        child: LayoutControls(
                                                          layout: layout,
                                                          selected: selected,
                                                          select: (v) {
                                                            setState(
                                                              () =>
                                                                  selected = v,
                                                            );
                                                            setSheetState(
                                                              () {},
                                                            );
                                                          },
                                                          change: (mutate) {
                                                            changeLayout(
                                                              mutate,
                                                            );
                                                            setSheetState(
                                                              () {},
                                                            );
                                                          },
                                                        ),
                                                      ),
                                                ),
                                                icon: const Icon(
                                                  Icons.dashboard_rounded,
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              const Text(
                                                'Layout',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: muted,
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
                                    color: panel,
                                    borderRadius: cardRadius,
                                    border: Border.all(color: line),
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
                                            color: secondary,
                                            borderRadius: radius,
                                            border: Border.all(color: line),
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
                                            child: LinearProgressIndicator(
                                              value: ctrl.level,
                                              minHeight: 6,
                                              backgroundColor: elevated,
                                            ),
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
                                              ? ctrl.finish
                                              : ctrl.record,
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
                                          onPressed: locked ? null : ctrl.reset,
                                          child: const Text('Return to setup'),
                                        ),
                                      if (session == SessionState.preparing &&
                                          !locked)
                                        TextButton(
                                          onPressed: ctrl.stopPreview,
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
                                style: const TextStyle(
                                  color: muted,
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
