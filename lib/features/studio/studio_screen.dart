import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../generated/recorder.g.dart';
import '../developer/developer_controller.dart';
import '../developer/developer_panel.dart';
import '../editor/edit_model.dart';
import '../editor/layout_controls.dart';
import '../library/workspace.dart';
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
        Widget layer(String key, IconData icon) {
          final f = layout[key];
          return Positioned(
            left: f['x'] * scale,
            top: f['y'] * scale,
            width: f['width'] * scale,
            height: f['height'] * scale,
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xff283344),
                borderRadius: BorderRadius.circular(
                  f['shape'] == 'circle'
                      ? 999.0
                      : f['shape'] == 'rectangle'
                      ? 0.0
                      : f['radius'] * scale,
                ),
                border: Border.all(
                  color: color(f['borderColor']),
                  width: f['border'] * scale,
                ),
              ),
              child: Center(child: Icon(icon, color: Colors.white54, size: 32)),
            ),
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            if (layout['gradient'] != null)
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [color(layout['color']), color(layout['gradient'])],
                  ),
                ),
              ),
            if (background != null)
              FutureBuilder<String>(
                key: ValueKey(backgroundId),
                future: background,
                builder: (_, snapshot) => snapshot.hasData
                    ? Image.file(
                        File(snapshot.data!),
                        fit: BoxFit.cover,
                        cacheWidth: 1440,
                        errorBuilder: (_, _, _) =>
                            const Center(child: Text('Background unavailable')),
                      )
                    : const SizedBox(),
              ),
            if (layout['screen']['visible']) layer('screen', Icons.desktop_mac),
            if (layout['camera']['visible'])
              layer('camera', Icons.videocam_outlined),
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
      final id = Uri.file(ctrl.movie!.path).pathSegments.reversed.elementAt(2);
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
    return PopScope(
      canPop: idle || leaving,
      child: Scaffold(
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  tool(
                    'Back to library',
                    Icons.arrow_back,
                    canLeave
                        ? () async {
                            leaving = true;
                            if (!idle) await ctrl.reset();
                            if (context.mounted) Navigator.pop(context);
                          }
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    recording
                        ? 'Recording   ${timestamp(ctrl.durationMs)}'
                        : 'New recording',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const Spacer(),
                  if (recording)
                    const Icon(Icons.circle, color: Colors.redAccent, size: 14),
                  if (idle)
                    tool(
                      'Developer tools',
                      Icons.code,
                      () => showDialog<void>(
                        context: context,
                        builder: (_) => const Dialog(
                          child: Padding(
                            padding: EdgeInsets.all(28),
                            child: SingleChildScrollView(
                              child: DeveloperPanel(),
                            ),
                          ),
                        ),
                      ),
                    ),
                  tool('Minimize', Icons.minimize, () async {
                    try {
                      await workspace.api.editorCommand(
                        EditorAction.minimize,
                        0,
                      );
                    } catch (error) {
                      if (context.mounted) message(context, error.toString());
                    }
                  }),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          Expanded(
                            child: Center(
                              child: LayerCanvas(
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
                                  color: Color(
                                    int.parse(
                                      'ff${layout['color']}',
                                      radix: 16,
                                    ),
                                  ),
                                  child: Center(
                                    child: switch (session) {
                                      SessionState.recording ||
                                      SessionState.previewing
                                          when ctrl.textureId != null =>
                                        SizedBox.expand(
                                          child: Texture(
                                            textureId: ctrl.textureId!,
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
                            ),
                          ),
                          if (idle && config == null)
                            const Text(
                              'Choose sources in Media setup for live preview',
                            ),
                          if (layoutError != null) Text(layoutError!),
                          if (ctrl.problem != null)
                            Text(
                              ctrl.problem!,
                              maxLines: 3,
                              style: const TextStyle(
                                color: Colors.orangeAccent,
                              ),
                            ),
                          const SizedBox(height: 18),
                          Wrap(
                            spacing: 14,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (idle) ...[
                                if (config != null)
                                  FilledButton(
                                    onPressed: locked
                                        ? null
                                        : () {
                                            setState(() {
                                              properties = true;
                                              layoutError = null;
                                            });
                                            preview();
                                          },
                                    child: const Text('Resume live view'),
                                  ),
                                const Text('Screen limit'),
                                SizedBox(
                                  width: 95,
                                  child: choices(
                                    height,
                                    resolutions,
                                    (v) => setState(() => height = v),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      setState(() => properties = true),
                                  child: const Text('Layout & presets'),
                                ),
                              ],
                              if (previewing || recording) ...[
                                const Icon(Icons.mic_none, size: 18),
                                SizedBox(
                                  width: 110,
                                  child: LinearProgressIndicator(
                                    value: ctrl.level,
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
                                    backgroundColor: const Color(0xffca3548),
                                    foregroundColor: Colors.white,
                                  ),
                                  onPressed:
                                      locked ||
                                          updating ||
                                          (previewing && layoutError != null)
                                      ? null
                                      : recording
                                      ? ctrl.finish
                                      : ctrl.record,
                                  icon: Icon(
                                    recording ? Icons.stop : Icons.circle,
                                    size: 16,
                                  ),
                                  label: Text(
                                    recording ? 'Stop recording' : 'Record',
                                  ),
                                ),
                              ],
                              if (failed)
                                FilledButton(
                                  onPressed: locked ? null : ctrl.reset,
                                  child: const Text('Return to setup'),
                                ),
                              if (session == SessionState.preparing && !locked)
                                TextButton(
                                  onPressed: ctrl.stopPreview,
                                  child: const Text('Cancel'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (idle || previewing)
                    SizedBox(
                      width: 332,
                      child: Material(
                        color: panel,
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                TextButton(
                                  onPressed: locked || updating
                                      ? null
                                      : setupMedia,
                                  child: const Text('Media setup'),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      setState(() => properties = true),
                                  child: const Text('Layout'),
                                ),
                              ],
                            ),
                            Expanded(
                              child: properties || previewing
                                  ? SingleChildScrollView(
                                      padding: const EdgeInsets.all(14),
                                      child: LayoutControls(
                                        layout: layout,
                                        selected: selected,
                                        select: (v) =>
                                            setState(() => selected = v),
                                        change: changeLayout,
                                      ),
                                    )
                                  : const SetupScreen(),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
