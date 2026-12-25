import 'panels.dart';
import '../library/settings.dart';
import '../mcp/integration.dart';
import '../mcp/settings.dart';
import '../silence/panel.dart';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/media_widgets.dart';
import '../../core/platform/platform_selection.dart';
import '../../core/platform/responsive.dart';
import '../../generated/recorder.g.dart';
import '../library/workspace.dart';
import 'edit_model.dart';
import 'editor_controller.dart';
import 'export_dialog.dart';
import 'layout_controls.dart';
import 'timeline_view.dart';

class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen(this.data, {super.key});
  final Json data;
  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen> {
  late final workspace = ref.read(workspaceProvider);
  late final e = EditorController(workspace.api, widget.data['project']);
  int get texture => widget.data['texture'];
  bool full = false, leaving = false;
  late final integration = ref.read(integrationProvider);
  @override
  void initState() {
    super.initState();
    e.view.restore(workspace.prefs['desktop']);
    e.showSilence = e.view.workspace == 'Audio';
    e.exportConfig.addAll({
      for (final k in ['height', 'codec'])
        if (workspace.prefs.containsKey(k)) k: workspace.prefs[k],
    });
    if (widget.data['export'] == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) export();
      });
    }
    integration.close = close;
    integration.editor = e;
    integration.screen = context;
  }

  Workbench get v => e.view;
  void persist() {
    workspace.setting('desktop', v.json);
  }

  void toggle(String key) {
    v.maximized = v.maximized == key ? '' : key;
    e.refresh();
  }

  Future<void> leaveFor(String destination) async {
    if (e.blocked || leaving) return;
    leaving = true;
    e.externalBusy = true;
    try {
      await e.flush();
      await e.api.closeProject();
      if (mounted) {
        setState(() {});
        Navigator.pop(context, destination);
      }
    } catch (error) {
      leaving = false;
      e.externalBusy = false;
      if (mounted) message(context, error);
    }
  }

  @override
  void dispose() {
    integration.close = null;
    integration.editor = null;
    integration.screen = null;
    e.dispose();
    super.dispose();
  }

  Future<void> save() async {
    try {
      await e.flush();
    } catch (error) {
      if (mounted) message(context, error);
    }
  }

  Future<void> close() async {
    if (leaving || e.transition) return;
    e.externalBusy = true;
    setState(() => leaving = true);
    try {
      await e.flush();
      await e.api.closeProject();
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        e.externalBusy = false;
        setState(() => leaving = false);
        message(context, error);
      }
    }
  }

  Future<void> rename() async {
    final next = await askName(context, 'Rename recording', e.project['name']);
    if (next == null) return;
    try {
      await e.api.manage(e.id, LibraryAction.rename, next);
      if (mounted) setState(() => e.project['name'] = next);
    } catch (error) {
      if (mounted) message(context, error);
    }
  }

  Future<void> export() async {
    if (e.blocked) return;
    e.externalBusy = true;
    try {
      if (e.playing) await e.command(EditorAction.playPause);
      if (mounted) {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => ExportDialog(e, workspace, texture),
        );
      }
    } finally {
      e.externalBusy = false;
    }
  }

  void fullscreen() {
    setState(() => full = !full);
    e.command(EditorAction.fullscreen);
  }

  void arrow(int dx, int dy) {
    if (!e.layerSelected) {
      if (dx != 0) e.step(dx);
      return;
    }
    if (HardwareKeyboard.instance.isShiftPressed) {
      dx *= 10;
      dy *= 10;
    }
    e.changeLayout(
      (layout) =>
          moveLayer(layout[e.selected], layout, dx.toDouble(), dy.toDouble()),
    );
  }

  KeyEventResult keyboard(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent ||
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>() !=
            null) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isMetaPressed) {
      if (key == LogicalKeyboardKey.keyS) {
        save();
      } else if (key == LogicalKeyboardKey.keyE) {
        export();
      } else if (key == LogicalKeyboardKey.keyZ) {
        e.undo(keyboard.isShiftPressed);
      } else if (key == LogicalKeyboardKey.keyB) {
        e.cut('split');
      } else {
        return KeyEventResult.ignored;
      }
    } else if (key == LogicalKeyboardKey.keyM) {
      e.markAt(e.position);
    } else if (key == LogicalKeyboardKey.keyV ||
        key == LogicalKeyboardKey.keyC ||
        key == LogicalKeyboardKey.keyH) {
      v.tool = key == LogicalKeyboardKey.keyV
          ? 'Select'
          : key == LogicalKeyboardKey.keyC
          ? 'Razor'
          : 'Pan';
      e.refresh();
    } else if (key == LogicalKeyboardKey.space) {
      e.command(EditorAction.playPause);
    } else if (key == LogicalKeyboardKey.keyI) {
      e.mark(true);
    } else if (key == LogicalKeyboardKey.keyO) {
      e.mark(false);
    } else if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      e.cut('delete');
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      arrow(-1, 0);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      arrow(1, 0);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      arrow(0, -1);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      arrow(0, 1);
    } else if (key == LogicalKeyboardKey.escape) {
      if (full) {
        fullscreen();
      } else {
        e.clear();
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget properties() {
    final gain = (e.edit['volume'] as num).toDouble();
    return SizedBox(
      width: v.right,
      child: Material(
        color: panel,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          children: [
            PanelBar('Properties', maximize: () => toggle('right')),
            if (e.project['flattened'])
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'Flattened video · Screen and camera are combined. You can cut, adjust audio and export.',
                ),
              )
            else
              LayoutControls(
                layout: e.layout,
                change: e.changeLayout,
                history: e.history,
                selected: e.selected,
                select: e.select,
              ),
            const Divider(height: 24),
            if (e.project['channels'] > 0) ...[
              Row(
                children: [
                  const Text('Audio'),
                  const Spacer(),
                  Text('${(gain * 100).round()}%'),
                  tool(
                    'Reset audio',
                    Icons.restore,
                    () => e.change((v) {
                      v['volume'] = 1.0;
                      v['muted'] = false;
                    }),
                  ),
                ],
              ),
              Row(
                children: [
                  tool(
                    'Mute audio in project',
                    e.edit['muted'] ? Icons.volume_off : Icons.volume_up,
                    () => e.change((v) => v['muted'] = !v['muted']),
                  ),
                  Expanded(
                    child: Slider(
                      value: gain,
                      onChangeStart: (_) => e.history.begin(),
                      onChangeEnd: (_) => e.history.end(),
                      onChanged: (value) =>
                          e.change((v) => v['volume'] = value),
                    ),
                  ),
                ],
              ),
            ] else
              const Text('Source has no audio'),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: leaving,
    child: Focus(
      autofocus: true,
      onKeyEvent: keyboard,
      child: ListenableBuilder(
        listenable: e,
        builder: (context, _) {
          final flat = e.project['flattened'] as bool;
          final size = MediaQuery.sizeOf(context);
          final metrics = ResponsiveMetrics.of(context);
          final isCompact = metrics.size.width < 820;
          final failure = e.saveError ?? e.error;

          void showMobileSheet(
            String title,
            WidgetBuilder builder,
          ) {
            showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              backgroundColor: panel,
              builder: (ctx) => SafeArea(
                child: SizedBox(
                  height: size.height * 0.65,
                  child: Column(
                    children: [
                      PanelBar(
                        title,
                        actions: [
                          tool('Close', Icons.close, () => Navigator.pop(ctx)),
                        ],
                      ),
                      Expanded(
                        child: ListenableBuilder(
                          listenable: e,
                          builder: (sheetCtx, _) => builder(sheetCtx),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          if (isCompact) {
            return Scaffold(
              body: SafeArea(
                child: Column(
                  children: [
                    // Modern mobile top bar
                    Container(
                      color: panel,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Back',
                            onPressed: leaving ? null : close,
                            icon: const Icon(Icons.arrow_back_rounded),
                          ),
                          Expanded(
                            child: TextButton(
                              onPressed: rename,
                              child: Text(
                                e.project['name'],
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Undo',
                            onPressed: e.history.undoStack.isEmpty
                                ? null
                                : () => e.undo(false),
                            icon: const Icon(Icons.undo_rounded, size: 20),
                          ),
                          IconButton(
                            tooltip: 'Redo',
                            onPressed: e.history.redoStack.isEmpty
                                ? null
                                : () => e.undo(true),
                            icon: const Icon(Icons.redo_rounded, size: 20),
                          ),
                          const SizedBox(width: 4),
                          Container(
                            decoration: const BoxDecoration(
                              color: accent,
                              borderRadius: pillRadius,
                            ),
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: pillRadius,
                                onTap: e.blocked ? null : export,
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  child: Text(
                                    'Export',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (failure != null)
                      Container(
                        color: secondary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                failure,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: warn,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                            tool(
                              'Dismiss',
                              Icons.close_rounded,
                              () => setState(() => e.error = null),
                            ),
                          ],
                        ),
                      ),
                    // Rounded upper preview stage
                    Expanded(
                      flex: 5,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          full ? 0 : 10,
                          full ? 0 : 10,
                          full ? 0 : 10,
                          full ? 0 : 6,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(full ? 0 : 16),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(
                                full ? 0 : 16,
                              ),
                              border: full ? null : Border.all(color: line),
                            ),
                            child: Monitor(
                              v,
                              LayerCanvas(
                                layout: e.layout,
                                selected: full ? 'layout' : e.selected,
                                editable: !flat && !full && !e.blocked,
                                snap: v.snap,
                                safe: v.safe && !full,
                                select: (k) {
                                  v.track = k;
                                  e.select(k);
                                },
                                begin: e.history.begin,
                                end: () {
                                  e.history.end();
                                  e.refresh();
                                },
                                change: e.changeLayout,
                                child: platformPreviewSurface(
                                  textureId: texture,
                                  surfaceKind: 'editor',
                                  layout: e.layout,
                                ),
                              ),
                              e.refresh,
                              full: full,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Modern transport capsule
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: panel,
                          borderRadius: pillRadius,
                          border: Border.all(color: line),
                        ),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'Back 5s',
                              onPressed: () => e.seek(e.position - 5000),
                              icon: const Icon(Icons.replay_5_rounded, size: 20),
                            ),
                            Container(
                              width: 38,
                              height: 38,
                              decoration: const BoxDecoration(
                                color: accent,
                                shape: BoxShape.circle,
                              ),
                              child: IconButton(
                                tooltip: 'Play/Pause',
                                padding: EdgeInsets.zero,
                                onPressed: () =>
                                    e.command(EditorAction.playPause),
                                icon: Icon(
                                  e.playing
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Forward 5s',
                              onPressed: () => e.seek(e.position + 5000),
                              icon: const Icon(
                                Icons.forward_5_rounded,
                                size: 20,
                              ),
                            ),
                            Expanded(
                              child: Text(
                                '${timestamp(e.position)}  /  ${timestamp(e.duration)}',
                                textAlign: TextAlign.center,
                                style: timeStyle,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Fullscreen',
                              onPressed: fullscreen,
                              icon: Icon(
                                full
                                    ? Icons.fullscreen_exit_rounded
                                    : Icons.fullscreen_rounded,
                                size: 20,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // Scrollable timeline card
                    if (!full)
                      Expanded(
                        flex: 3,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
                          child: TimelineView(e),
                        ),
                      ),
                    // Elevated modern bottom editing dock
                    if (!full)
                      Container(
                        decoration: const BoxDecoration(
                          color: panel,
                          border: Border(top: BorderSide(color: line)),
                        ),
                        height: 76,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          children: [
                            for (final item
                                in <(String, IconData, VoidCallback)>[
                                  (
                                    'Split',
                                    Icons.content_cut_rounded,
                                    () => e.cut('split'),
                                  ),
                                  (
                                    'Trim',
                                    Icons.crop_rounded,
                                    () => e.mark(
                                      e.markIn == null || e.markOut != null,
                                    ),
                                  ),
                                  (
                                    'Delete',
                                    Icons.delete_outline_rounded,
                                    () => e.cut('delete'),
                                  ),
                                  (
                                    'Layout',
                                    Icons.dashboard_rounded,
                                    () {
                                      e.select('layout');
                                      showMobileSheet(
                                        'Layout & Canvas',
                                        (_) => SingleChildScrollView(
                                          padding: const EdgeInsets.all(14),
                                          child: LayoutControls(
                                            layout: e.layout,
                                            change: e.changeLayout,
                                            history: e.history,
                                            selected: e.selected,
                                            select: e.select,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                  if (!flat)
                                    (
                                      'Camera',
                                      Icons.videocam_rounded,
                                      () {
                                        e.select('camera');
                                        showMobileSheet(
                                          'Camera Layer',
                                          (_) => SingleChildScrollView(
                                            padding: const EdgeInsets.all(14),
                                            child: LayoutControls(
                                              layout: e.layout,
                                              change: e.changeLayout,
                                              history: e.history,
                                              selected: e.selected,
                                              select: e.select,
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  if (!flat)
                                    (
                                      'Screen',
                                      Icons.desktop_windows_rounded,
                                      () {
                                        e.select('screen');
                                        showMobileSheet(
                                          'Screen Layer',
                                          (_) => SingleChildScrollView(
                                            padding: const EdgeInsets.all(14),
                                            child: LayoutControls(
                                              layout: e.layout,
                                              change: e.changeLayout,
                                              history: e.history,
                                              selected: e.selected,
                                              select: e.select,
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  (
                                    'Audio',
                                    Icons.volume_up_rounded,
                                    () => showMobileSheet(
                                      'Audio',
                                      (_) => ListView(
                                        padding: const EdgeInsets.all(16),
                                        children: [
                                          SwitchListTile(
                                            title: const Text(
                                              'Mute project audio',
                                            ),
                                            value: e.edit['muted'] == true,
                                            onChanged: (val) => e.change(
                                              (s) => s['muted'] = val,
                                            ),
                                          ),
                                          Slider(
                                            value: (e.edit['volume'] as num)
                                                .toDouble(),
                                            onChanged: (val) => e.change(
                                              (s) => s['volume'] = val,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  (
                                    'Silence',
                                    Icons.graphic_eq_rounded,
                                    () => showMobileSheet(
                                      'Remove Silence',
                                      (_) => SilencePanel(e),
                                    ),
                                  ),
                                  (
                                    'MCP',
                                    Icons.hub_rounded,
                                    () => showMobileSheet(
                                      'MCP Integration',
                                      (_) => const SingleChildScrollView(
                                        padding: EdgeInsets.all(12),
                                        child: McpSettings(),
                                      ),
                                    ),
                                  ),
                                  ('Export', Icons.ios_share_rounded, export),
                                ])
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                child: Material(
                                  color: secondary,
                                  borderRadius: radius,
                                  child: InkWell(
                                    borderRadius: radius,
                                    onTap: item.$3,
                                    child: Container(
                                      width: 62,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        borderRadius: radius,
                                        border: Border.all(color: line),
                                      ),
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            item.$2,
                                            size: 19,
                                            color: accent,
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            item.$1,
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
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

          final right =
              !full &&
              (v.properties || e.showSilence) &&
              v.maximized != 'timeline' &&
              v.maximized != 'left';
          final left =
              !full &&
              ((v.browser &&
                      v.maximized.isEmpty &&
                      size.width > v.left + (right ? v.right : 0) + 425) ||
                  v.maximized == 'left');
          return Scaffold(
            body: Column(
              children: [
                if (!full)
                  Container(
                    color: panel,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        tool(
                          'Back to library',
                          Icons.arrow_back_rounded,
                          leaving ? null : close,
                        ),
                        const SizedBox(width: 4),
                        const BrandMark(size: 24),
                        if (size.width >= 1260)
                          const Text('  FrameCast  ', style: panelTitle),
                        tool('Projects', Icons.view_sidebar_outlined, () {
                          v.browser = !v.browser;
                          v.maximized = '';
                          persist();
                          e.refresh();
                        }),
                        tool(
                          'New Recording',
                          Icons.fiber_manual_record,
                          e.blocked ? null : () => leaveFor('@record'),
                          color: recordRed,
                        ),
                        SizedBox(
                          width: 100,
                          child: choices<String>(
                            v.workspace,
                            {
                              for (final k in [
                                'Recording',
                                'Editing',
                                'Layout',
                                'Audio',
                                'Reset',
                              ])
                                k: k,
                            },
                            (name) {
                              if (name == 'Recording') {
                                leaveFor('@record');
                                return;
                              }
                              if (name == 'Reset') {
                                e.view = Workbench();
                              } else {
                                v.switchTo(name);
                              }
                              e.showSilence = name == 'Audio';
                              persist();
                              e.refresh();
                            },
                          ),
                        ),
                        tool(
                          'Settings',
                          Icons.settings_outlined,
                          () => showDialog<void>(
                            context: context,
                            builder: (_) => const Dialog(
                              child: SizedBox(
                                width: 560,
                                child: Padding(
                                  padding: EdgeInsets.all(12),
                                  child: SettingsScreen(),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Flexible(
                          child: TextButton(
                            onPressed: rename,
                            child: Text(
                              e.project['name'],
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: save,
                          child: Text(
                            e.saveLabel,
                            style: const TextStyle(color: muted),
                          ),
                        ),
                        const Spacer(),
                        tool(
                          'MCP Integration',
                          Icons.hub_outlined,
                          () => showDialog<void>(
                            context: context,
                            builder: (_) => const Dialog(
                              child: SizedBox(
                                width: 520,
                                child: SingleChildScrollView(
                                  child: McpSettings(),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (size.width < 1260)
                          tool('Remove Silence', Icons.graphic_eq, () {
                            v.properties = true;
                            e.showSilence = true;
                            e.refresh();
                          })
                        else
                          TextButton.icon(
                            icon: const Icon(Icons.graphic_eq),
                            label: const Text('Remove Silence'),
                            onPressed: () => setState(() {
                              v.properties = true;
                              e.showSilence = true;
                            }),
                          ),
                        tool(
                          'Undo (⌘Z)',
                          Icons.undo,
                          e.history.undoStack.isEmpty
                              ? null
                              : () => e.undo(false),
                        ),
                        tool(
                          'Redo (⇧⌘Z)',
                          Icons.redo,
                          e.history.redoStack.isEmpty
                              ? null
                              : () => e.undo(true),
                        ),
                        tool(
                          ref
                              .read(platformBundleProvider)
                              .capabilities
                              .fileManagerLabel,
                          Icons.folder_open,
                          () => e.command(EditorAction.reveal),
                        ),
                        tool('Toggle inspector', Icons.tune, () {
                          v.properties = !v.properties;
                          v.maximized = '';
                          persist();
                          e.refresh();
                        }),
                        const SizedBox(width: 10),
                        FilledButton.icon(
                          onPressed: e.blocked ? null : export,
                          icon: const Icon(Icons.ios_share, size: 16),
                          label: const Text('Export'),
                        ),
                      ],
                    ),
                  ),
                if (e.previewEdit != null && !full)
                  ColoredBox(
                    color: panel,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Text(
                          "Proposal preview · Original timeline unchanged",
                          style: TextStyle(color: accent),
                        ),
                        TextButton(
                          onPressed: e.transition
                              ? null
                              : () async {
                                  try {
                                    await e.preview(null);
                                  } catch (error) {
                                    if (context.mounted) {
                                      message(context, error);
                                    }
                                  }
                                },
                          child: const Text('Restore original'),
                        ),
                      ],
                    ),
                  ),
                if (failure != null)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          failure,
                          maxLines: 2,
                          style: const TextStyle(color: Colors.orangeAccent),
                        ),
                      ),
                      tool(
                        'Dismiss',
                        Icons.close,
                        () => setState(() => e.error = null),
                      ),
                    ],
                  ),
                if (full || v.maximized != 'timeline')
                  Expanded(
                    child: Row(
                      children: [
                        if (left) ...[
                          SizedBox(
                            width: v.maximized == 'left' ? size.width : v.left,
                            child: GestureDetector(
                              onDoubleTap: () => toggle('left'),
                              child: SourceBrowser(e, workspace, leaveFor),
                            ),
                          ),
                          if (v.maximized != 'left')
                            Splitter((dx) {
                              v.left = (v.left + dx).clamp(160, 360);
                              e.refresh();
                            }, persist),
                        ],
                        if (!full && v.maximized.isEmpty)
                          ColoredBox(
                            color: panel,
                            child: SizedBox(
                              width: 36,
                              child: ListView(
                                children: [
                                  for (final pair in [
                                    ('Select', Icons.near_me_outlined),
                                    ('Pan', Icons.pan_tool_outlined),
                                    ('Razor', Icons.content_cut),
                                    ('Trim', Icons.crop),
                                    ('Zoom', Icons.zoom_in),
                                  ])
                                    tool(
                                      pair.$1,
                                      pair.$2,
                                      () {
                                        v.tool = pair.$1;
                                        e.refresh();
                                      },
                                      color: v.tool == pair.$1 ? accent : muted,
                                    ),
                                  const Divider(),
                                  tool(
                                    'Toggle timeline',
                                    Icons.view_timeline_outlined,
                                    () {
                                      v.timeline = !v.timeline;
                                      persist();
                                      e.refresh();
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (full || v.maximized.isEmpty)
                          Expanded(
                            child: Column(
                              children: [
                                Expanded(
                                  child: DragTarget<String>(
                                    onAcceptWithDetails: (item) {
                                      if (!flat &&
                                          workspace.presets.containsKey(
                                            item.data,
                                          )) {
                                        e.change(
                                          (state) => state['layout'] = clone(
                                            workspace.presets[item.data]!,
                                          ),
                                        );
                                      }
                                    },
                                    builder: (_, _, _) => Monitor(
                                      v,
                                      LayerCanvas(
                                        layout: e.layout,
                                        selected: full ? 'layout' : e.selected,
                                        editable: !flat && !full && !e.blocked,
                                        snap: v.snap,
                                        safe: v.safe && !full,
                                        select: (k) {
                                          v.track = k;
                                          e.select(k);
                                        },
                                        begin: e.history.begin,
                                        end: () {
                                          e.history.end();
                                          e.refresh();
                                        },
                                        change: e.changeLayout,
                                        child: platformPreviewSurface(
                                          textureId: texture,
                                          surfaceKind: 'editor',
                                          layout: e.layout,
                                        ),
                                      ),
                                      e.refresh,
                                      full: full,
                                    ),
                                  ),
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        width: 64,
                                        child: choices<int>(v.quality, {
                                          for (final n in [360, 540, 720, 1080])
                                            n: '${n}p',
                                        }, e.quality),
                                      ),
                                      tool(
                                        'Back 5 seconds',
                                        Icons.replay_5,
                                        () => e.seek(e.position - 5000),
                                      ),
                                      tool(
                                        'Play or pause',
                                        e.playing
                                            ? Icons.pause
                                            : Icons.play_arrow,
                                        () => e.command(EditorAction.playPause),
                                      ),
                                      tool(
                                        'Forward 5 seconds',
                                        Icons.forward_5,
                                        () => e.seek(e.position + 5000),
                                      ),
                                      Text(
                                        '${timestamp(e.position, precise: true)}  /  ${timestamp(e.duration, precise: true)}',
                                        style: timeStyle,
                                      ),
                                      const SizedBox(width: 12),
                                      SizedBox(
                                        width: 72,
                                        child: choices<double>(
                                          e.speed,
                                          {
                                            for (final n in [
                                              .5,
                                              1.0,
                                              1.25,
                                              1.5,
                                              2.0,
                                            ])
                                              n: '$n×',
                                          },
                                          (v) {
                                            setState(() => e.speed = v);
                                            e.command(EditorAction.rate, v);
                                          },
                                        ),
                                      ),
                                      tool(
                                        'Mute preview',
                                        e.muted
                                            ? Icons.volume_off
                                            : Icons.volume_up,
                                        () {
                                          setState(() => e.muted = !e.muted);
                                          e.command(
                                            EditorAction.mute,
                                            e.muted ? 1 : 0,
                                          );
                                        },
                                      ),
                                      tool(
                                        'Fullscreen preview',
                                        full
                                            ? Icons.fullscreen_exit
                                            : Icons.fullscreen,
                                        fullscreen,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (right) ...[
                          if (v.maximized.isEmpty)
                            Splitter((dx) {
                              v.right = (v.right - dx).clamp(254, 410);
                              e.refresh();
                            }, persist),
                          SizedBox(
                            width: v.maximized == 'right'
                                ? size.width
                                : e.showSilence
                                ? 312
                                : v.right,
                            child: e.showSilence
                                ? SilencePanel(e)
                                : properties(),
                          ),
                        ],
                      ],
                    ),
                  ),
                if (!full &&
                    v.timeline &&
                    (v.maximized.isEmpty || v.maximized == 'timeline')) ...[
                  Splitter(
                    (dy) {
                      v.height = (v.height - dy).clamp(168, size.height * .52);
                      e.refresh();
                    },
                    persist,
                    vertical: true,
                  ),
                  if (v.maximized == 'timeline')
                    Expanded(child: TimelineView(e))
                  else
                    SizedBox(
                      height: v.height.clamp(168, size.height * .52),
                      child: TimelineView(e),
                    ),
                ],
                if (!full)
                  Container(
                    height: 24,
                    color: secondary,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 7,
                          color: e.saveError == null ? success : warn,
                        ),
                        Expanded(
                          child: Text(
                            '  ${e.saveLabel}    ·    ${v.quality}p preview    ·    ${(e.project["fps"] as num).toStringAsFixed(2)} fps source    ·    ${v.tool}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (e.externalBusy)
                          Text('Export ${(e.progress * 100).round()}%   '),
                        if (e.operation?.state == 'running')
                          const Text('Analyzing audio    '),
                        ListenableBuilder(
                          listenable: integration,
                          builder: (_, _) => Text(
                            integration.running
                                ? 'MCP  ●  ${integration.server.clients.length} clients'
                                : 'MCP  off',
                            style: TextStyle(
                              color: integration.running ? success : muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    ),
  );
}
