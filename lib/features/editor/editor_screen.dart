import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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
  bool inspector = true, full = false, leaving = false;
  double height = 178;
  @override
  void dispose() {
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
    if (leaving) return;
    setState(() => leaving = true);
    try {
      await e.flush();
      await e.api.closeProject();
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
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
    if (e.playing) await e.command(EditorAction.playPause);
    if (mounted) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ExportDialog(e, workspace, texture),
      );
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
      width: 274,
      child: Material(
        color: panel,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          children: [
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
          final failure = e.saveError ?? e.error;
          return Scaffold(
            body: Column(
              children: [
                if (!full)
                  Container(
                    color: panel,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        tool(
                          'Back to library',
                          Icons.arrow_back,
                          leaving ? null : close,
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
                          'Reveal recording in Finder',
                          Icons.folder_open,
                          () => e.command(EditorAction.reveal),
                        ),
                        tool(
                          'Toggle inspector',
                          Icons.tune,
                          () => setState(() => inspector = !inspector),
                        ),
                        const SizedBox(width: 10),
                        FilledButton.icon(
                          onPressed: export,
                          icon: const Icon(Icons.ios_share, size: 16),
                          label: const Text('Export'),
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
                Expanded(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            Expanded(
                              child: Padding(
                                padding: EdgeInsets.all(full ? 0 : 18),
                                child: Center(
                                  child: LayerCanvas(
                                    layout: e.layout,
                                    selected: full ? 'layout' : e.selected,
                                    editable: !flat && !full,
                                    select: e.select,
                                    begin: e.history.begin,
                                    end: () {
                                      e.history.end();
                                      setState(() {});
                                    },
                                    change: e.changeLayout,
                                    child: Texture(textureId: texture),
                                  ),
                                ),
                              ),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                tool(
                                  'Back 5 seconds',
                                  Icons.replay_5,
                                  () => e.seek(e.position - 5000),
                                ),
                                tool(
                                  'Play or pause',
                                  e.playing ? Icons.pause : Icons.play_arrow,
                                  () => e.command(EditorAction.playPause),
                                ),
                                tool(
                                  'Forward 5 seconds',
                                  Icons.forward_5,
                                  () => e.seek(e.position + 5000),
                                ),
                                Text(
                                  '${timestamp(e.position, precise: true)}  /  ${timestamp(e.duration, precise: true)}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                const SizedBox(width: 12),
                                SizedBox(
                                  width: 72,
                                  child: choices<double>(
                                    e.speed,
                                    {
                                      for (final n in [.5, 1.0, 1.25, 1.5, 2.0])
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
                                  e.muted ? Icons.volume_off : Icons.volume_up,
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
                          ],
                        ),
                      ),
                      if (inspector && !full) properties(),
                    ],
                  ),
                ),
                if (!full) ...[
                  MouseRegion(
                    cursor: SystemMouseCursors.resizeUpDown,
                    child: GestureDetector(
                      onVerticalDragUpdate: (d) => setState(
                        () => height = (height - d.delta.dy).clamp(136, 280),
                      ),
                      child: Container(height: 7, color: line),
                    ),
                  ),
                  SizedBox(height: height, child: TimelineView(e)),
                ],
              ],
            ),
          );
        },
      ),
    ),
  );
}
