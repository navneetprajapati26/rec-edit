import 'dart:math';

import 'edit_model.dart';
import '../silence/proposal.dart';

Never invalid(String message) => throw FormatException(message);

const alignments = [
  'topLeft',
  'topCenter',
  'topRight',
  'centerLeft',
  'center',
  'centerRight',
  'bottomLeft',
  'bottomCenter',
  'bottomRight',
];
const aliases = {
  'cornerRadius': 'radius',
  'borderWidth': 'border',
  'backgroundColor': 'matte',
};
String hex(String value) {
  final color = value.replaceFirst(RegExp('^#'), '').toUpperCase();
  if (!RegExp(r'^[0-9A-F]{6}$').hasMatch(color)) {
    invalid('Expected six hexadecimal digits');
  }
  return color;
}

void validateLayout(Json l) {
  final num w = l['width'], h = l['height'];
  if (min(w, h) < 64 || max(w, h) > 8192 || max(w, h) > 3 * min(w, h)) {
    invalid('Canvas must be 64–8192 px, within 3:1');
  }
  for (final key in ['screen', 'camera']) {
    final f = l[key];
    if (f['width'] < 1 ||
        f['height'] < 1 ||
        f['x'] < 0 ||
        f['y'] < 0 ||
        f['x'] + f['width'] > w + .001 ||
        f['y'] + f['height'] > h + .001) {
      invalid('$key exceeds canvas bounds');
    }
    if (f['shape'] == 'circle' && (f['width'] - f['height']).abs() > .001) {
      invalid('Circle requires equal sides');
    }
    final c = f['crop'];
    if (c != null && (c[0] + c[2] >= 1 || c[1] + c[3] >= 1)) {
      invalid('Crop must retain image area');
    }
  }
}

void patchLayout(Json layout, Json changes) {
  final canvas = changes['canvas'] as Json? ?? {};
  if (canvas.containsKey('width') || canvas.containsKey('height')) {
    resizeCanvas(
      layout,
      (canvas['width'] ?? layout['width']) + 0.0,
      (canvas['height'] ?? layout['height']) + 0.0,
    );
  }
  if (canvas['backgroundColor'] != null) {
    layout['color'] = hex(canvas['backgroundColor']);
    layout.remove('gradient');
    layout.remove('imageID');
  }
  if (canvas['gradient'] != null) {
    layout['gradient'] = hex(canvas['gradient']);
    layout.remove('imageID');
  }
  for (final key in ['screen', 'camera']) {
    final patch = changes[key == 'camera' ? 'webcam' : key] as Json?;
    if (patch == null) continue;
    final f = layout[key] as Json;
    final num oldW = f['width'], oldH = f['height'];
    final unit = patch['unit'] ?? 'pixels';
    for (final entry in patch.entries) {
      final name = aliases[entry.key] ?? entry.key;
      dynamic value = entry.value;
      if (['alignment', 'margin', 'unit', 'relative', 'scale'].contains(name)) {
        continue;
      }
      if (['matte', 'borderColor'].contains(name)) {
        value = hex(value);
      } else if (['x', 'y', 'width', 'height'].contains(name)) {
        final axis = name == 'x' || name == 'width' ? 'width' : 'height';
        if (unit != 'pixels') {
          value = value * layout[axis] / (unit == 'percent' ? 100 : 1);
        }
        if (patch['relative'] == true) value += f[name];
      }
      f[name] = value;
    }
    if (patch['scale'] != null) {
      f['width'] = oldW * patch['scale'];
      f['height'] = oldH * patch['scale'];
    }
    if (f['shape'] == 'circle') {
      f['width'] = f['height'] =
          patch.containsKey('height') && !patch.containsKey('width')
          ? f['height']
          : f['width'];
    } else if (f['locked']) {
      if (patch.containsKey('width') && !patch.containsKey('height')) {
        f['height'] = f['width'] * oldH / oldW;
      }
      if (patch.containsKey('height') && !patch.containsKey('width')) {
        f['width'] = f['height'] * oldW / oldH;
      }
    }
    final String? alignment = patch['alignment'];
    final num margin = patch['margin'] ?? 0;
    for (final axis in ['x', 'y']) {
      final dimension = axis == 'x' ? 'width' : 'height';
      final num bound = layout[dimension] - f[dimension];
      if (bound < 0) invalid('Layer larger than canvas');
      if (alignment != null) {
        final a = alignment.toLowerCase();
        f[axis] = a.contains(axis == 'x' ? 'left' : 'top')
            ? margin
            : a.contains(axis == 'x' ? 'right' : 'bottom')
            ? bound - margin
            : bound / 2;
      } else if (!patch.containsKey(axis)) {
        f[axis] = min(f[axis] as num, bound);
      }
    }
  }
  validateLayout(layout);
}

List<Span> editedCuts(
  Timeline t,
  List<Span> ranges,
  bool original,
  int duration,
) {
  final sorted = SilenceRemovalService.merge(
    ranges,
    original ? duration : t.duration,
  );
  if (!original) return sorted;
  final result = <Span>[];
  var offset = 0;
  for (final span in t.ranges) {
    for (final r in sorted) {
      final a = max(span.first, r.first), b = min(span.last, r.last);
      if (b > a) result.add([offset + a - span.first, offset + b - span.first]);
    }
    offset += span.last - span.first;
  }
  return result;
}

// Pure transforms on a transaction copy. The editor owns commits and undo.
void runEdit(
  Json state,
  Json command,
  int duration,
  Map<String, Json> presets,
) {
  final action = command['action'] as String;
  final t = Timeline(state['ranges']);
  final original = command['timelineMode'] == 'original';
  final layout = state['layout'] as Json;
  switch (action) {
    case 'update_layout':
      updateCanvas(state, (layout) => patchLayout(layout, command['changes']));
    case 'set_background_color':
      patchLayout(layout, {
        'canvas': {'backgroundColor': command['color']},
      });
    case 'set_webcam_size':
    case 'set_webcam_shape':
    case 'align_webcam':
      patchLayout(layout, {
        'webcam': {
          for (final key in ['width', 'height', 'shape', 'alignment', 'margin'])
            if (command[key] != null) key: command[key],
        },
      });
    case 'reset_layout':
      replaceLayout(state, builtins()[tutorial]!);
    case 'apply_layout_preset':
      final preset = presets[command['name']];
      if (preset == null) invalid('Unknown layout preset');
      replaceLayout(state, preset);
    case 'set_audio_volume':
      state['volume'] = command['volume'];
    case 'mute_audio':
      state['muted'] = true;
    case 'unmute_audio':
      state['muted'] = false;
    case 'reset_audio_settings':
      state['muted'] = false;
      state['volume'] = 1.0;
    case 'add_marker':
    case 'update_marker':
    case 'remove_marker':
      final markers = state['markers'] ??= <dynamic>[];
      final index = markers.indexWhere(
        (dynamic v) => v['id'] == command['markerId'],
      );
      if (action != 'add_marker' && index < 0) invalid('Unknown marker');
      if (action == 'remove_marker') {
        markers.removeAt(index);
        return;
      }
      final int ms = command['timestampMs'];
      if (ms >= (original ? duration : t.duration)) {
        invalid('Marker outside timeline');
      }
      final item = {
        'id': command['markerId'] ?? uniqueId(),
        'label': command['label'] ?? 'Marker',
        'sourceMs': original ? ms : t.sourceAt(ms),
      };
      if (action == 'add_marker') {
        markers.add(item);
      } else {
        markers[index] = item;
      }
    case 'split_at_timestamp':
      final int time = command['timestampMs'];
      final pos = original ? t.editedAt(time) : time;
      if (pos == null || pos <= 0 || pos >= t.duration) {
        invalid('Split outside retained media');
      }
      state['ranges'] = t.split(pos);
    case 'reset_timeline_edits':
      state['ranges'] = [
        [0, duration],
      ];
    case 'restore_removed_range':
      final int start = command['start'], end = command['end'];
      if (t.ranges.any((r) => r.first < end && r.last > start)) {
        invalid('Range overlaps retained media');
      }
      state['ranges'] = SilenceRemovalService.merge([
        ...t.ranges,
        [start, end],
      ], duration);
    case 'trim_start':
    case 'trim_end':
      final int n = command['durationMs'];
      if (n >= t.duration) invalid('Cannot remove complete recording');
      state['ranges'] = action == 'trim_start'
          ? t.slice(n, t.duration)
          : t.slice(0, t.duration - n);
    case 'trim_video':
    case 'remove_range':
    case 'remove_ranges':
    case 'keep_only_ranges':
      final input = command['ranges'] ?? [command];
      final ranges = editedCuts(
        t,
        [
          for (final r in input) [r['start'], r['end']],
        ],
        original,
        duration,
      );
      if (ranges.isEmpty) invalid('No retained media at that time');
      state['ranges'] = action == 'keep_only_ranges' || action == 'trim_video'
          ? [for (final r in ranges) ...t.slice(r.first, r.last)]
          : EditProposal('', 0, t, ranges, {}).retained;
    default:
      invalid('Unsupported command');
  }
}
