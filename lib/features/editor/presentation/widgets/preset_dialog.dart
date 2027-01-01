import 'package:material_ui/material_ui.dart';

import '../../../../core/workspace/workspace.dart';
import '../../domain/edit_model.dart';
import '../../domain/track_model.dart';
import '../controllers/editor_controller.dart';

/// Sets up the tracks and frames of [preset]. A timeline with clips asks first,
/// because their frames may move; an empty one changes at once.
Future<void> choosePreset(
  BuildContext context,
  EditorController editor,
  String name,
  Json preset,
) async {
  if (editor.blocked) return;
  if (editor.clips.isEmpty) {
    editor.applyLayoutPreset(preset);
    return;
  }
  final choice = await showDialog<({bool resetFrames, bool changeCanvas})>(
    context: context,
    builder: (_) => _ApplyPresetDialog(
      name: name,
      ownFrames: editor.clipsWithOwnFrame,
      newSize: _size(preset) == '${editor.canvasWidth} × ${editor.canvasHeight}'
          ? null
          : _size(preset),
    ),
  );
  if (choice == null || !context.mounted) return;
  editor.applyLayoutPreset(
    preset,
    resetFrames: choice.resetFrames,
    changeCanvas: choice.changeCanvas,
  );
}

String _size(Json preset) =>
    '${(preset['width'] as num).round()} × ${(preset['height'] as num).round()}';

class _ApplyPresetDialog extends StatefulWidget {
  const _ApplyPresetDialog({
    required this.name,
    required this.ownFrames,
    required this.newSize,
  });
  final String name;
  final int ownFrames;
  final String? newSize;

  @override
  State<_ApplyPresetDialog> createState() => _ApplyPresetDialogState();
}

class _ApplyPresetDialogState extends State<_ApplyPresetDialog> {
  bool resetFrames = false, changeCanvas = false;

  Widget _option(String label, bool value, ValueChanged<bool> set) =>
      CheckboxListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(label, style: const TextStyle(fontSize: 13)),
        value: value,
        onChanged: (v) => setState(() => set(v ?? false)),
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Apply ${widget.name}?'),
    content: SizedBox(
      width: 380,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Adds missing tracks and sets their frames. '
              'Clips are never removed.',
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            if (widget.ownFrames > 0)
              _option(
                'Also reset frames I set on clips (${widget.ownFrames})',
                resetFrames,
                (v) => resetFrames = v,
              ),
            if (widget.newSize != null)
              _option(
                'Change the canvas to ${widget.newSize}',
                changeCanvas,
                (v) => changeCanvas = v,
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (
          resetFrames: resetFrames,
          changeCanvas: changeCanvas,
        )),
        child: const Text('Apply'),
      ),
    ],
  );
}

const _frameDefaults = <String, Object?>{
  'radius': 32.0,
  'border': 0.0,
  'padding': 0.0,
  'opacity': 1.0,
  'fill': false,
  'mirror': false,
  'visible': true,
  'locked': true,
  'shape': 'rounded',
  'borderColor': 'FFFFFF',
  'matte': '0D1721',
};

bool _same(dynamic a, dynamic b) {
  if (a is num && b is num) return (a - b).abs() < 0.01;
  if (a is Map && b is Map) {
    return {
      ...a.keys,
      ...b.keys,
    }.every((k) => _same(a[k] ?? _frameDefaults[k], b[k] ?? _frameDefaults[k]));
  }
  if (a is List && b is List) {
    return a.length == b.length &&
        [for (var i = 0; i < a.length; i++) i].every((i) => _same(a[i], b[i]));
  }
  return a == b;
}

/// The preset [current] looks like, or null for a custom layout. With tracks,
/// every frame of the preset must be in use on a track for the same picture;
/// the preset that explains the most tracks wins.
String? matchingPreset(Json current, Map<String, Json> presets) {
  if (current['slots'] is! List) {
    for (final entry in presets.entries) {
      if (_same(presetLayout(entry.value), current)) return entry.key;
    }
    return null;
  }
  List<Json> videoSlots(Json preset) => [
    for (final s in slotsOf(preset))
      if (s['kind'] == 'video') s,
  ];
  String? best;
  var most = 0;
  for (final entry in presets.entries) {
    final canvas = entry.value;
    if (![
      'width',
      'height',
      'color',
      'gradient',
      'imageID',
    ].every((key) => _same(canvas[key], current[key]))) {
      continue;
    }
    final free = videoSlots(current);
    final slots = videoSlots(canvas);
    final fits = slots.every((slot) {
      final at = free.indexWhere(
        (s) =>
            s['suggestedRole'] == slot['suggestedRole'] &&
            _same(s['frame'], slot['frame']),
      );
      if (at < 0) return false;
      free.removeAt(at);
      return true;
    });
    if (fits && slots.length > most) {
      best = entry.key;
      most = slots.length;
    }
  }
  return best;
}
