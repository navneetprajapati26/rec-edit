import 'dart:convert';
import 'dart:math';

import 'edit_model.dart';

// Timeline tracks (schema v3). The Swift and web engines follow the same rules;
// `test/fixtures/track_*.json` holds the cases all three must agree on.
//
// `tracks` is listed top to bottom. The first video track is the front of the
// picture. Position is the only stacking order.

const maxTracks = 50;
const defaultTrackHeight = 56;
const minTrackHeight = 32;
const maxTrackHeight = 160;
const trackKinds = {'video', 'audio'};

/// Which stream of an asset a clip reads. Moving a clip never changes it.
const sourceRoles = {'screen', 'camera', 'audio', 'video'};

List<Json> tracksOf(Json project) => [
  for (final t in project['tracks'] as List? ?? const [])
    if (t is Map) clone(Map<String, dynamic>.from(t)),
];

Json makeTrack({
  required String id,
  required String kind,
  required String name,
  String? suggestedRole,
  Json? frame,
}) => {
  'id': id,
  'kind': kind,
  'name': name,
  'suggestedRole': suggestedRole,
  'color': null,
  'locked': false,
  'hidden': false,
  'muted': false,
  'solo': false,
  'syncLock': true,
  'height': defaultTrackHeight,
  'frame': frame,
};

Json? trackById(List<Json> tracks, Object? id) {
  if (id is! String) return null;
  final key = id.toLowerCase();
  for (final t in tracks) {
    if ((t['id'] as String).toLowerCase() == key) return t;
  }
  return null;
}

bool isAudioClip(Json clip) => clip['sourceRole'] == 'audio';

/// `name`, or `name 2`, `name 3`… when it is already taken.
String uniqueTrackName(List<Json> tracks, String name) {
  final taken = {for (final t in tracks) t['name']};
  if (!taken.contains(name)) return name;
  var n = 2;
  while (taken.contains('$name $n')) {
    n++;
  }
  return '$name $n';
}

String? validateTracks(List<Json> tracks, List<Json> clips) {
  if (tracks.length > maxTracks) return 'Too many tracks (maximum $maxTracks).';
  final byId = <String, Json>{};
  var seenAudio = false;
  for (final t in tracks) {
    final id = t['id'];
    if (id is! String || !isUuid(id)) return 'Invalid track id: $id';
    if (byId.containsKey(id.toLowerCase())) return 'Duplicate track id: $id';
    final kind = t['kind'];
    if (!trackKinds.contains(kind)) return 'Invalid track kind: $kind';
    if (kind == 'audio') {
      seenAudio = true;
    } else if (seenAudio) {
      return 'Video tracks must be above audio tracks.';
    }
    final name = t['name'];
    if (name is! String ||
        name.trim().isEmpty ||
        utf8.encode(name).length > maxLabelBytes) {
      return 'Track name must be non-empty and at most $maxLabelBytes UTF-8 bytes.';
    }
    final role = t['suggestedRole'];
    if (role != null && !sourceRoles.contains(role)) {
      return 'Invalid track suggestedRole: $role';
    }
    final color = t['color'];
    if (color != null && (color is! String || !isValidHexColor(color))) {
      return 'Invalid track color hex: $color';
    }
    for (final flag in ['locked', 'hidden', 'muted', 'solo', 'syncLock']) {
      if (t[flag] is! bool) return 'Track $flag must be a boolean.';
    }
    final height = t['height'];
    if (height is! num || height < minTrackHeight || height > maxTrackHeight) {
      return 'Track height must be between $minTrackHeight and $maxTrackHeight.';
    }
    final frame = t['frame'];
    if (frame != null && (kind != 'video' || !isValidLayerStyle(frame))) {
      return 'Invalid track frame for "$name".';
    }
    byId[id.toLowerCase()] = t;
  }
  for (final clip in clips) {
    final trackId = clip['trackId'];
    final track = trackId is String ? byId[trackId.toLowerCase()] : null;
    if (track == null) {
      return 'Clip "${clip['id']}" references missing track "$trackId".';
    }
    if (!sourceRoles.contains(clip['sourceRole'])) {
      return 'Invalid clip sourceRole: ${clip['sourceRole']}';
    }
    if (isAudioClip(clip) != (track['kind'] == 'audio')) {
      return 'Clip "${clip['id']}" does not match track kind "${track['kind']}".';
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// Rendering rules
// ---------------------------------------------------------------------------

Json fullCanvasFrame(Json layout) => {
  ...layer(
    0,
    0,
    ((layout['width'] as num?) ?? 1920).toDouble(),
    ((layout['height'] as num?) ?? 1080).toDouble(),
  ),
  'radius': 0.0,
};

/// A clip's own frame, else its track's, else the full canvas. Inherited frames
/// take their fill from the clip's `fitMode`.
Json resolveClipFrame(Json clip, List<Json> tracks, Json layout) {
  final own = clip['layerOverride'];
  if (own is Map) return clone(Map<String, dynamic>.from(own));
  final inherited = trackById(tracks, clip['trackId'])?['frame'];
  final style = inherited is Map
      ? clone(Map<String, dynamic>.from(inherited))
      : fullCanvasFrame(layout);
  style['fill'] = clip['fitMode'] == 'fill';
  return style;
}

bool _isAt(Json clip, int ms) =>
    ms >= (clip['timelineStartMs'] as num) &&
    ms < (clip['timelineEndMs'] as num);

/// Clips that make the picture at [ms], back to front.
List<Json> pictureClipsAt(List<Json> tracks, List<Json> clips, int ms) {
  final video = [
    for (final t in tracks)
      if (t['kind'] == 'video') t,
  ];
  final solo = video.any((t) => t['solo'] == true);
  return [
    for (final t in video.reversed)
      if (t['hidden'] != true && (!solo || t['solo'] == true))
        for (final c in clips)
          if ((c['trackId'] as String).toLowerCase() ==
                  (t['id'] as String).toLowerCase() &&
              _isAt(c, ms) &&
              !(c['layerOverride'] is Map &&
                  c['layerOverride']['visible'] == false) &&
              !(c['layerOverride'] == null &&
                  t['frame'] is Map &&
                  t['frame']['visible'] == false))
            c,
  ];
}

/// Clips allowed to make sound. Hiding a track does not silence it. While an
/// audio track is soloed, only soloed tracks of either kind are heard.
List<Json> audibleClips(List<Json> tracks, List<Json> clips) {
  final solo = tracks.any((t) => t['kind'] == 'audio' && t['solo'] == true);
  return [
    for (final c in clips)
      if (c['muted'] != true && ((c['volume'] as num?) ?? 0) > 0)
        if (trackById(tracks, c['trackId']) case final t?)
          if (t['muted'] != true && (!solo || t['solo'] == true)) c,
  ];
}

// ---------------------------------------------------------------------------
// v2 -> v3 migration
// ---------------------------------------------------------------------------

/// Back to front, the order v2 used on the Mac to break `zIndex` ties.
const _v2Lanes = ['main', 'screen', 'camera', 'overlay'];
const _v2Names = {
  'main': 'Main',
  'screen': 'Screen',
  'camera': 'Camera',
  'overlay': 'Overlay',
  'audio': 'Audio',
};

String _roleOfLane(String lane) =>
    lane == 'main' || lane == 'overlay' ? 'video' : lane;

int _int(Json clip, String key) => (clip[key] as num?)?.toInt() ?? 0;

/// Upgrades a v2 project map in place: builds tracks, replaces each clip's
/// `track`/`zIndex` with `trackId`/`sourceRole`, and keeps the picture the same.
/// Safe to call on v3, where it does nothing.
void migrateTracksToV3(Json project) {
  if (project['version'] == 3) return;
  final clips = clipsOf(project);
  final layout = Map<String, dynamic>.from(
    (project['edit'] as Map?)?['layout'] as Map? ?? builtins()[tutorial]!,
  );
  final tracks = migrateClipsToTracks(
    projectId: '${project['id'] ?? ''}',
    clips: clips,
    layout: layout,
  );
  project
    ..['version'] = 3
    ..['tracks'] = tracks
    ..['clips'] = clips;
}

/// Rewrites v2 [clips] in place and returns their tracks, top to bottom.
List<Json> migrateClipsToTracks({
  required String projectId,
  required List<Json> clips,
  required Json layout,
}) {
  int priority(Json c) => _v2Lanes.indexOf(c['track'] as String);
  final visual =
      [
        for (final c in clips)
          if (c['track'] != 'audio') c,
      ]..sort((a, b) {
        final z = _int(a, 'zIndex').compareTo(_int(b, 'zIndex'));
        if (z != 0) return z;
        final p = priority(a).compareTo(priority(b));
        return p != 0 ? p : (a['id'] as String).compareTo(b['id'] as String);
      });
  bool overlap(Json a, Json b) =>
      _int(a, 'timelineStartMs') < _int(b, 'timelineEndMs') &&
      _int(b, 'timelineStartMs') < _int(a, 'timelineEndMs');

  // Lanes that must sit above each lane, judged only where clips overlap.
  final lanes = [
    for (final lane in _v2Lanes)
      if (visual.any((c) => c['track'] == lane)) lane,
  ];
  final above = {for (final lane in lanes) lane: <String>{}};
  for (var i = 0; i < visual.length; i++) {
    for (var j = i + 1; j < visual.length; j++) {
      if (visual[i]['track'] != visual[j]['track'] &&
          overlap(visual[i], visual[j])) {
        above[visual[i]['track']]!.add(visual[j]['track'] as String);
      }
    }
  }
  // Back to front: take the first lane nothing remaining must sit under.
  final order = <String>[];
  final left = [...lanes];
  while (left.isNotEmpty) {
    final next = left.indexWhere(
      (lane) => !left.any((other) => above[other]!.contains(lane)),
    );
    if (next < 0) break;
    order.add(left.removeAt(next));
  }

  // Groups of clips, back to front. One per lane when that keeps the picture;
  // otherwise a lane is split wherever another lane passes through it.
  final stack = <(String lane, List<Json> clips)>[];
  if (left.isEmpty) {
    for (final lane in order) {
      stack.add((
        lane,
        [
          for (final c in visual)
            if (c['track'] == lane) c,
        ],
      ));
    }
  } else {
    for (final c in visual) {
      var from = 0;
      for (var i = 0; i < stack.length; i++) {
        if (stack[i].$2.any((other) => overlap(other, c))) from = i + 1;
      }
      var at = from;
      while (at < stack.length && stack[at].$1 != c['track']) {
        at++;
      }
      if (at == stack.length) stack.add((c['track'] as String, <Json>[]));
      stack[at].$2.add(c);
    }
  }
  final audio = [
    for (final c in clips)
      if (c['track'] == 'audio') c,
  ];

  final tracks = <Json>[];
  final counts = <String, int>{};
  void build(String lane, List<Json> members) {
    final n = counts[lane] = (counts[lane] ?? 0) + 1;
    final id = deterministicUuid('$projectId:track:$lane:$n');
    final frame = lane == 'audio'
        ? null
        : _liftFrame(members, _v2LaneFrame(lane, layout), layout);
    for (final c in members) {
      c
        ..remove('track')
        ..remove('zIndex')
        ..['trackId'] = id
        ..['sourceRole'] = _roleOfLane(lane);
    }
    tracks.add(
      makeTrack(
        id: id,
        kind: lane == 'audio' ? 'audio' : 'video',
        name: n == 1 ? _v2Names[lane]! : '${_v2Names[lane]} $n',
        suggestedRole: _roleOfLane(lane),
        frame: frame,
      ),
    );
  }

  for (final (lane, members) in stack.reversed) {
    build(lane, members);
  }
  if (audio.isNotEmpty) build('audio', audio);
  return tracks;
}

/// The frame v2 gave a clip without its own, or null for the full canvas.
Json? _v2LaneFrame(String lane, Json layout) {
  final source = switch (lane) {
    'screen' => layout['screen'],
    'camera' => layout['camera'],
    'overlay' when (layout['screen'] as Map?)?['visible'] == true =>
      layout['screen'],
    _ => null,
  };
  if (source is! Map) return null;
  return clone(Map<String, dynamic>.from(source))..['visible'] = true;
}

/// Gives the track the frame most of its clips use, so that a preset can move
/// them together. Clips that differ keep their own; the picture is unchanged.
Json? _liftFrame(List<Json> members, Json? laneFrame, Json layout) {
  String key(Json frame) => jsonEncode(_normalized(frame));
  final frames = <String, Json?>{};
  final uses = <String, int>{};
  final keys = <String?>[];
  final ordered = [...members]
    ..sort((a, b) {
      final s = _int(
        a,
        'timelineStartMs',
      ).compareTo(_int(b, 'timelineStartMs'));
      return s != 0 ? s : (a['id'] as String).compareTo(b['id'] as String);
    });
  for (final c in ordered) {
    final own = c['layerOverride'];
    final Json? frame = own is Map ? Map<String, dynamic>.from(own) : laneFrame;
    // Only a frame that inheriting would reproduce exactly can be lifted.
    if (own is Map &&
        (own['visible'] == false ||
            (own['fill'] == true) != (c['fitMode'] == 'fill'))) {
      keys.add(null);
      continue;
    }
    final k = frame == null ? '' : key(frame);
    frames.putIfAbsent(k, () => frame);
    uses[k] = (uses[k] ?? 0) + 1;
    keys.add(k);
  }
  if (uses.isEmpty) return laneFrame;
  final best = uses.values.reduce(max);
  final winner = uses.keys.firstWhere((k) => uses[k] == best);
  for (final (i, c) in ordered.indexed) {
    if (keys[i] == winner) {
      c['layerOverride'] = null;
    } else if (c['layerOverride'] == null) {
      c['layerOverride'] = {
        ...clone(laneFrame ?? fullCanvasFrame(layout)),
        'fill': c['fitMode'] == 'fill',
      };
    }
  }
  final frame = frames[winner];
  if (frame == null) return null;
  // Rendering ignores this fill; clips added to the track start with it.
  final first = ordered[keys.indexOf(winner)];
  return _normalized(frame)..['fill'] = first['fitMode'] == 'fill';
}

/// Every style field with its default, so equal frames compare equal. `fill` is
/// left false because an inherited fill comes from the clip.
Json _normalized(Json f) {
  double number(String key, double fallback) =>
      ((f[key] as num?) ?? fallback).toDouble();
  return {
    'x': number('x', 0),
    'y': number('y', 0),
    'width': number('width', 1),
    'height': number('height', 1),
    'radius': number('radius', 32),
    'border': number('border', 0),
    'borderColor': f['borderColor'] ?? 'FFFFFF',
    'matte': f['matte'] ?? '0D1721',
    'padding': number('padding', 0),
    'fill': false,
    'mirror': f['mirror'] ?? false,
    'visible': f['visible'] ?? true,
    'locked': f['locked'] ?? true,
    'shape': f['shape'] ?? 'rounded',
    if (f['opacity'] != null) 'opacity': number('opacity', 1),
    if (f['crop'] is List)
      'crop': [for (final v in f['crop'] as List) (v as num).toDouble()],
  };
}

// ---------------------------------------------------------------------------
// Track commands. Each works on lists taken from an edit map.
// ---------------------------------------------------------------------------

/// Index at which a new track belongs: video on top, audio at the bottom.
int newTrackIndex(List<Json> tracks, String kind) =>
    kind == 'video' ? 0 : tracks.length;

/// Moves a track to [index], clamped to the part of the list for its kind.
void moveTrack(List<Json> tracks, String id, int index) {
  final from = tracks.indexWhere((t) => t['id'] == id);
  if (from < 0) return;
  final track = tracks.removeAt(from);
  final videos = tracks.where((t) => t['kind'] == 'video').length;
  final to = track['kind'] == 'video'
      ? index.clamp(0, videos)
      : index.clamp(videos, tracks.length);
  tracks.insert(to, track);
}

/// The track for a clip reading [role] when the user has not chosen one, or null
/// when a new track is needed. Locked tracks are never chosen.
Json? trackForRole(List<Json> tracks, List<Json> clips, String role) {
  final kind = role == 'audio' ? 'audio' : 'video';
  final open = [
    for (final t in tracks)
      if (t['kind'] == kind && t['locked'] != true) t,
  ];
  for (final t in open) {
    if (t['suggestedRole'] == role) return t;
  }
  for (final t in open) {
    if (clips.any((c) => c['trackId'] == t['id'] && c['sourceRole'] == role)) {
      return t;
    }
  }
  return role == 'audio' ? open.firstOrNull : null;
}

// ---------------------------------------------------------------------------
// Layout presets as templates
// ---------------------------------------------------------------------------

const _roleNames = {'screen': 'Screen', 'camera': 'Camera'};

/// A preset's slots, top to bottom. Presets saved before slots existed hold one
/// `screen` and one `camera` frame; each visible one becomes a slot.
List<Json> slotsOf(Json preset) {
  final slots = preset['slots'];
  if (slots is List) {
    return [
      for (final s in slots)
        if (s is Map) clone(Map<String, dynamic>.from(s)),
    ];
  }
  return [
    for (final role in ['camera', 'screen'])
      if (preset[role] is Map && preset[role]['visible'] != false)
        {
          'name': _roleNames[role],
          'kind': 'video',
          'suggestedRole': role,
          'frame': clone(Map<String, dynamic>.from(preset[role] as Map)),
        },
    {
      'name': 'Microphone',
      'kind': 'audio',
      'suggestedRole': 'audio',
      'frame': null,
    },
  ];
}

/// A clip with its own frame draws with that frame's `fill`, so it must follow
/// a change of `fitMode`.
void syncFrameFill(Json clip) {
  if (clip['layerOverride'] case final Map frame) {
    clip['layerOverride'] = {
      ...Map<String, dynamic>.from(frame),
      'fill': clip['fitMode'] == 'fill',
    };
  }
}

/// The current canvas and tracks as a reusable preset. Holds no media.
Json presetFromEdit(Json edit) => {
  ...clone(Map<String, dynamic>.from(edit['layout'] as Map)),
  'slots': [
    for (final t in tracksOf(edit))
      {
        'name': t['name'],
        'kind': t['kind'],
        'suggestedRole': t['suggestedRole'],
        'frame': t['kind'] == 'video'
            ? t['frame'] ?? fullCanvasFrame(edit['layout'] as Json)
            : null,
      },
  ],
};

/// Sets up tracks and frames from [preset]. Never deletes, moves, trims or
/// restacks a clip. Without clips the preset's tracks replace the current ones.
///
/// Clips with their own frame keep it unless [resetFrames]. The canvas keeps its
/// size once there are clips, unless [changeCanvas].
void applyPresetTemplate(
  Json edit,
  Json preset, {
  required String Function() newId,
  bool resetFrames = false,
  bool changeCanvas = false,
}) {
  final template = clone(preset);
  final slots = slotsOf(template);
  template.remove('slots');
  final clips = [for (final c in edit['clips'] as List? ?? const []) c as Json];
  final fromWidth = template['width'] as num;
  final fromHeight = template['height'] as num;
  if (clips.isEmpty || changeCanvas) replaceLayout(edit, template);
  final layout = edit['layout'] as Json;
  for (final slot in slots) {
    if (slot['frame'] is Map) {
      resizeFrame(
        slot['frame'] as Json,
        fromWidth,
        fromHeight,
        layout['width'] as num,
        layout['height'] as num,
      );
    }
  }

  final tracks = tracksOf(edit);
  final free = [...tracks];
  final matched = List<Json?>.filled(slots.length, null);
  void match(bool Function(Json slot, Json track) test) {
    for (final (i, slot) in slots.indexed) {
      if (matched[i] != null) continue;
      final at = free.indexWhere(
        (t) => t['kind'] == slot['kind'] && test(slot, t),
      );
      if (at >= 0) matched[i] = free.removeAt(at);
    }
  }

  bool open(Object? role) => role == null || role == 'video';
  match(
    (s, t) =>
        !open(s['suggestedRole']) && t['suggestedRole'] == s['suggestedRole'],
  );
  match(
    (s, t) =>
        !open(s['suggestedRole']) &&
        clips.any(
          (c) =>
              c['trackId'] == t['id'] && c['sourceRole'] == s['suggestedRole'],
        ),
  );
  match((s, t) => open(s['suggestedRole']) && open(t['suggestedRole']));

  Json fresh(Json slot, List<Json> among) => makeTrack(
    id: newId(),
    kind: slot['kind'] as String,
    name: uniqueTrackName(among, '${slot['name']}'),
    suggestedRole: slot['suggestedRole'] as String?,
    frame: slot['frame'] as Json?,
  );

  if (clips.isEmpty) {
    final next = <Json>[];
    for (final (i, slot) in slots.indexed) {
      final track = fresh(slot, next);
      if (matched[i] case final old?) track['id'] = old['id'];
      next.add(track);
    }
    edit['tracks'] = next;
    return;
  }

  Object? previous;
  for (final (i, slot) in slots.indexed) {
    var track = matched[i];
    if (track != null) {
      if (slot['frame'] != null) track['frame'] = slot['frame'];
    } else {
      track = fresh(slot, tracks);
      final after = tracks.indexWhere((t) => t['id'] == previous);
      tracks.insert(
        after < 0 ? newTrackIndex(tracks, track['kind'] as String) : after + 1,
        track,
      );
      // Keeps video above audio whatever the slot order was.
      moveTrack(tracks, track['id'] as String, tracks.indexOf(track));
    }
    previous = track['id'];
    if (resetFrames && slot['frame'] != null) {
      for (final c in clips) {
        if (c['trackId'] != track['id']) continue;
        c['layerOverride'] = null;
        c['fitMode'] = slot['frame']['fill'] == true ? 'fill' : 'fit';
      }
    }
  }
  edit['tracks'] = tracks;
}
