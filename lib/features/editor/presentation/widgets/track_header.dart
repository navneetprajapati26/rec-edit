import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/desktop.dart';
import '../../domain/edit_model.dart';
import '../controllers/editor_controller.dart';
import 'panels.dart';

/// The user's colour for a track, else one for what the track usually holds.
/// Only for display.
Color trackColor(BuildContext context, Json? track) =>
    parseGroupColor(track?['color'] as String?) ??
    switch (track?['suggestedRole'] ?? track?['kind']) {
      'audio' => success,
      'screen' => accent,
      'camera' => accentSecondary,
      _ => Theme.of(context).colorScheme.tertiary,
    };

/// Out of the picture, or silent, because of its own or another track's setting.
bool isTrackInactive(List<Json> tracks, Json track) {
  final soloed = tracks.any(
    (t) => t['kind'] == track['kind'] && t['solo'] == true,
  );
  return track[track['kind'] == 'video' ? 'hidden' : 'muted'] == true ||
      soloed && track['solo'] != true;
}

/// Asks before clips would leave the timeline with their track.
Future<void> confirmDeleteTrack(
  BuildContext context,
  EditorController editor,
  Json track,
) async {
  final id = track['id'] as String;
  final count = editor.clipsOnTrack(id).length;
  if (count > 0) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Delete “${track['name']}”?'),
        content: SizedBox(
          width: 340,
          child: Text(
            '$count ${count == 1 ? 'clip' : 'clips'} will be removed from the '
            'timeline. Their media stays in Assets.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: recordRed),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Delete track'),
          ),
        ],
      ),
    );
    if (ok != true) return;
  }
  editor.deleteTrack(id);
}

/// Name and switches of one timeline track. Dragging and resizing are reported
/// to the timeline, which knows where the other tracks are.
class TrackHeader extends StatefulWidget {
  const TrackHeader({
    super.key,
    required this.editor,
    required this.track,
    required this.compact,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
    required this.onResize,
    required this.onResizeEnd,
    this.highlighted = false,
    this.dragging = false,
  });

  final EditorController editor;
  final Json track;

  /// Shows only the name, one switch, the lock and the menu.
  final bool compact;
  final bool highlighted, dragging;
  final GestureDragStartCallback onDragStart;
  final GestureDragUpdateCallback onDragUpdate;
  final VoidCallback onDragEnd, onDragCancel, onResizeEnd;
  final ValueChanged<double> onResize;

  @override
  State<TrackHeader> createState() => _TrackHeaderState();
}

class _TrackHeaderState extends State<TrackHeader> {
  final _menu = GlobalKey<PopupMenuButtonState<String>>();
  final _focus = FocusNode();
  TextEditingController? _name;

  EditorController get e => widget.editor;
  Json get track => widget.track;
  String get id => track['id'] as String;
  bool get isVideo => track['kind'] == 'video';
  bool _on(String flag) => track[flag] == true;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (mounted && !_focus.hasFocus && _name != null) {
        _finishRename(keepBlank: false);
      }
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    _name?.dispose();
    super.dispose();
  }

  void _startRename() {
    final name = track['name'] as String;
    setState(() {
      _name?.dispose();
      _name = TextEditingController(text: name)
        ..selection = TextSelection(baseOffset: 0, extentOffset: name.length);
    });
    _focus.requestFocus();
  }

  void _stopRename() {
    final old = _name;
    if (old == null) return;
    setState(() => _name = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  /// A refused name stays open for correction, except when focus was lost.
  void _finishRename({bool keepBlank = true}) {
    final name = _name!.text.trim();
    final ok =
        name == track['name'] ||
        (name.isEmpty && !keepBlank) ||
        e.renameTrack(id, name);
    if (ok || !keepBlank) _stopRename();
  }

  void _toggle(String flag) => e.updateTrack(id, {flag: !_on(flag)});

  void _addBeside(int offset) {
    final at = e.tracks.indexWhere((t) => t['id'] == id);
    final added = e.addTrack(track['kind'] as String, index: at + offset);
    if (added != null) e.selectTrack(added);
  }

  void _run(String action) {
    switch (action) {
      case 'rename':
        _startRename();
      case 'hidden' || 'muted' || 'solo':
        _toggle(action);
      case 'up':
        e.moveTrackBy(id, -1);
      case 'down':
        e.moveTrackBy(id, 1);
      case 'above':
        _addBeside(0);
      case 'below':
        _addBeside(1);
      case 'duplicate':
        final copy = e.duplicateTrack(id);
        if (copy != null) e.selectTrack(copy);
      case 'frame':
        e.useTrackFrameForTrack(id);
      case 'delete':
        confirmDeleteTrack(context, e, track);
      case 'deleteEmpty':
        e.deleteEmptyTracks();
      default:
        if (action.startsWith('color:')) {
          final hex = action.substring(6);
          e.updateTrack(id, {'color': hex.isEmpty ? null : hex});
        }
    }
  }

  List<PopupMenuEntry<String>> _items(BuildContext context) {
    final locked = _on('locked');
    final clips = e.clipsOnTrack(id);
    PopupMenuItem<String> item(
      String value,
      IconData icon,
      String label, {
      bool enabled = true,
      Color? color,
    }) => PopupMenuItem(
      value: value,
      enabled: enabled,
      height: 36,
      child: Row(
        children: [
          Icon(icon, size: 16, color: enabled ? color : null),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: enabled ? TextStyle(color: color) : null,
            ),
          ),
        ],
      ),
    );
    return [
      item('rename', Icons.edit_outlined, 'Rename'),
      if (widget.compact) ...[
        if (isVideo)
          item(
            'muted',
            _on('muted') ? Icons.volume_up_rounded : Icons.volume_off_rounded,
            _on('muted') ? 'Unmute' : 'Mute',
          ),
        item(
          'solo',
          Icons.headphones_rounded,
          _on('solo') ? 'Turn solo off' : 'Solo',
        ),
      ],
      const PopupMenuDivider(),
      item(
        'up',
        Icons.arrow_upward_rounded,
        'Move up',
        enabled: e.canMoveTrack(id, -1),
      ),
      item(
        'down',
        Icons.arrow_downward_rounded,
        'Move down',
        enabled: e.canMoveTrack(id, 1),
      ),
      item('above', Icons.vertical_align_top_rounded, 'Add track above'),
      item('below', Icons.vertical_align_bottom_rounded, 'Add track below'),
      item('duplicate', Icons.copy_rounded, 'Duplicate track'),
      _PlainEntry(
        height: 56,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Colour',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final preset in clipColorPresets)
                  _swatch(preset.label, preset.hex),
              ],
            ),
          ],
        ),
      ),
      if (isVideo)
        item(
          'frame',
          Icons.crop_free_rounded,
          'Use track frame for all clips',
          enabled: !locked && clips.any((c) => c['layerOverride'] != null),
        ),
      const PopupMenuDivider(),
      item(
        'delete',
        Icons.delete_outline_rounded,
        'Delete track',
        enabled: !locked,
        color: recordRed,
      ),
      item(
        'deleteEmpty',
        Icons.playlist_remove_rounded,
        'Delete empty tracks',
        enabled: e.tracks.any(
          (t) =>
              t['locked'] != true && e.clipsOnTrack(t['id'] as String).isEmpty,
        ),
      ),
    ];
  }

  Widget _swatch(String name, String? hex) {
    final selected = track['color'] == hex;
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: '$name colour',
      child: Semantics(
        button: true,
        selected: selected,
        label: '$name colour',
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => Navigator.pop(context, 'color:${hex ?? ''}'),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: trackColor(context, {...track, 'color': hex}),
                border: Border.all(
                  width: 2,
                  color: selected ? scheme.onSurface : Colors.transparent,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _button(
    String label,
    IconData icon,
    VoidCallback action, {
    Color? on,
  }) => IconButton(
    tooltip: label,
    onPressed: action,
    iconSize: 14,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 22, height: 24),
    style: IconButton.styleFrom(
      minimumSize: const Size(22, 24),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: Icon(
      icon,
      semanticLabel: label,
      color: on ?? Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );

  Widget _switch(String flag) {
    final name = track['name'];
    final on = _on(flag);
    final (label, icon, color) = switch (flag) {
      'hidden' => (
        on ? 'Show $name' : 'Hide $name',
        on ? Icons.visibility_off_outlined : Icons.visibility_outlined,
        Theme.of(context).colorScheme.legible(warn),
      ),
      'muted' => (
        on ? 'Unmute $name' : 'Mute $name',
        on ? Icons.volume_off_rounded : Icons.volume_up_rounded,
        Theme.of(context).colorScheme.legible(warn),
      ),
      'solo' => (
        on ? 'Turn solo off for $name' : 'Solo $name',
        Icons.headphones_rounded,
        accentSecondary,
      ),
      _ => (
        on ? 'Unlock $name' : 'Lock $name',
        on ? Icons.lock_rounded : Icons.lock_open_rounded,
        Theme.of(context).colorScheme.legible(warn),
      ),
    };
    return _button(label, icon, () => _toggle(flag), on: on ? color : null);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = trackColor(context, track);
    final name = track['name'] as String;
    final selected = e.selectedTrackId == id;
    final editing = _name != null;
    final inactive = isTrackInactive(e.tracks, track);

    final title = editing
        ? Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape) {
                _stopRename();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: TextField(
              controller: _name,
              focusNode: _focus,
              autofocus: true,
              onEditingComplete: _finishRename,
              onTapOutside: (_) => _focus.unfocus(),
              style: TextStyle(fontSize: 11, color: scheme.onSurface),
              decoration: const InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 5,
                ),
              ),
            ),
          )
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTap: _startRename,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface.withValues(alpha: inactive ? 0.5 : 1),
                ),
              ),
            ),
          );

    return Semantics(
      container: true,
      selected: selected,
      label: 'Track $name',
      child: Opacity(
        opacity: widget.dragging ? 0.5 : 1,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // A mouse can drag the header anywhere; touch keeps scrolling the
            // list and uses the handle or the menu.
            Listener(
              onPointerDown: (_) {
                if (e.selectedTrackId != id) e.selectTrack(id);
              },
              child: GestureDetector(
                supportedDevices: const {PointerDeviceKind.mouse},
                onVerticalDragStart: editing ? null : widget.onDragStart,
                onVerticalDragUpdate: editing ? null : widget.onDragUpdate,
                onVerticalDragEnd: editing ? null : (_) => widget.onDragEnd(),
                onVerticalDragCancel: editing ? null : widget.onDragCancel,
                onSecondaryTapUp: (_) => _menu.currentState?.showButtonMenu(),
                child: Container(
                  padding: const EdgeInsets.only(left: 4, right: 2),
                  decoration: BoxDecoration(
                    color: widget.highlighted
                        ? color.withValues(alpha: 0.2)
                        : selected
                        ? scheme.surfaceContainerHigh
                        : scheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: selected ? accent : scheme.outlineVariant,
                      width: selected ? 1.5 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 3,
                        margin: const EdgeInsets.symmetric(vertical: 6),
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: pillRadius,
                        ),
                      ),
                      if (widget.compact)
                        const SizedBox(width: 5)
                      else
                        Tooltip(
                          message: 'Drag to reorder $name',
                          child: MouseRegion(
                            cursor: SystemMouseCursors.grab,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onVerticalDragStart: widget.onDragStart,
                              onVerticalDragUpdate: widget.onDragUpdate,
                              onVerticalDragEnd: (_) => widget.onDragEnd(),
                              onVerticalDragCancel: widget.onDragCancel,
                              child: SizedBox(
                                width: 18,
                                height: double.infinity,
                                child: Icon(
                                  Icons.drag_indicator_rounded,
                                  size: 14,
                                  semanticLabel: 'Drag to reorder $name',
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      Expanded(child: title),
                      if (!editing) ...[
                        if (isVideo) _switch('hidden'),
                        if (!widget.compact || !isVideo) _switch('muted'),
                        if (!widget.compact) _switch('solo'),
                        _switch('locked'),
                        SizedBox(
                          width: 20,
                          height: 24,
                          child: PopupMenuButton<String>(
                            key: _menu,
                            tooltip: 'Options for $name',
                            padding: EdgeInsets.zero,
                            iconSize: 14,
                            style: IconButton.styleFrom(
                              minimumSize: const Size(20, 24),
                              padding: EdgeInsets.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            icon: Icon(
                              Icons.more_vert_rounded,
                              semanticLabel: 'Options for $name',
                              color: scheme.onSurfaceVariant,
                            ),
                            onSelected: _run,
                            itemBuilder: _items,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 6,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeUpDown,
                child: GestureDetector(
                  key: ValueKey('track-resize-$id'),
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: (d) => widget.onResize(d.delta.dy),
                  onVerticalDragEnd: (_) => widget.onResizeEnd(),
                  onVerticalDragCancel: widget.onResizeEnd,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A menu row whose child handles its own taps.
class _PlainEntry extends PopupMenuEntry<String> {
  const _PlainEntry({required this.height, required this.child});
  @override
  final double height;
  final Widget child;

  @override
  bool represents(String? value) => false;

  @override
  State<_PlainEntry> createState() => _PlainEntryState();
}

class _PlainEntryState extends State<_PlainEntry> {
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: widget.child,
  );
}
