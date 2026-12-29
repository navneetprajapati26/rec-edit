import 'dart:convert';
import 'dart:math';

import 'edit_model.dart';
import 'track_model.dart';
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

String newUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0F) | 0x40;
  bytes[8] = (bytes[8] & 0x3F) | 0x80;
  String h(int a, int b) =>
      [for (var i = a; i < b; i++) bytes[i].toRadixString(16).padLeft(2, '0')]
          .join();
  return '${h(0, 4)}-${h(4, 6)}-${h(6, 8)}-${h(8, 10)}-${h(10, 16)}';
}

/// Why [preset] cannot be stored or applied, or null. Slots follow the same
/// rules as the tracks they become.
String? presetError(Json preset) {
  final w = preset['width'], h = preset['height'];
  if (w is! num || h is! num || !w.isFinite || !h.isFinite) {
    return 'Invalid layout preset canvas.';
  }
  if (min(w, h) < 64 || max(w, h) > 8192 || max(w, h) > 3 * min(w, h)) {
    return 'Invalid layout preset canvas. Use 64–8192 px, within 3:1.';
  }
  final raw = preset['slots'];
  if (raw == null) {
    for (final key in ['screen', 'camera']) {
      if (!isValidLayerStyle(preset[key])) {
        return 'Invalid layout preset $key frame.';
      }
    }
    return null;
  }
  if (raw is! List) return 'Invalid layout preset slots.';
  final tracks = <Json>[];
  for (final (i, slot) in raw.indexed) {
    if (slot is! Map ||
        slot['kind'] is! String ||
        slot['name'] is! String ||
        slot['suggestedRole'] is! String? ||
        slot['frame'] is! Map?) {
      return 'Invalid layout preset slot ${i + 1}.';
    }
    final role = slot['suggestedRole'];
    if (role != null && (role == 'audio') != (slot['kind'] == 'audio')) {
      return 'Layout preset slot "${slot['name']}" has a role that does not '
          'match its kind.';
    }
    tracks.add(
      makeTrack(
        id: deterministicUuid('slot:$i'),
        kind: slot['kind'] as String,
        name: slot['name'] as String,
        suggestedRole: role as String?,
        frame: slot['frame'] == null
            ? null
            : Map<String, dynamic>.from(slot['frame'] as Map),
      ),
    );
  }
  final error = validateTracks(tracks, const []);
  return error == null ? null : 'Invalid layout preset. $error';
}

/// The streams of [asset] that can become clips, picture first.
List<String> clipRolesOf(Json asset) {
  final streams = asset['tracks'] is Map ? asset['tracks'] as Map : const {};
  final hasAudio =
      ((asset['channels'] as num?)?.toInt() ?? 0) > 0 ||
      streams.containsKey('audio');
  return [
    ...switch (asset['kind']) {
      'screen_camera' => ['screen', 'camera'],
      'screen_only' => ['screen'],
      'camera_only' => ['camera'],
      _ => ['video'],
    },
    if (hasAudio) 'audio',
  ];
}

/// The frame a recorded picture starts with: the tutorial layout for a screen
/// and camera take, the full canvas for a camera on its own.
Json recordedFrame(String role, Json asset, Json layout) {
  final source = asset['kind'] == 'screen_camera'
      ? builtins()[tutorial]!
      : clone(layout);
  resizeCanvas(
    source,
    (layout['width'] as num).toDouble(),
    (layout['height'] as num).toDouble(),
  );
  final frame = clone(source[role] as Json)
    ..['visible'] = true
    ..['fill'] = role == 'camera';
  if (asset['kind'] == 'camera_only') {
    frame.addAll({
      'x': 0.0,
      'y': 0.0,
      'width': layout['width'],
      'height': layout['height'],
      'radius': 0.0,
      'shape': 'rectangle',
      'border': 0.0,
      'padding': 0.0,
    });
  }
  return frame;
}

/// Adds the track a [role] clip of [asset] needs when none fits.
Json addTrackForRole(
  String role,
  Json asset,
  List<Json> tracks,
  Json layout,
) {
  final kind = role == 'audio' ? 'audio' : 'video';
  final track = makeTrack(
    id: newUuid(),
    kind: kind,
    name: uniqueTrackName(tracks, switch (role) {
      'screen' => 'Screen',
      'camera' => 'Camera',
      'audio' => 'Microphone',
      _ => 'Video',
    }),
    suggestedRole: role,
    frame: role == 'screen' || role == 'camera'
        ? recordedFrame(role, asset, layout)
        : null,
  );
  final videos = tracks.where((t) => t['kind'] == 'video').length;
  tracks.insert(
    role == 'screen' ? videos : newTrackIndex(tracks, kind),
    track,
  );
  return track;
}

/// The clips of [next] as they were on [before]'s canvas, so that a clip changed
/// only by a new canvas size compares equal to the original.
List<Json> clipsIgnoringCanvasSize(Json before, Json next) {
  final scaled = clone(before);
  updateCanvas(scaled, (layout) {
    layout['width'] = next['layout']['width'];
    layout['height'] = next['layout']['height'];
  });
  final originals = {for (final c in clipsOf(before)) c['id']: c};
  final expected = {for (final c in clipsOf(scaled)) c['id']: jsonEncode(c)};
  return [
    for (final c in clipsOf(next))
      expected[c['id']] == jsonEncode(c) ? originals[c['id']]! : c,
  ];
}

/// Applies a layout preset to an edit map, the same way for the editor and MCP.
/// Locked tracks keep their frames and clips, and hidden clips stay hidden.
void applyPresetToEdit(
  Json edit,
  Json preset, {
  bool resetFrames = false,
  bool changeCanvas = false,
}) {
  // Projects without tracks still draw from the layout itself.
  if (!edit.containsKey('tracks')) {
    replaceLayout(edit, preset);
    return;
  }
  final before = clone(edit);
  applyPresetTemplate(
    edit,
    preset,
    newId: newUuid,
    resetFrames: resetFrames,
    changeCanvas: changeCanvas,
  );
  // What must survive, scaled to the canvas the preset left behind.
  updateCanvas(before, (layout) {
    layout['width'] = edit['layout']['width'];
    layout['height'] = edit['layout']['height'];
  });
  final oldTracks = tracksOf(before);
  final next = tracksOf(edit);
  for (final old in oldTracks) {
    if (old['locked'] != true || trackById(next, old['id']) != null) continue;
    // An empty timeline takes the preset's tracks, but not in place of a locked one.
    next.insert(newTrackIndex(next, old['kind'] as String), old);
  }
  edit['tracks'] = next;
  for (final track in next) {
    final old = trackById(oldTracks, track['id']);
    if (old?['locked'] != true) continue;
    track['locked'] = true;
    track['frame'] = old!['frame'];
  }
  if (!resetFrames) return;
  final oldClips = {for (final c in clipsOf(before)) c['id']: c};
  for (final clip in edit['clips'] as List? ?? const []) {
    final old = oldClips[clip['id']]!;
    if (trackById(oldTracks, clip['trackId'])?['locked'] == true) {
      clip['layerOverride'] = old['layerOverride'];
      clip['fitMode'] = old['fitMode'];
    } else if (clip['layerOverride'] == null &&
        old['layerOverride']?['visible'] == false) {
      clip['layerOverride'] = {
        ...resolveClipFrame(clip as Json, tracksOf(edit), edit['layout']),
        'visible': false,
      };
    }
  }
}

/// Applies a layout patch. Clips draw from their track's frame, so a screen or
/// webcam change also goes to the first track holding that kind of picture.
void _patchEditLayout(Json state, Json changes) {
  updateCanvas(state, (layout) => patchLayout(layout, changes));
  final tracks = tracksOf(state);
  final clips = clipsOf(state);
  final layout = state['layout'] as Json;
  for (final (key, role) in [('screen', 'screen'), ('webcam', 'camera')]) {
    if (changes[key] == null) continue;
    final track = trackForRole(tracks, clips, role);
    if (track == null) {
      final locked = trackForRole(
        [for (final t in tracks) {...t, 'locked': false}],
        clips,
        role,
      );
      if (locked != null) invalid('Track "${locked['name']}" is locked.');
      continue;
    }
    final draft = clone(layout);
    draft[role] = track['frame'] ?? fullCanvasFrame(layout);
    patchLayout(draft, {key: changes[key]});
    track['frame'] = draft[role];
  }
  if (tracks.isNotEmpty) state['tracks'] = tracks;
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
      _patchEditLayout(state, command['changes']);
    case 'set_background_color':
      patchLayout(layout, {
        'canvas': {'backgroundColor': command['color']},
      });
    case 'set_webcam_size':
    case 'set_webcam_shape':
    case 'align_webcam':
      _patchEditLayout(state, {
        'webcam': {
          for (final key in ['width', 'height', 'shape', 'alignment', 'margin'])
            if (command[key] != null) key: command[key],
        },
      });
    case 'reset_layout':
      if (clipsOf(state).isEmpty) {
        replaceLayout(state, builtins()[tutorial]!);
      } else {
        applyPresetToEdit(state, builtins()[tutorial]!, changeCanvas: true);
      }
    case 'apply_layout_preset':
      final preset = presets[command['name']];
      if (preset == null) invalid('Unknown layout preset');
      final error = presetError(preset);
      if (error != null) invalid(error);
      applyPresetToEdit(
        state,
        preset,
        resetFrames: command['resetFrames'] == true,
        changeCanvas: command['changeCanvas'] == true,
      );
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
