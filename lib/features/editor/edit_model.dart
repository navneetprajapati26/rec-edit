import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'track_model.dart';

typedef Json = Map<String, dynamic>;

/// A deep, changeable copy, the same as a JSON round trip but without the text.
Json clone(Json value) => _copyJson(value) as Json;

Object? _copyJson(Object? value) => switch (value) {
  null || String() || bool() || int() => value,
  double() when value.isFinite => value,
  Map() => <String, dynamic>{
    for (final MapEntry(:key, :value) in value.entries)
      key as String: _copyJson(value),
  },
  List() => <dynamic>[for (final item in value) _copyJson(item)],
  // Anything else is converted or refused exactly as JSON does.
  _ => jsonDecode(jsonEncode(value)),
};

Object? _frozenCopy(Object? value) => switch (value) {
  Map() => UnmodifiableMapView<String, dynamic>({
    for (final MapEntry(:key, :value) in value.entries)
      key as String: _frozenCopy(value),
  }),
  List() => List<dynamic>.unmodifiable([
    for (final item in value) _frozenCopy(item),
  ]),
  _ => _copyJson(value),
};

/// Changeable copies of [items], such as the read-only lists of the editor.
List<Json> copyItems(List<Json> items) => [
  for (final item in items) clone(item),
];

/// A read-only copy of one list of an edit (clips, tracks, ...), made again only
/// when the edit holds another list object. Edits must therefore replace such a
/// list and never change it in place.
class ItemCache {
  Object? _source;
  List<Json> _items = const [];
  Map<String, Json>? _byId;

  List<Json> read(Object? source) {
    if (source is! List) return const [];
    // A command may put the read-only list itself into the next edit.
    if (identical(source, _source) || identical(source, _items)) return _items;
    _items = List.unmodifiable([
      for (final item in source)
        if (item is Map) _frozenCopy(item) as Json,
    ]);
    _source = source;
    _byId = null;
    return _items;
  }

  /// The first item of [source] with this id, ignoring case.
  Json? find(Object? source, String id) {
    final items = read(source);
    if (items.isEmpty) return null;
    var byId = _byId;
    if (byId == null) {
      byId = _byId = {};
      for (final item in items) {
        if (item['id'] case final String key) {
          byId.putIfAbsent(key.toLowerCase(), () => item);
        }
      }
    }
    return byId[id.toLowerCase()];
  }
}

String timestamp(int ms, {bool precise = false}) {
  String two(int v) => v.toString().padLeft(2, '0');
  final seconds = ms ~/ 1000;
  return '${two(seconds ~/ 3600)}:${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}${precise ? '.${(ms % 1000).toString().padLeft(3, '0')}' : ''}';
}

// Derive each boundary from its absolute frame number to avoid cumulative rounding.
class FrameGrid {
  FrameGrid(num? rate) : fps = rate != null && rate > 0 ? rate.toDouble() : 30;
  final double fps;
  int index(int ms) => (ms * fps / 1000).round();
  int time(int frame) => (frame * 1000 / fps).round();
  int snap(int ms, int duration) =>
      ms >= duration ? duration : time(index(ms)).clamp(0, duration);
}

class Timeline {
  Timeline(List<dynamic> source)
    : ranges = [for (final pair in source) List<int>.from(pair)];
  final List<List<int>> ranges;
  int get duration => ranges.fold(0, (sum, r) => sum + r[1] - r[0]);

  int sourceAt(int time) {
    var offset = time.clamp(0, duration);
    for (final r in ranges) {
      final length = r[1] - r[0];
      if (offset < length) return r[0] + offset;
      offset -= length;
    }
    return ranges.last[1];
  }

  int? editedAt(int source) {
    var cursor = 0;
    for (final r in ranges) {
      if (source >= r[0] && source < r[1]) return cursor + source - r[0];
      cursor += r[1] - r[0];
    }
    return source == ranges.last[1] ? cursor : null;
  }

  List<List<int>> slice(int start, int end) {
    var cursor = 0;
    final result = <List<int>>[];
    for (final r in ranges) {
      final length = r[1] - r[0];
      final a = max(start - cursor, 0);
      final b = min(end - cursor, length);
      if (b > a) result.add([r[0] + a, r[0] + b]);
      cursor += length;
    }
    return result;
  }

  List<List<int>> remove(int start, int end) {
    if (start < 0 ||
        start >= end ||
        end > duration ||
        duration <= end - start) {
      return ranges;
    }
    return [...slice(0, start), ...slice(end, duration)];
  }

  List<List<int>> split(int time) {
    if (time <= 0 || time >= duration) return ranges;
    return [...slice(0, time), ...slice(time, duration)];
  }
}

class EditHistory {
  EditHistory(this.value);
  Json value;
  final undoStack = <Json>[];
  final redoStack = <Json>[];
  Json? _before;
  bool get grouping => _before != null;
  void begin() => _before ??= value;
  void end() {
    final old = _before;
    _before = null;
    if (old != null && jsonEncode(old) != jsonEncode(value)) _remember(old);
  }

  void _remember(Json old) {
    undoStack.add(old);
    if (undoStack.length > 80) undoStack.removeAt(0);
    redoStack.clear();
  }

  void change(void Function(Json) mutate) {
    final next = clone(value);
    mutate(next);
    if (jsonEncode(next) == jsonEncode(value)) return;
    if (_before == null) _remember(value);
    value = next;
  }

  void applyPreset(Json layout) =>
      change((edit) => replaceLayout(edit, layout));
  void undo() {
    end();
    if (undoStack.isEmpty) return;
    redoStack.add(value);
    value = undoStack.removeLast();
  }

  void redo() {
    end();
    if (redoStack.isEmpty) return;
    undoStack.add(value);
    value = redoStack.removeLast();
  }
}

Json layer(
  double x,
  double y,
  double width,
  double height, {
  bool fill = false,
}) => {
  'x': x,
  'y': y,
  'width': width,
  'height': height,
  'fill': fill,
  'radius': 32.0,
  'shape': 'rounded',
  'visible': true,
  'mirror': false,
  'locked': true,
  'matte': '0D1721',
  'border': 0.0,
  'borderColor': 'FFFFFF',
  'padding': 0.0,
};
bool isCameraOnlyProject(Json project) =>
    project['recordingMode'] == 'camera_only';

final _visualUuidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

bool isUuid(String value) => _visualUuidPattern.hasMatch(value);

final _visualRelativePathPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.(mp4|mov|m4v)$',
  caseSensitive: false,
);

const _maxVisualClips = 200;
const _maxVisualLabelBytes = 500;
const _maxVisualPromptBytes = 8000;
const _maxVisualTranscriptRefBytes = 512;
const _validVisualFitModes = {'fit', 'fill'};
const _validVisualOrigins = {'ai_generated', 'imported'};

List<Json> visualClipsOf(Json edit) {
  final raw = edit['visualClips'];
  if (raw is! List) return [];
  return [
    for (final item in raw)
      if (item is Map) clone(Map<String, dynamic>.from(item)),
  ];
}

bool isValidVisualRelativePath(String path) {
  if (path.contains('..') || path.contains('\\')) return false;
  final segments = path.split('/');
  if (segments.length != 3) return false;
  return segments[0] == 'Media' &&
      segments[1] == 'Visuals' &&
      _visualRelativePathPattern.hasMatch(segments[2]);
}

void sortVisualClips(List<Json> clips) {
  clips.sort((a, b) {
    final startCmp = (a['timelineStartMs'] as int).compareTo(
      b['timelineStartMs'] as int,
    );
    if (startCmp != 0) return startCmp;
    return (a['timelineEndMs'] as int).compareTo(b['timelineEndMs'] as int);
  });
}

String? validateVisualClips(List<Json> clips, int projectDuration) {
  if (clips.isEmpty) return null;
  if (projectDuration < 0) return 'Project duration must be non-negative.';
  if (clips.length > _maxVisualClips) {
    return 'Too many visual clips (maximum $_maxVisualClips).';
  }
  final ids = <String>{};
  for (final clip in clips) {
    final id = clip['id'];
    if (id is! String || !_visualUuidPattern.hasMatch(id)) {
      return 'Invalid visual clip id: $id';
    }
    if (!ids.add(id.toLowerCase())) {
      return 'Duplicate visual clip id: $id';
    }
    final label = clip['label'];
    if (label is! String ||
        label.isEmpty ||
        utf8.encode(label).length > _maxVisualLabelBytes) {
      return 'Visual clip label must be non-empty and at most $_maxVisualLabelBytes UTF-8 bytes.';
    }
    final path = clip['relativeMediaPath'];
    if (path is! String || !isValidVisualRelativePath(path)) {
      return 'Invalid visual clip path: $path';
    }
    final filename = path.split('/').last;
    final stem = filename.substring(0, filename.lastIndexOf('.'));
    if (stem.toLowerCase() != id.toLowerCase()) {
      return 'Visual clip path filename stem must match id: $id';
    }
    final prompt = clip['prompt'];
    if (prompt != null &&
        (prompt is! String ||
            utf8.encode(prompt).length > _maxVisualPromptBytes)) {
      return 'Visual clip prompt must be at most $_maxVisualPromptBytes UTF-8 bytes.';
    }
    final transcriptRef = clip['transcriptRef'];
    if (transcriptRef != null &&
        (transcriptRef is! String ||
            utf8.encode(transcriptRef).length > _maxVisualTranscriptRefBytes)) {
      return 'Visual clip transcriptRef must be at most $_maxVisualTranscriptRefBytes UTF-8 bytes.';
    }
    final origin = clip['origin'];
    if (origin is! String || !_validVisualOrigins.contains(origin)) {
      return 'Invalid visual clip origin: $origin';
    }
    final fitMode = clip['fitMode'];
    if (fitMode is! String || !_validVisualFitModes.contains(fitMode)) {
      return 'Invalid visual clip fitMode: $fitMode';
    }
    final volume = clip['volume'];
    if (volume is! num || !volume.isFinite || volume < 0 || volume > 1) {
      return 'Visual clip volume must be between 0 and 1.';
    }
    final sourceStart = clip['sourceStartMs'];
    final sourceEnd = clip['sourceEndMs'];
    final mediaDuration = clip['mediaDurationMs'];
    if (sourceStart is! int ||
        sourceEnd is! int ||
        mediaDuration is! int ||
        sourceStart < 0 ||
        sourceStart >= sourceEnd ||
        sourceEnd > mediaDuration) {
      return 'Invalid visual clip source range for "$id".';
    }
    final timelineStart = clip['timelineStartMs'];
    final timelineEnd = clip['timelineEndMs'];
    if (timelineStart is! int ||
        timelineEnd is! int ||
        timelineStart < 0 ||
        timelineStart >= timelineEnd ||
        timelineEnd > projectDuration) {
      return 'Visual clip "$id" timeline range exceeds project bounds.';
    }
    if ((timelineEnd - timelineStart) > (sourceEnd - sourceStart)) {
      return 'Visual clip "$id" timeline duration exceeds source duration.';
    }
  }
  final ordered = List<Json>.from(clips);
  sortVisualClips(ordered);
  for (var i = 1; i < ordered.length; i++) {
    final prevEnd = ordered[i - 1]['timelineEndMs'] as int;
    final currStart = ordered[i]['timelineStartMs'] as int;
    if (prevEnd > currStart) {
      return 'Visual clips "${ordered[i - 1]['id']}" and "${ordered[i]['id']}" overlap.';
    }
  }
  return null;
}

List<Json> visualClipsOverlappingEditedRange(
  List<Json> clips,
  Timeline timeline,
) {
  if (clips.isEmpty || timeline.ranges.isEmpty) return [];
  final ordered = [for (final clip in clips) clone(clip)];
  sortVisualClips(ordered);
  final result = <Json>[];
  var cursor = 0;
  for (final range in timeline.ranges) {
    final rangeStart = range[0];
    final rangeEnd = range[1];
    final rangeLen = rangeEnd - rangeStart;
    if (rangeLen <= 0) continue;
    for (final clip in ordered) {
      final clipStart = clip['timelineStartMs'] as int;
      final clipEnd = clip['timelineEndMs'] as int;
      final segStart = max(clipStart, rangeStart);
      final segEnd = min(clipEnd, rangeEnd);
      if (segEnd > segStart) {
        final mapped = clone(clip);
        mapped['segmentSourceStartMs'] = segStart;
        mapped['segmentSourceEndMs'] = segEnd;
        mapped['editedStartMs'] = cursor + (segStart - rangeStart);
        mapped['editedEndMs'] = cursor + (segEnd - rangeStart);
        result.add(mapped);
      }
    }
    cursor += rangeLen;
  }
  return result;
}

int nextVisualClipStartMs(
  List<Json> clips,
  int preferredStartMs,
  int clipDurationMs,
  int projectDuration,
) {
  if (clipDurationMs <= 0 || projectDuration < clipDurationMs) return -1;
  final occupied = <(int, int)>[];
  for (final clip in clips) {
    final start = (clip['timelineStartMs'] as int).clamp(0, projectDuration);
    final end = (clip['timelineEndMs'] as int).clamp(0, projectDuration);
    if (end > start) occupied.add((start, end));
  }
  occupied.sort((a, b) {
    final cmp = a.$1.compareTo(b.$1);
    return cmp != 0 ? cmp : a.$2.compareTo(b.$2);
  });
  final merged = <(int, int)>[];
  for (final interval in occupied) {
    if (merged.isEmpty || interval.$1 > merged.last.$2) {
      merged.add(interval);
    } else if (interval.$2 > merged.last.$2) {
      merged[merged.length - 1] = (merged.last.$1, interval.$2);
    }
  }
  final gaps = <(int, int)>[];
  var cursor = 0;
  for (final interval in merged) {
    if (interval.$1 > cursor) gaps.add((cursor, interval.$1));
    cursor = max(cursor, interval.$2);
  }
  if (projectDuration > cursor) gaps.add((cursor, projectDuration));

  final preferred = preferredStartMs.clamp(0, projectDuration - clipDurationMs);
  for (final gap in gaps) {
    final candidate = max(gap.$1, preferred);
    if (candidate + clipDurationMs <= gap.$2) return candidate;
  }
  for (final gap in gaps) {
    if (gap.$1 >= preferred && gap.$2 - gap.$1 >= clipDurationMs) {
      return gap.$1;
    }
  }
  for (final gap in gaps) {
    if (gap.$2 - gap.$1 >= clipDurationMs) return gap.$1;
  }
  return -1;
}

const tutorial = 'YouTube Tutorial';
Map<String, Json> builtins() {
  final base = <String, dynamic>{
    'width': 1920.0,
    'height': 1080.0,
    'color': '0D1721',
    'screen': layer(6, 8, 1632, 1064),
    'camera': layer(1646, 810, 262, 262, fill: true),
  };
  final full = clone(base);
  full['screen'] = layer(0, 0, 1920, 1080)..['radius'] = 0;
  full['camera'] = layer(1590, 750, 300, 300, fill: true);
  final circle = clone(full);
  circle['camera']['shape'] = 'circle';
  final screen = clone(full);
  screen['camera']['visible'] = false;
  final camera = clone(full);
  camera['screen']['visible'] = false;
  camera['camera'] = layer(0, 0, 1920, 1080, fill: true)..['radius'] = 0;
  // Side-by-side 16:9 layout leaving a large primary visual slot for AI visuals.
  final cameraVisualSlot = <String, dynamic>{
    'width': 1920.0,
    'height': 1080.0,
    'color': '0D1721',
    'screen': layer(24, 24, 1380, 1032)..['radius'] = 32.0,
    'camera': layer(1424, 24, 472, 1032, fill: true)..['radius'] = 32.0,
  };
  // 9:16 vertical short-form layout (Reels / Shorts / TikTok) with stacked
  // screen recording frame on top and webcam frame below (no overlap).
  final reels = <String, dynamic>{
    'width': 1080.0,
    'height': 1920.0,
    'color': '0D1721',
    'screen': layer(24, 40, 1032, 1180)..['radius'] = 36.0,
    'camera': layer(24, 1244, 1032, 616, fill: true)..['radius'] = 36.0,
  };
  final portrait45 = <String, dynamic>{
    'width': 1080.0,
    'height': 1350.0,
    'color': '0D1721',
    'screen': layer(24, 24, 1032, 820)..['radius'] = 32.0,
    'camera': layer(24, 868, 1032, 458, fill: true)..['radius'] = 32.0,
  };
  final square = <String, dynamic>{
    'width': 1080.0,
    'height': 1080.0,
    'color': '0D1721',
    'screen': layer(24, 24, 1032, 680)..['radius'] = 32.0,
    'camera': layer(24, 728, 1032, 328, fill: true)..['radius'] = 32.0,
  };
  return {
    tutorial: base,
    'Full Screen with Webcam Overlay': full,
    'Screen Only': screen,
    'Webcam Only': camera,
    'Circular Webcam Overlay': circle,
    'Camera + Visual Slot (AI)': cameraVisualSlot,
    'Mobile Reels / Shorts (9:16)': reels,
    'Portrait Post (4:5)': portrait45,
    'Square Post (1:1)': square,
  };
}

void resizeCanvas(Json layout, double width, double height) {
  for (final key in ['screen', 'camera']) {
    resizeFrame(layout[key] as Json, layout['width'], layout['height'], width, height);
  }
  layout['width'] = width;
  layout['height'] = height;
}

void resizeFrame(Json frame, num oldWidth, num oldHeight, num width, num height) {
  final scales = {
    for (final field in ['x', 'width']) field: width / oldWidth,
    for (final field in ['y', 'height']) field: height / oldHeight,
    for (final field in ['padding', 'radius', 'border'])
      field: min(width, height) / min(oldWidth, oldHeight),
  };
  for (final MapEntry(key: field, value: scale) in scales.entries) {
    frame[field] = ((frame[field] as num?) ?? 0) * scale;
  }
  if (frame['shape'] == 'circle') {
    frame['width'] = frame['height'] = min(
      frame['width'] as num,
      frame['height'] as num,
    );
  }
}

/// Changes an edit's canvas layout. Clips and tracks keep their frames in canvas
/// pixels, so a new canvas size has to scale those frames as well.
void updateCanvas(Json edit, void Function(Json layout) change) {
  final num oldWidth = edit['layout']['width'], oldHeight = edit['layout']['height'];
  change(edit['layout'] as Json);
  final num width = edit['layout']['width'], height = edit['layout']['height'];
  if (width == oldWidth && height == oldHeight) return;
  for (final clip in edit['clips'] as List? ?? const []) {
    final frame = clip['layerOverride'];
    if (frame != null) {
      resizeFrame(frame as Json, oldWidth, oldHeight, width, height);
    }
  }
  for (final track in edit['tracks'] as List? ?? const []) {
    final frame = track['frame'];
    if (frame != null) {
      resizeFrame(frame as Json, oldWidth, oldHeight, width, height);
    }
  }
}

/// Replaces the whole layout, scaling per-clip frames to its canvas.
void replaceLayout(Json edit, Json layout) => updateCanvas(
  edit,
  (current) => current
    ..clear()
    ..addAll(clone(layout))
    // Slots describe a preset's tracks; they are never part of a layout.
    ..remove('slots'),
);

// ============================================================================
// Schema v3 (Multi-Clip Projects, Asset Pool, Tracks, Timeline Clips, Groups)
// ============================================================================

const validAssetKinds = {
  'screen_camera',
  'screen_only',
  'camera_only',
  'ai_video',
  'ai_placeholder',
  'imported_video',
  'image',
  'audio',
  'flattened_legacy',
  'script',
};

const validAssetOrigins = {
  'recorded',
  'ai_generated',
  'imported',
  'placeholder',
};

const validAssetTrackRoles = {'screen', 'camera', 'audio', 'video'};

/// Files that hold only sound.
const audioExtensions = {'m4a', 'mp3', 'wav', 'aif', 'aiff', 'caf'};

const _validAssetExtensions = {
  ...audioExtensions,
  'webm',
  'mp4',
  'mov',
  'm4v',
  'png',
  'jpg',
  'jpeg',
  'webp',
};
const _validCaptureModes = {'screen_camera', 'screen_only', 'camera_only'};

const maxAssets = 200;
const maxClips = 500;
const maxLabelBytes = 500;
const maxPromptBytes = 8000;
const maxRefBytes = 512;
const maxScriptBytes = 200000;
const maxGroupColorHex = 9; // Optional '#' + 8 hex digits (RRGGBBAA).

// Phase 11: Asset folders & YouTube project metadata bounds.
const maxAssetFolders = 100;
const maxFolderNameBytes = 128;
const maxDescriptionChars = 5000;
const maxDescriptionBytes = 10000;
const maxTagCount = 50;
const maxTagBytes = 100;
const maxTotalTagsChars = 500;

const _validThumbnailExtensions = {'png', 'jpg', 'jpeg', 'webp'};

final _groupColorHexPattern = RegExp(r'^#?[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$');

bool isValidHexColor(String value) =>
    value.length <= maxGroupColorHex && _groupColorHexPattern.hasMatch(value);

String _clampUtf8(String value, int maxBytes) {
  if (utf8.encode(value).length <= maxBytes) return value;
  final buf = StringBuffer();
  var count = 0;
  for (final rune in value.runes) {
    final char = String.fromCharCode(rune);
    final bytes = utf8.encode(char).length;
    if (count + bytes > maxBytes) break;
    buf.write(char);
    count += bytes;
  }
  final out = buf.toString();
  return out.isEmpty ? 'Recording' : out;
}

bool isValidAssetRelativePath(String path) {
  if (path.isEmpty ||
      path.startsWith('/') ||
      path.contains('..') ||
      path.contains('\\') ||
      !path.startsWith('Media/')) {
    return false;
  }
  final segments = path.split('/');
  if (segments.length < 2 || segments[0] != 'Media') return false;
  if (segments.any((s) => s.isEmpty)) return false;
  final filename = segments.last;
  final dot = filename.lastIndexOf('.');
  if (dot <= 0 || dot == filename.length - 1) return false;
  final ext = filename.substring(dot + 1).toLowerCase();
  return _validAssetExtensions.contains(ext);
}

/// Exact cross-language deterministic UUID matching Swift's `SchemaV2.deterministicUuid`.
/// Uses JS/Web-safe 32-bit FNV-1a lanes (no >53-bit float precision loss).
String deterministicUuid(String seed) {
  int fnv1a32(String input) {
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(input)) {
      hash ^= byte;
      // Exact mod-2^32 multiplication by 0x01000193 safe on 53-bit JS doubles.
      hash = ((hash * 0x0193) + ((hash & 0xFF) << 24)) & 0xFFFFFFFF;
    }
    return hash;
  }

  final lanes = [
    fnv1a32(seed),
    fnv1a32('1:$seed'),
    fnv1a32('2:$seed'),
    fnv1a32('3:$seed'),
  ];
  final bytes = <int>[];
  for (final lane in lanes) {
    bytes.add((lane >> 24) & 0xFF);
    bytes.add((lane >> 16) & 0xFF);
    bytes.add((lane >> 8) & 0xFF);
    bytes.add(lane & 0xFF);
  }
  bytes[6] = (bytes[6] & 0x0F) | 0x50;
  bytes[8] = (bytes[8] & 0x3F) | 0x80;

  String hexRange(int start, int end) => [
    for (var i = start; i < end; i++) bytes[i].toRadixString(16).padLeft(2, '0'),
  ].join();

  return '${hexRange(0, 4)}-${hexRange(4, 6)}-${hexRange(6, 8)}-${hexRange(8, 10)}-${hexRange(10, 16)}';
}

bool isScriptAsset(Json asset) => asset['kind'] == 'script';

List<Json> assetsOf(Json project) {
  final raw = project['assets'];
  if (raw is! List) return [];
  return [
    for (final item in raw)
      if (item is Map) clone(Map<String, dynamic>.from(item)),
  ];
}

List<Json> clipsOf(Json project) {
  final raw = project['clips'];
  if (raw is! List) return [];
  return [
    for (final item in raw)
      if (item is Map) clone(Map<String, dynamic>.from(item)),
  ];
}

List<Json> groupsOf(Json project) {
  final raw = project['groups'];
  if (raw is! List) return [];
  return [
    for (final item in raw)
      if (item is Map) clone(Map<String, dynamic>.from(item)),
  ];
}

List<Json> assetFoldersOf(Json project) {
  final raw = project['assetFolders'];
  if (raw is! List) return [];
  return [
    for (final item in raw)
      if (item is Map) clone(Map<String, dynamic>.from(item)),
  ];
}

bool isValidThumbnailRelativePath(String path) {
  if (path.isEmpty ||
      path.startsWith('/') ||
      path.contains('..') ||
      path.contains('\\')) {
    return false;
  }
  final segments = path.split('/');
  if (segments.length != 3) return false;
  if (segments[0] != 'Media' || segments[1] != 'Thumbnails') return false;
  final filename = segments[2];
  if (filename.isEmpty) return false;
  final dot = filename.lastIndexOf('.');
  if (dot <= 0 || dot == filename.length - 1) return false;
  final ext = filename.substring(dot + 1).toLowerCase();
  return _validThumbnailExtensions.contains(ext);
}

List<String> normalizeProjectTags(Iterable<String> rawTags) {
  final result = <String>[];
  final seen = <String>{};
  var totalChars = 0;
  for (final raw in rawTags) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) continue;
    if (utf8.encode(trimmed).length > maxTagBytes) continue;
    final key = trimmed.toLowerCase();
    if (seen.contains(key)) continue;
    if (result.length >= maxTagCount) break;
    if (totalChars + trimmed.length > maxTotalTagsChars) break;
    seen.add(key);
    result.add(trimmed);
    totalChars += trimmed.length;
  }
  return result;
}

String? validateAssetFolders({
  required List<Json> folders,
  required List<Json> assets,
}) {
  if (folders.length > maxAssetFolders) {
    return 'Too many asset folders (maximum $maxAssetFolders).';
  }
  final folderById = <String, Json>{};
  for (final folder in folders) {
    final id = folder['id'];
    if (id is! String || !_visualUuidPattern.hasMatch(id)) {
      return 'Invalid asset folder id: $id';
    }
    final key = id.toLowerCase();
    if (folderById.containsKey(key)) {
      return 'Duplicate asset folder id: $id';
    }
    final name = folder['name'];
    if (name is! String) {
      return 'Asset folder name must be a string.';
    }
    final trimmed = name.trim();
    if (trimmed.isEmpty || utf8.encode(trimmed).length > maxFolderNameBytes) {
      return 'Asset folder name must be non-empty and at most $maxFolderNameBytes UTF-8 bytes.';
    }
    final parentId = folder['parentId'];
    if (parentId != null &&
        (parentId is! String || !_visualUuidPattern.hasMatch(parentId))) {
      return 'Invalid asset folder parentId: $parentId';
    }
    final createdAt = folder['createdAt'];
    if (createdAt is! num || !createdAt.isFinite) {
      return 'Asset folder createdAt must be finite.';
    }
    folderById[key] = folder;
  }

  for (final entry in folderById.entries) {
    final parentId = entry.value['parentId'];
    if (parentId is String) {
      final parentKey = parentId.toLowerCase();
      if (parentKey == entry.key) {
        return 'Asset folder "${entry.value['name']}" cannot be its own parent.';
      }
      if (!folderById.containsKey(parentKey)) {
        return 'Asset folder "${entry.value['name']}" references missing parentId "$parentId".';
      }
    }
  }

  // Detect circular parentId chains.
  for (final startKey in folderById.keys) {
    final visited = <String>{startKey};
    var current = folderById[startKey]?['parentId'];
    while (current is String) {
      final nextKey = current.toLowerCase();
      if (!visited.add(nextKey)) {
        return 'Circular asset folder parent hierarchy detected.';
      }
      current = folderById[nextKey]?['parentId'];
    }
  }

  for (final asset in assets) {
    final folderId = asset['folderId'];
    if (folderId != null) {
      if (folderId is! String || !_visualUuidPattern.hasMatch(folderId)) {
        return 'Invalid asset folderId: $folderId';
      }
      if (!folderById.containsKey(folderId.toLowerCase())) {
        return 'Asset "${asset['id']}" references missing folder "$folderId".';
      }
    }
  }

  return null;
}

class DeleteAssetFolderResult {
  const DeleteAssetFolderResult({
    required this.folders,
    required this.assets,
    required this.deletedFolderIds,
    required this.deletedAssetIds,
  });

  final List<Json> folders;
  final List<Json> assets;
  final List<String> deletedFolderIds;
  final List<String> deletedAssetIds;
}

DeleteAssetFolderResult deleteAssetFolderFromState({
  required List<Json> folders,
  required List<Json> assets,
  required List<Json> clips,
  required String folderId,
  String onNonEmpty = 'move_to_root',
  String? moveContentsTo,
}) {
  final targetKey = folderId.toLowerCase();
  final folderMap = <String, Json>{
    for (final f in folders)
      if (f['id'] is String) (f['id'] as String).toLowerCase(): clone(f),
  };
  final target = folderMap[targetKey];
  if (target == null) {
    throw FormatException('Asset folder not found: $folderId');
  }

  // Collect folder subtree (target + all descendants).
  final subtreeKeys = <String>{targetKey};
  var changed = true;
  while (changed) {
    changed = false;
    for (final entry in folderMap.entries) {
      final parentId = entry.value['parentId'];
      if (parentId is String &&
          subtreeKeys.contains(parentId.toLowerCase()) &&
          subtreeKeys.add(entry.key)) {
        changed = true;
      }
    }
  }

  final childFolderKeys = <String>[
    for (final entry in folderMap.entries)
      if (entry.value['parentId'] is String &&
          (entry.value['parentId'] as String).toLowerCase() == targetKey)
        entry.key,
  ];
  final directAssets = <Json>[
    for (final a in assets)
      if (a['folderId'] is String &&
          (a['folderId'] as String).toLowerCase() == targetKey)
        a,
  ];
  final isNonEmpty = childFolderKeys.isNotEmpty || directAssets.isNotEmpty;

  final nextFolders = [for (final f in folders) clone(f)];
  final nextAssets = [for (final a in assets) clone(a)];

  switch (onNonEmpty) {
    case 'reject_if_non_empty':
      if (isNonEmpty) {
        throw const FormatException(
          'Folder is not empty. Move or delete its contents first.',
        );
      }
      nextFolders.removeWhere(
        (f) => (f['id'] as String).toLowerCase() == targetKey,
      );
      return DeleteAssetFolderResult(
        folders: nextFolders,
        assets: nextAssets,
        deletedFolderIds: [target['id'] as String],
        deletedAssetIds: const [],
      );

    case 'move_to_root':
      for (final f in nextFolders) {
        final parentId = f['parentId'];
        if (parentId is String && parentId.toLowerCase() == targetKey) {
          f['parentId'] = null;
        }
      }
      for (final a in nextAssets) {
        final fid = a['folderId'];
        if (fid is String && fid.toLowerCase() == targetKey) {
          a['folderId'] = null;
        }
      }
      nextFolders.removeWhere(
        (f) => (f['id'] as String).toLowerCase() == targetKey,
      );
      return DeleteAssetFolderResult(
        folders: nextFolders,
        assets: nextAssets,
        deletedFolderIds: [target['id'] as String],
        deletedAssetIds: const [],
      );

    case 'move_to_parent':
      final parentId = target['parentId'] as String?;
      for (final f in nextFolders) {
        final pid = f['parentId'];
        if (pid is String && pid.toLowerCase() == targetKey) {
          f['parentId'] = parentId;
        }
      }
      for (final a in nextAssets) {
        final fid = a['folderId'];
        if (fid is String && fid.toLowerCase() == targetKey) {
          a['folderId'] = parentId;
        }
      }
      nextFolders.removeWhere(
        (f) => (f['id'] as String).toLowerCase() == targetKey,
      );
      return DeleteAssetFolderResult(
        folders: nextFolders,
        assets: nextAssets,
        deletedFolderIds: [target['id'] as String],
        deletedAssetIds: const [],
      );

    case 'move_to_folder':
      if (moveContentsTo == null || moveContentsTo.isEmpty) {
        throw const FormatException(
          'moveContentsTo is required when onNonEmpty is move_to_folder.',
        );
      }
      final destKey = moveContentsTo.toLowerCase();
      final dest = folderMap[destKey];
      if (dest == null) {
        throw FormatException('Destination folder not found: $moveContentsTo');
      }
      if (subtreeKeys.contains(destKey)) {
        throw const FormatException(
          'Cannot move folder contents into itself or a descendant folder.',
        );
      }
      final destId = dest['id'] as String;
      for (final f in nextFolders) {
        final pid = f['parentId'];
        if (pid is String && pid.toLowerCase() == targetKey) {
          f['parentId'] = destId;
        }
      }
      for (final a in nextAssets) {
        final fid = a['folderId'];
        if (fid is String && fid.toLowerCase() == targetKey) {
          a['folderId'] = destId;
        }
      }
      nextFolders.removeWhere(
        (f) => (f['id'] as String).toLowerCase() == targetKey,
      );
      return DeleteAssetFolderResult(
        folders: nextFolders,
        assets: nextAssets,
        deletedFolderIds: [target['id'] as String],
        deletedAssetIds: const [],
      );

    case 'delete_unreferenced':
      final subtreeAssets = <Json>[
        for (final a in nextAssets)
          if (a['folderId'] is String &&
              subtreeKeys.contains((a['folderId'] as String).toLowerCase()))
            a,
      ];
      final referencedAssetIds = <String>{
        for (final c in clips)
          if (c['assetId'] is String) (c['assetId'] as String).toLowerCase(),
      };
      for (final a in subtreeAssets) {
        final aid = (a['id'] as String).toLowerCase();
        if (referencedAssetIds.contains(aid)) {
          throw FormatException(
            'Cannot delete folder because asset "${a['label'] ?? a['id']}" is referenced by a timeline clip.',
          );
        }
      }
      final deletedFolderIds = [
        for (final f in nextFolders)
          if (subtreeKeys.contains((f['id'] as String).toLowerCase()))
            f['id'] as String,
      ];
      final deletedAssetIds = [
        for (final a in subtreeAssets) a['id'] as String,
      ];
      final deletedAssetKeySet = {
        for (final id in deletedAssetIds) id.toLowerCase(),
      };
      nextFolders.removeWhere(
        (f) => subtreeKeys.contains((f['id'] as String).toLowerCase()),
      );
      nextAssets.removeWhere(
        (a) => deletedAssetKeySet.contains((a['id'] as String).toLowerCase()),
      );
      return DeleteAssetFolderResult(
        folders: nextFolders,
        assets: nextAssets,
        deletedFolderIds: deletedFolderIds,
        deletedAssetIds: deletedAssetIds,
      );

    default:
      throw FormatException('Unknown onNonEmpty strategy: $onNonEmpty');
  }
}

int timelineDurationOf(List<Json> clips) {
  var maxEnd = 0;
  for (final clip in clips) {
    final end = clip['timelineEndMs'];
    if (end is int && end > maxEnd) maxEnd = end;
  }
  return maxEnd;
}

/// The shortest piece an edit leaves of a clip that was longer.
const minClipMs = 100;

/// A stretch of source media that plays without a break.
typedef SourceRun = ({int sourceStart, int sourceEnd, int timelineStart});

/// Where [clips] of one asset play between [from] and [to], in timeline order.
/// Clips that continue each other, like the halves of a split, make one run, and
/// so do picture and sound playing together. An asset used twice has two runs.
List<SourceRun> sourceRunsOf(Iterable<Json> clips, {int from = 0, int? to}) {
  final parts = <SourceRun>[];
  for (final c in clips) {
    final start = c['timelineStartMs'] as int;
    final end = c['timelineEndMs'] as int;
    final a = max(from, start), b = min(to ?? end, end);
    if (b <= a) continue;
    final source = (c['sourceStartMs'] as int) + a - start;
    parts.add((sourceStart: source, sourceEnd: source + b - a, timelineStart: a));
  }
  int offset(SourceRun r) => r.timelineStart - r.sourceStart;
  parts.sort((a, b) {
    final byOffset = offset(a).compareTo(offset(b));
    return byOffset != 0 ? byOffset : a.sourceStart.compareTo(b.sourceStart);
  });
  final runs = <SourceRun>[];
  for (final part in parts) {
    final last = runs.lastOrNull;
    if (last != null &&
        offset(last) == offset(part) &&
        part.sourceStart <= last.sourceEnd) {
      runs.last = (
        sourceStart: last.sourceStart,
        sourceEnd: max(last.sourceEnd, part.sourceEnd),
        timelineStart: last.timelineStart,
      );
    } else {
      runs.add(part);
    }
  }
  return runs..sort((a, b) => a.timelineStart.compareTo(b.timelineStart));
}

/// The timeline times at which the source range [start, end) plays in [runs].
List<List<int>> playedRanges(List<SourceRun> runs, int start, int end) {
  final result = <List<int>>[];
  for (final r in runs) {
    final int a = max(start, r.sourceStart), b = min(end, r.sourceEnd);
    final offset = r.timelineStart - r.sourceStart;
    if (b > a) result.add([a + offset, b + offset]);
  }
  return result;
}

/// Cuts every clip of [state] at the edges of [sections], drops what lies between
/// them and closes the gaps, so later clips move left. Sections are sorted
/// timeline ranges; two that touch split the clips there and remove nothing.
///
/// Pieces shorter than [minClipMs] are dropped when time is removed, and not cut
/// off in a split. Linked clips stay linked within each section, as after a
/// split. Markers move along. Throws when a clip on a locked track would change.
void keepTimelineSections(
  Json state,
  List<List<int>> sections, {
  required String Function() newId,
}) {
  final kept = sections.fold(0, (sum, s) => sum + s.last - s.first);
  final splitOnly = kept == timelineDurationOf(clipsOf(state));
  final tracks = tracksOf(state);
  // The pieces of each clip: section index, start and end on the old timeline.
  final cut = <(Json, List<(int, int, int)>)>[];
  for (final clip in clipsOf(state)) {
    final start = clip['timelineStartMs'] as int;
    final end = clip['timelineEndMs'] as int;
    final shortest = min(minClipMs, end - start);
    var pieces = [
      for (final (i, s) in sections.indexed)
        if (min(end, s.last) > max(start, s.first))
          (i, max(start, s.first), min(end, s.last)),
    ];
    if (splitOnly && pieces.any((p) => p.$3 - p.$2 < shortest)) {
      pieces.sort((a, b) => (b.$3 - b.$2).compareTo(a.$3 - a.$2));
      pieces = [(pieces.first.$1, start, end)];
    } else if (!splitOnly) {
      pieces.removeWhere((p) => p.$3 - p.$2 < shortest);
    }
    cut.add((clip, pieces));
  }

  // A sliver between two cuts that no clip fills would only leave a gap.
  final starts = <int>[];
  var cursor = 0;
  for (final (i, s) in sections.indexed) {
    starts.add(cursor);
    final length = s.last - s.first;
    final empty = !cut.any((c) => c.$2.any((p) => p.$1 == i));
    if (length >= minClipMs || !empty) cursor += length;
  }

  final groups = groupsOf(state);
  final dividedGroups = {
    for (final (clip, pieces) in cut)
      if (clip['groupId'] case final String id)
        if (pieces.length > 1) id.toLowerCase(),
  };
  final members = <String, Map<int, List<String>>>{};
  final nextClips = <Json>[];
  for (final (clip, pieces) in cut) {
    final start = clip['timelineStartMs'] as int;
    final end = clip['timelineEndMs'] as int;
    final untouched =
        pieces.length == 1 &&
        pieces.first.$2 == start &&
        pieces.first.$3 == end &&
        starts[pieces.first.$1] == sections[pieces.first.$1].first;
    final track = trackById(tracks, clip['trackId']);
    if (!untouched && track?['locked'] == true) {
      throw FormatException(
        'Track "${track!['name']}" is locked. Unlock it to change clips there.',
      );
    }
    for (final (n, (section, a, b)) in pieces.indexed) {
      final source = (clip['sourceStartMs'] as int) + a - start;
      final piece = clone(clip)
        ..['id'] = n == 0 ? clip['id'] : newId()
        ..['timelineStartMs'] = starts[section] + a - sections[section].first
        ..['timelineEndMs'] = starts[section] + b - sections[section].first
        ..['sourceStartMs'] = source;
      // An uncut end keeps its value: a clip may play less than its source range.
      if (b != end) piece['sourceEndMs'] = source + b - a;
      if (clip['groupId'] case final String id) {
        final key = id.toLowerCase();
        final part = dividedGroups.contains(key) ? section : 0;
        (members[key] ??= {}).putIfAbsent(part, () => []).add(piece['id']);
      }
      nextClips.add(piece);
    }
  }

  // The first part keeps the group; each later one becomes a group of its own.
  final nextGroups = <Json>[];
  for (final group in groups) {
    final key = (group['id'] as String).toLowerCase();
    final parts = members[key];
    if (parts == null) continue;
    for (final (n, part) in (parts.keys.toList()..sort()).indexed) {
      final id = n == 0 ? group['id'] as String : newId();
      final suffix = ' (${n + 1})';
      nextGroups.add({
        ...group,
        'id': id,
        if (n > 0)
          'name':
              '${_clampUtf8(group['name'] as String, maxLabelBytes - suffix.length)}$suffix',
        'clipIds': parts[part]!,
      });
      final ids = parts[part]!.toSet();
      for (final clip in nextClips) {
        if (ids.contains(clip['id'])) clip['groupId'] = id;
      }
    }
  }
  state['clips'] = nextClips;
  state['groups'] = nextGroups;

  if (state['markers'] case final List markers) {
    state['markers'] = [
      for (final marker in markers)
        if (sections.indexWhere(
              (s) =>
                  marker['sourceMs'] >= s.first && marker['sourceMs'] < s.last,
            )
            case final i when i >= 0)
          clone(marker as Json)
            ..['sourceMs'] =
                starts[i] + (marker['sourceMs'] as int) - sections[i].first,
    ];
  }
}

bool hasSameTrackOverlap(List<Json> clips) {
  final byTrack = <String, List<Json>>{};
  for (final clip in clips) {
    final trackId = clip['trackId'];
    if (trackId is! String) continue;
    byTrack.putIfAbsent(trackId.toLowerCase(), () => []).add(clip);
  }
  for (final trackClips in byTrack.values) {
    trackClips.sort((a, b) {
      final sa = a['timelineStartMs'] as int? ?? 0;
      final sb = b['timelineStartMs'] as int? ?? 0;
      if (sa != sb) return sa.compareTo(sb);
      final ea = a['timelineEndMs'] as int? ?? 0;
      final eb = b['timelineEndMs'] as int? ?? 0;
      return ea.compareTo(eb);
    });
    for (var i = 1; i < trackClips.length; i++) {
      final prevEnd = trackClips[i - 1]['timelineEndMs'] as int? ?? 0;
      final currStart = trackClips[i]['timelineStartMs'] as int? ?? 0;
      if (prevEnd > currStart) return true;
    }
  }
  return false;
}

/// Moves the clips [ids] by [deltaMs] and slides clips in the way aside, each by
/// as little as possible. A clip changes sides once the moved clips pass its
/// middle. Linked clips always shift together, so they stay in sync.
///
/// The move itself is pushed later when the clips before it need the room. Returns
/// null when a clip in the way cannot shift, such as one on a locked track.
List<Json>? moveClipsPast(
  List<Json> clips,
  Set<String> ids,
  int deltaMs, {
  Set<String> lockedTrackIds = const {},
}) {
  int start(Json c) => c['timelineStartMs'] as int;
  int end(Json c) => c['timelineEndMs'] as int;
  String track(Json c) => (c['trackId'] as String).toLowerCase();
  final moving = [for (final c in clips) if (ids.contains(c['id'])) c];
  if (moving.isEmpty) return null;
  final from = moving.map(start).reduce(min);
  final to = moving.map(end).reduce(max);
  var delta = max(deltaMs, -from);

  // Clips that shift as one: a linked group, or a single clip.
  final units = <Object, List<Json>>{};
  for (final c in clips) {
    if (ids.contains(c['id'])) continue;
    units.putIfAbsent(c['groupId'] ?? c['id'] as Object, () => []).add(c);
  }
  final shifts = {for (final key in units.keys) key: 0};

  List<Json> result() => [
    for (final c in clips)
      () {
        final by = ids.contains(c['id'])
            ? delta
            : shifts[c['groupId'] ?? c['id']]!;
        return {
          ...c,
          'timelineStartMs': start(c) + by,
          'timelineEndMs': end(c) + by,
        };
      }(),
  ];

  final free = result();
  if (!hasSameTrackOverlap(free)) return free;

  final before = <Object>{};
  for (final MapEntry(:key, :value) in units.entries) {
    final middle = (value.map(start).reduce(min) + value.map(end).reduce(max)) / 2;
    final wasAfter = middle >= (from + to) / 2;
    if (wasAfter ? to + delta > middle : from + delta >= middle) {
      before.add(key);
    }
  }

  // Pushes units on one side outwards until nothing touches. Gaps are never
  // negative, so a push only gets smaller as it is passed on, and this ends.
  void push(bool left) {
    final side = [
      for (final key in units.keys)
        if (before.contains(key) == left) key,
    ];
    // Nearest first, so that one round is usually enough.
    int edge(Object key) => left
        ? -units[key]!.map(end).reduce(max)
        : units[key]!.map(start).reduce(min);
    side.sort((a, b) => edge(a).compareTo(edge(b)));
    for (final key in side) {
      shifts[key] = 0;
    }
    final sign = left ? -1 : 1;
    // How far [c] must go so that it clears [other], moved by [by].
    int needed(Json c, Json other, int by) => left
        ? end(c) - (start(other) + by)
        : end(other) + by - start(c);
    for (var changed = true; changed;) {
      changed = false;
      for (final key in side) {
        var distance = shifts[key]! * sign;
        for (final c in units[key]!) {
          for (final m in moving) {
            if (track(m) == track(c)) {
              distance = max(distance, needed(c, m, delta));
            }
          }
          for (final other in side) {
            if (other == key) continue;
            for (final o in units[other]!) {
              if (track(o) == track(c) &&
                  (left ? start(o) >= end(c) : end(o) <= start(c))) {
                distance = max(distance, needed(c, o, shifts[other]!));
              }
            }
          }
        }
        if (distance != shifts[key]! * sign) {
          shifts[key] = distance * sign;
          changed = true;
        }
      }
    }
  }

  push(true);
  var short = 0;
  for (final key in before) {
    short = max(short, -(units[key]!.map(start).reduce(min) + shifts[key]!));
  }
  if (short > 0) {
    delta += short;
    push(true);
  }
  push(false);

  for (final MapEntry(:key, :value) in units.entries) {
    if (shifts[key] != 0 &&
        value.any((c) => lockedTrackIds.contains(track(c)))) {
      return null;
    }
  }
  final placed = result();
  return hasSameTrackOverlap(placed) || placed.any((c) => start(c) < 0)
      ? null
      : placed;
}

int resolveNonOverlappingStart(
  List<Json> clips,
  String trackId,
  int preferredStartMs,
  int clipDurationMs,
) {
  if (clipDurationMs <= 0) return max(0, preferredStartMs);
  final preferred = max(0, preferredStartMs);
  final occupied = <(int, int)>[];
  final trackKey = trackId.toLowerCase();
  for (final clip in clips) {
    if ((clip['trackId'] as String?)?.toLowerCase() != trackKey) continue;
    final start = clip['timelineStartMs'];
    final end = clip['timelineEndMs'];
    if (start is int && end is int && end > start) {
      occupied.add((start, end));
    }
  }
  if (occupied.isEmpty) return preferred;
  occupied.sort((a, b) {
    final cmp = a.$1.compareTo(b.$1);
    return cmp != 0 ? cmp : a.$2.compareTo(b.$2);
  });
  final merged = <(int, int)>[];
  for (final interval in occupied) {
    if (merged.isEmpty || interval.$1 > merged.last.$2) {
      merged.add(interval);
    } else if (interval.$2 > merged.last.$2) {
      merged[merged.length - 1] = (merged.last.$1, interval.$2);
    }
  }

  // Check if preferredStartMs fits cleanly before the first interval or inside a gap.
  var cursor = 0;
  for (final interval in merged) {
    final gapStart = cursor;
    final gapEnd = interval.$1;
    if (gapEnd > gapStart) {
      final candidate = max(gapStart, preferred);
      if (candidate >= gapStart && candidate + clipDurationMs <= gapEnd) {
        return candidate;
      }
    }
    cursor = max(cursor, interval.$2);
  }
  return max(cursor, preferred);
}

int clipUsedCount(List<Json> clips, String assetId) {
  final key = assetId.toLowerCase();
  var count = 0;
  for (final clip in clips) {
    final cid = clip['assetId'];
    if (cid is String && cid.toLowerCase() == key) count++;
  }
  return count;
}

bool isValidLayerStyle(dynamic raw) {
  if (raw is! Map) return false;
  num? finiteBounded(dynamic value) {
    if (value is! num || !value.isFinite || value < 0 || value > 16384) {
      return null;
    }
    return value;
  }

  final x = finiteBounded(raw['x']);
  final y = finiteBounded(raw['y']);
  final width = finiteBounded(raw['width']);
  final height = finiteBounded(raw['height']);
  final radius = raw.containsKey('radius') ? finiteBounded(raw['radius']) : 32.0;
  final border = raw.containsKey('border') ? finiteBounded(raw['border']) : 0.0;
  final padding = raw.containsKey('padding') ? finiteBounded(raw['padding']) : 0.0;
  if (x == null ||
      y == null ||
      width == null ||
      height == null ||
      radius == null ||
      border == null ||
      padding == null) {
    return false;
  }
  if (width < 1 || height < 1) return false;
  final opacity = raw['opacity'];
  if (opacity != null) {
    if (opacity is! num || !opacity.isFinite || opacity < 0 || opacity > 1) {
      return false;
    }
  }
  final crop = raw['crop'];
  if (crop != null) {
    if (crop is! List || crop.length != 4) return false;
    final vals = <double>[];
    for (final item in crop) {
      if (item is! num || !item.isFinite || item < 0 || item > 0.99) {
        return false;
      }
      vals.add(item.toDouble());
    }
    if (vals[0] + vals[2] >= 1 || vals[1] + vals[3] >= 1) return false;
  }
  return true;
}

String? _validateAssetMetadata(dynamic raw) {
  if (raw == null) return null;
  if (raw is! Map) return 'Asset metadata must be an object.';
  final prompt = raw['prompt'];
  if (prompt != null &&
      (prompt is! String || utf8.encode(prompt).length > maxPromptBytes)) {
    return 'Asset prompt exceeds maximum length ($maxPromptBytes UTF-8 bytes).';
  }
  final scriptBeatRef = raw['scriptBeatRef'];
  if (scriptBeatRef != null &&
      (scriptBeatRef is! String ||
          utf8.encode(scriptBeatRef).length > maxRefBytes)) {
    return 'Asset scriptBeatRef exceeds maximum length ($maxRefBytes UTF-8 bytes).';
  }
  final transcriptRef = raw['transcriptRef'];
  if (transcriptRef != null &&
      (transcriptRef is! String ||
          utf8.encode(transcriptRef).length > maxRefBytes)) {
    return 'Asset transcriptRef exceeds maximum length ($maxRefBytes UTF-8 bytes).';
  }
  final scriptText = raw['scriptText'];
  if (scriptText != null &&
      (scriptText is! String ||
          utf8.encode(scriptText).length > maxScriptBytes)) {
    return 'Asset scriptText exceeds maximum length ($maxScriptBytes UTF-8 bytes).';
  }
  final captureMode = raw['captureMode'];
  if (captureMode != null &&
      (captureMode is! String || !_validCaptureModes.contains(captureMode))) {
    return 'Invalid asset captureMode: $captureMode';
  }
  return null;
}

String? validateState({
  required List<Json> assets,
  required List<Json> tracks,
  required List<Json> clips,
  required List<Json> groups,
  List<Json> assetFolders = const [],
}) {
  if (assets.length > maxAssets) {
    return 'Too many assets (maximum $maxAssets).';
  }
  if (clips.length > maxClips) {
    return 'Too many timeline clips (maximum $maxClips).';
  }

  final assetById = <String, Json>{};
  for (final asset in assets) {
    final id = asset['id'];
    if (id is! String || !_visualUuidPattern.hasMatch(id)) {
      return 'Invalid asset id: $id';
    }
    final key = id.toLowerCase();
    if (assetById.containsKey(key)) {
      return 'Duplicate asset id: $id';
    }
    final kind = asset['kind'];
    if (kind is! String || !validAssetKinds.contains(kind)) {
      return 'Invalid asset kind: $kind';
    }
    final origin = asset['origin'];
    if (origin is! String || !validAssetOrigins.contains(origin)) {
      return 'Invalid asset origin: $origin';
    }
    final label = asset['label'];
    if (label is! String ||
        label.isEmpty ||
        utf8.encode(label).length > maxLabelBytes) {
      return 'Asset label must be non-empty and at most $maxLabelBytes UTF-8 bytes.';
    }
    final path = asset['relativeMediaPath'];
    if (kind == 'ai_placeholder' || kind == 'script') {
      if (path != null) {
        return kind == 'script'
            ? 'Script asset "$id" must have null relativeMediaPath.'
            : 'Placeholder asset "$id" must have null relativeMediaPath.';
      }
    } else {
      if (path is! String || !isValidAssetRelativePath(path)) {
        return 'Invalid asset relativeMediaPath: $path';
      }
      final extension = path.split('.').last.toLowerCase();
      if ((kind == 'audio') != audioExtensions.contains(extension)) {
        return 'Asset "$id" has a kind that does not match its file type.';
      }
    }
    final duration = asset['mediaDurationMs'];
    if (duration is! int || duration <= 0) {
      return 'Asset mediaDurationMs must be a positive integer.';
    }
    final width = asset['width'];
    final height = asset['height'];
    final channels = asset['channels'];
    if (width is! int || width < 0 || height is! int || height < 0) {
      return 'Asset width and height must be non-negative integers.';
    }
    if (channels is! int || channels < 0) {
      return 'Asset channels must be a non-negative integer.';
    }
    if (kind == 'audio') {
      final streams = asset['tracks'];
      if (width != 0 ||
          height != 0 ||
          streams is! Map ||
          streams.length != 1 ||
          !streams.containsKey('audio') ||
          (origin != 'imported' && origin != 'ai_generated')) {
        return 'Invalid audio asset "$id".';
      }
    }
    final fps = asset['fps'];
    if (fps is! num || !fps.isFinite || fps < 0) {
      return 'Asset fps must be finite and non-negative.';
    }
    final audioRate = asset['audioRate'];
    if (audioRate is! num || !audioRate.isFinite || audioRate < 0) {
      return 'Asset audioRate must be finite and non-negative.';
    }
    final createdAt = asset['createdAt'];
    if (createdAt is! num || !createdAt.isFinite) {
      return 'Asset createdAt must be finite.';
    }
    final tracks = asset['tracks'];
    if (tracks != null) {
      if (tracks is! Map) return 'Asset tracks must be an object.';
      for (final entry in tracks.entries) {
        if (!validAssetTrackRoles.contains(entry.key)) {
          return 'Invalid asset track role: ${entry.key}';
        }
        final info = entry.value;
        if (info is! Map) return 'Asset track entry must be an object.';
        final trackId = info['trackID'];
        final offsetSec = info['offsetSec'];
        if (trackId is! int) return 'Asset trackID must be an integer.';
        if (offsetSec is! num || !offsetSec.isFinite) {
          return 'Asset track offsetSec must be finite.';
        }
      }
    }
    final metaErr = _validateAssetMetadata(asset['metadata']);
    if (metaErr != null) return metaErr;
    assetById[key] = asset;
  }

  final clipById = <String, Json>{};
  for (final clip in clips) {
    final id = clip['id'];
    if (id is! String || !_visualUuidPattern.hasMatch(id)) {
      return 'Invalid clip id: $id';
    }
    final key = id.toLowerCase();
    if (clipById.containsKey(key)) {
      return 'Duplicate clip id: $id';
    }
    final assetId = clip['assetId'];
    if (assetId is! String || !_visualUuidPattern.hasMatch(assetId)) {
      return 'Invalid clip assetId: $assetId';
    }
    final asset = assetById[assetId.toLowerCase()];
    if (asset == null) {
      return 'Clip "$id" references missing asset "$assetId".';
    }
    if (asset['kind'] == 'script') {
      return 'Clip "$id" cannot reference script asset "$assetId".';
    }
    if (asset['kind'] == 'audio' && clip['sourceRole'] != 'audio') {
      return 'Clip "$id" can only use the sound of asset "$assetId".';
    }
    for (final field in ['track', 'zIndex']) {
      if (clip.containsKey(field)) {
        return 'Clip "$id" has the removed field "$field".';
      }
    }
    final sourceStart = clip['sourceStartMs'];
    final sourceEnd = clip['sourceEndMs'];
    final assetDuration = asset['mediaDurationMs'] as int;
    if (sourceStart is! int ||
        sourceEnd is! int ||
        sourceStart < 0 ||
        sourceEnd <= sourceStart ||
        sourceEnd > assetDuration) {
      return 'Invalid clip source range for "$id".';
    }
    final timelineStart = clip['timelineStartMs'];
    final timelineEnd = clip['timelineEndMs'];
    if (timelineStart is! int ||
        timelineEnd is! int ||
        timelineStart < 0 ||
        timelineEnd <= timelineStart) {
      return 'Invalid clip timeline range for "$id".';
    }
    if ((timelineEnd - timelineStart) > (sourceEnd - sourceStart)) {
      return 'Clip "$id" timeline duration exceeds its source duration.';
    }
    final label = clip['label'];
    if (label != null &&
        (label is! String || utf8.encode(label).length > maxLabelBytes)) {
      return 'Clip label exceeds maximum length ($maxLabelBytes UTF-8 bytes).';
    }
    final groupId = clip['groupId'];
    if (groupId != null &&
        (groupId is! String || !_visualUuidPattern.hasMatch(groupId))) {
      return 'Invalid clip groupId: $groupId';
    }
    final muted = clip['muted'];
    if (muted is! bool) {
      return 'Clip muted must be a boolean.';
    }
    final volume = clip['volume'];
    if (volume is! num || !volume.isFinite || volume < 0 || volume > 1) {
      return 'Clip volume must be finite and between 0 and 1.';
    }
    final fitMode = clip['fitMode'];
    if (fitMode is! String || !_validVisualFitModes.contains(fitMode)) {
      return 'Invalid clip fitMode: $fitMode';
    }
    final layerOverride = clip['layerOverride'];
    if (layerOverride != null && !isValidLayerStyle(layerOverride)) {
      return 'Invalid clip layerOverride for "$id".';
    }
    final placeholder = clip['placeholder'];
    if (placeholder is! bool) {
      return 'Clip placeholder must be a boolean.';
    }
    clipById[key] = clip;
  }

  final trackErr = validateTracks(tracks, clips);
  if (trackErr != null) return trackErr;
  for (final track in tracks) {
    final key = (track['id'] as String).toLowerCase();
    if (hasSameTrackOverlap([
      for (final c in clips)
        if ((c['trackId'] as String).toLowerCase() == key) c,
    ])) {
      return 'Overlapping clips on track "${track['name']}" are not allowed.';
    }
  }

  final groupById = <String, Json>{};
  for (final group in groups) {
    final id = group['id'];
    if (id is! String || !_visualUuidPattern.hasMatch(id)) {
      return 'Invalid group id: $id';
    }
    final key = id.toLowerCase();
    if (groupById.containsKey(key)) {
      return 'Duplicate group id: $id';
    }
    final name = group['name'];
    if (name is! String ||
        name.isEmpty ||
        utf8.encode(name).length > maxLabelBytes) {
      return 'Group name must be non-empty and at most $maxLabelBytes UTF-8 bytes.';
    }
    final color = group['color'];
    if (color != null && (color is! String || !isValidHexColor(color))) {
      return 'Invalid group color hex: $color';
    }
    final createdAt = group['createdAt'];
    if (createdAt is! num || !createdAt.isFinite) {
      return 'Group createdAt must be finite.';
    }
    final clipIds = group['clipIds'];
    if (clipIds is! List || clipIds.isEmpty) {
      return 'Group "$name" must contain at least one clip.';
    }
    final seenInGroup = <String>{};
    for (final rawClipId in clipIds) {
      if (rawClipId is! String || !_visualUuidPattern.hasMatch(rawClipId)) {
        return 'Invalid clipId in group "$name": $rawClipId';
      }
      final clipKey = rawClipId.toLowerCase();
      if (!seenInGroup.add(clipKey)) {
        return 'Duplicate clipId "$rawClipId" in group "$name".';
      }
      final clip = clipById[clipKey];
      if (clip == null) {
        return 'Group "$name" references missing clip "$rawClipId".';
      }
      final clipGroupId = clip['groupId'];
      if (clipGroupId is! String || clipGroupId.toLowerCase() != key) {
        return 'Clip "$rawClipId" does not share groupId with group "$id".';
      }
    }
    groupById[key] = group;
  }

  for (final clip in clips) {
    final groupId = clip['groupId'];
    if (groupId is String) {
      final group = groupById[groupId.toLowerCase()];
      if (group == null) {
        return 'Clip "${clip['id']}" references missing group "$groupId".';
      }
      final clipIds = (group['clipIds'] as List).cast<String>();
      final idKey = (clip['id'] as String).toLowerCase();
      if (!clipIds.any((cid) => cid.toLowerCase() == idKey)) {
        return 'Group "$groupId" does not list member clip "${clip['id']}".';
      }
    }
  }

  final folderErr = validateAssetFolders(folders: assetFolders, assets: assets);
  if (folderErr != null) return folderErr;

  return null;
}

String? _validateYouTubeMetadata(Json project) {
  final desc = project['description'];
  if (desc != null) {
    if (desc is! String) {
      return 'Project description must be a string.';
    }
    if (desc.length > maxDescriptionChars ||
        utf8.encode(desc).length > maxDescriptionBytes) {
      return 'Project description exceeds maximum length ($maxDescriptionChars chars / $maxDescriptionBytes UTF-8 bytes).';
    }
  }
  final tags = project['tags'];
  if (tags != null) {
    if (tags is! List) {
      return 'Project tags must be a list of strings.';
    }
    if (tags.length > maxTagCount) {
      return 'Too many project tags (maximum $maxTagCount).';
    }
    final seen = <String>{};
    var totalChars = 0;
    for (final tag in tags) {
      if (tag is! String) {
        return 'Each project tag must be a string.';
      }
      final trimmed = tag.trim();
      if (trimmed.isEmpty) {
        return 'Project tags must be non-empty.';
      }
      if (utf8.encode(trimmed).length > maxTagBytes) {
        return 'Project tag exceeds maximum length ($maxTagBytes UTF-8 bytes).';
      }
      if (!seen.add(trimmed.toLowerCase())) {
        return 'Duplicate project tag: $trimmed';
      }
      totalChars += trimmed.length;
      if (totalChars > maxTotalTagsChars) {
        return 'Project tags exceed maximum total length ($maxTotalTagsChars chars).';
      }
    }
  }
  final customThumb = project['customThumbnailPath'];
  if (customThumb != null) {
    if (customThumb is! String || !isValidThumbnailRelativePath(customThumb)) {
      return 'Invalid customThumbnailPath: $customThumb';
    }
  }
  return null;
}

String? validateProject(Json project) {
  final version = project['version'];
  if (version != 3) {
    return 'Expected project version 3, got $version.';
  }
  final id = project['id'];
  if (id is! String || !_visualUuidPattern.hasMatch(id)) {
    return 'Invalid project id: $id';
  }
  final duration = project['duration'];
  if (duration is! int || duration < 0) {
    return 'Project duration must be a non-negative integer.';
  }
  final media = project['media'];
  if (media is! String) {
    return 'Project media field must be a string.';
  }
  if (media.isNotEmpty) {
    final segments = media.split('/');
    if (!media.startsWith('Media/') ||
        segments.length != 2 ||
        media.contains('..') ||
        media.contains('\\')) {
      return 'Invalid project media path: $media';
    }
  }
  final recordingMode = project['recordingMode'];
  if (recordingMode != null &&
      (recordingMode is! String || !_validCaptureModes.contains(recordingMode))) {
    return 'Invalid project recordingMode: $recordingMode';
  }
  final metaErr = _validateYouTubeMetadata(project);
  if (metaErr != null) return metaErr;
  final rawAssets = project['assets'];
  final rawClips = project['clips'];
  final rawGroups = project['groups'];
  final rawTracks = project['tracks'];
  if (rawAssets is! List ||
      rawClips is! List ||
      rawGroups is! List ||
      rawTracks is! List) {
    return 'Project assets, tracks, clips, and groups must be lists.';
  }
  return validateState(
    tracks: [
      for (final t in rawTracks)
        if (t is Map) Map<String, dynamic>.from(t),
    ],
    assets: [
      for (final a in rawAssets)
        if (a is Map) Map<String, dynamic>.from(a),
    ],
    clips: [
      for (final c in rawClips)
        if (c is Map) Map<String, dynamic>.from(c),
    ],
    groups: [
      for (final g in rawGroups)
        if (g is Map) Map<String, dynamic>.from(g),
    ],
    assetFolders: assetFoldersOf(project),
  );
}

/// Opens any supported project document as schema v3, in memory and without
/// touching media. Newer or unknown versions are refused.
Json migrateProjectToV3(Json raw) {
  if (raw['version'] != 3) {
    final project = migrateProjectToV2(raw);
    migrateTracksToV3(project);
    return project;
  }
  final project = clone(raw);
  _fillCollections(project);
  if (project['tracks'] is! List) project['tracks'] = <Json>[];
  return project;
}

void _fillCollections(Json project) {
  for (final key in ['assets', 'clips', 'groups', 'assetFolders']) {
    if (project[key] is! List) project[key] = <Json>[];
  }
  if (project['description'] is! String) project['description'] = '';
  if (project['tags'] is! List) project['tags'] = <String>[];
  final customThumb = project['customThumbnailPath'];
  if (customThumb != null &&
      (customThumb is! String || !isValidThumbnailRelativePath(customThumb))) {
    project.remove('customThumbnailPath');
  }
}

/// First step of [migrateProjectToV3].
/// Losslessly migrates a v0 or v1 project JSON document to Schema v2 in memory
/// without modifying original media paths (`Media/sources.mov`, `Media/Visuals/*`).
/// Existing v2 documents are cloned with missing top-level collections defaulted to `[]`.
Json migrateProjectToV2(Json raw) {
  final version = raw['version'];
  if (version is! int || version < 0 || version > 2) {
    throw FormatException('Unsupported project schema version: $version');
  }
  final project = clone(raw);
  if (version == 0) {
    project['version'] = 1;
    project['thumbnail'] = 'thumbnail.jpg';
    project['editedDuration'] = project['duration'];
  }
  if (version == 2) {
    _fillCollections(project);
    return project;
  }

  final projectId = (project['id'] as String?) ?? '';
  final name = (project['name'] as String?) ?? '';
  final media = (project['media'] as String?) ?? '';
  final duration = (project['duration'] as num?)?.toInt() ?? 0;
  final flattened = project['flattened'] == true;
  final recordingMode = project['recordingMode'] as String?;
  final isCameraOnly = recordingMode == 'camera_only';
  final isScreenOnly = recordingMode == 'screen_only';
  final rawWidth = (project['width'] as num?)?.toInt() ?? 0;
  final rawHeight = (project['height'] as num?)?.toInt() ?? 0;
  final rawFps = (project['fps'] as num?)?.toDouble() ?? 30.0;
  final rawAudioRate = (project['audioRate'] as num?)?.toDouble() ?? 0.0;
  final rawChannels = (project['channels'] as num?)?.toInt() ?? 0;
  final rawCreated = (project['created'] as num?)?.toDouble() ?? 0.0;
  final safeCreated = rawCreated.isFinite ? rawCreated : 0.0;
  final safeFps = (rawFps.isFinite && rawFps > 0) ? rawFps : 30.0;
  final safeAudioRate =
      (rawAudioRate.isFinite && rawAudioRate >= 0) ? rawAudioRate : 0.0;

  final edit = project['edit'] is Map
      ? Map<String, dynamic>.from(project['edit'] as Map)
      : <String, dynamic>{};
  final rawRanges = edit['ranges'] is List ? edit['ranges'] as List : const [];
  final editVolume = (edit['volume'] as num?)?.toDouble() ?? 1.0;
  final editMuted = edit['muted'] == true;
  final layout = edit['layout'] is Map
      ? Map<String, dynamic>.from(edit['layout'] as Map)
      : <String, dynamic>{};
  final cameraLayout = layout['camera'] is Map ? layout['camera'] as Map : null;
  final screenLayout = layout['screen'] is Map ? layout['screen'] as Map : null;

  final trackIDs = project['trackIDs'] is Map
      ? Map<String, dynamic>.from(project['trackIDs'] as Map)
      : <String, dynamic>{};
  final trackOffsets = project['trackOffsets'] is Map
      ? Map<String, dynamic>.from(project['trackOffsets'] as Map)
      : <String, dynamic>{};

  final migratedAssets = <Json>[];
  final migratedClips = <Json>[];
  final migratedGroups = <Json>[];

  if (media.isNotEmpty && duration > 0) {
    final String primaryKind;
    if (flattened) {
      primaryKind = 'flattened_legacy';
    } else if (isCameraOnly) {
      primaryKind = 'camera_only';
    } else if (isScreenOnly) {
      primaryKind = 'screen_only';
    } else {
      primaryKind = 'screen_camera';
    }

    final tracks = <String, Json>{};
    for (final entry in trackIDs.entries) {
      if (!validAssetTrackRoles.contains(entry.key)) continue;
      final trackId = (entry.value as num?)?.toInt() ?? 0;
      final rawOffset = (trackOffsets[entry.key] as num?)?.toDouble() ?? 0.0;
      tracks[entry.key] = {
        'trackID': trackId,
        'offsetSec': rawOffset.isFinite ? rawOffset : 0.0,
      };
    }

    final primaryAssetId = deterministicUuid('$projectId:primary:$media');
    final initialLayout = project['initialLayout'];
    Json? primaryMetadata;
    if (recordingMode != null || initialLayout != null) {
      primaryMetadata = {
        'captureMode': ?recordingMode,
        if (initialLayout is Map)
          'initialLayout': clone(Map<String, dynamic>.from(initialLayout)),
      };
    }

    migratedAssets.add({
      'id': primaryAssetId,
      'kind': primaryKind,
      'label': _clampUtf8(name.isEmpty ? 'Recording' : name, maxLabelBytes),
      'relativeMediaPath': media,
      'mediaDurationMs': duration,
      'width': max(0, rawWidth),
      'height': max(0, rawHeight),
      'fps': safeFps,
      'audioRate': safeAudioRate,
      'channels': max(0, rawChannels),
      'tracks': tracks,
      'createdAt': safeCreated,
      'origin': 'recorded',
      'metadata': ?primaryMetadata,
    });

    final hasAudio = rawChannels > 0 || trackIDs.containsKey('audio');
    final baseTracks = <String>[
      if (flattened)
        'main'
      else if (isCameraOnly) ...[
        'camera',
        if (hasAudio) 'audio',
      ] else if (isScreenOnly) ...[
        'screen',
        if (hasAudio) 'audio',
      ] else ...[
        'screen',
        'camera',
        if (hasAudio) 'audio',
      ],
    ];

    var cursor = 0;
    for (var rangeIndex = 0; rangeIndex < rawRanges.length; rangeIndex++) {
      final pair = rawRanges[rangeIndex];
      if (pair is! List || pair.length != 2) continue;
      final s = (pair[0] as num).toInt();
      final e = (pair[1] as num).toInt();
      if (e <= s) continue;
      final length = e - s;
      final groupId = baseTracks.length > 1
          ? deterministicUuid('$projectId:group:$rangeIndex:$s-$e')
          : null;
      final groupClipIds = <String>[];
      for (final trackRole in baseTracks) {
        final clipId =
            deterministicUuid('$projectId:clip:$rangeIndex:$trackRole:$s-$e');
        groupClipIds.add(clipId);
        final usesProjectAudio = trackRole == 'audio' || trackRole == 'main';
        final String fitMode;
        if (trackRole == 'camera') {
          fitMode = cameraLayout?['fill'] == true ? 'fill' : 'fit';
        } else if (trackRole == 'screen' || trackRole == 'main') {
          fitMode = screenLayout?['fill'] == true ? 'fill' : 'fit';
        } else {
          fitMode = 'fit';
        }
        migratedClips.add({
          'id': clipId,
          'assetId': primaryAssetId,
          'track': trackRole,
          'sourceStartMs': s,
          'sourceEndMs': e,
          'timelineStartMs': cursor,
          'timelineEndMs': cursor + length,
          'label': null,
          'groupId': groupId,
          'muted': usesProjectAudio ? editMuted : true,
          'volume': usesProjectAudio ? editVolume : 0.0,
          'fitMode': fitMode,
          'layerOverride': null,
          'zIndex': trackRole == 'camera' ? 1 : 0,
          'placeholder': false,
        });
      }
      if (groupId != null) {
        migratedGroups.add({
          'id': groupId,
          'name': 'Segment ${rangeIndex + 1}',
          'clipIds': groupClipIds,
          'color': null,
          'createdAt': safeCreated,
        });
      }
      cursor += length;
    }
  }

  final visuals = visualClipsOf(edit);
  if (visuals.isNotEmpty) {
    sortVisualClips(visuals);
    final existingAssetIds = <String>{
      for (final a in migratedAssets) (a['id'] as String).toLowerCase(),
    };
    for (final vc in visuals) {
      final vcId = vc['id'] as String;
      final assetId = existingAssetIds.contains(vcId.toLowerCase())
          ? deterministicUuid('$projectId:visual-asset:$vcId')
          : vcId;
      existingAssetIds.add(assetId.toLowerCase());
      final origin = (vc['origin'] as String?) ?? 'imported';
      final kind = origin == 'ai_generated' ? 'ai_video' : 'imported_video';
      final prompt = vc['prompt'] as String?;
      final transcriptRef = vc['transcriptRef'] as String?;
      final vcLabel = (vc['label'] as String?) ?? '';
      Json? metadata;
      if (prompt != null || transcriptRef != null) {
        metadata = {
          'prompt': ?prompt,
          'transcriptRef': ?transcriptRef,
        };
      }
      migratedAssets.add({
        'id': assetId,
        'kind': kind,
        'label': _clampUtf8(
          vcLabel.isEmpty ? 'Visual Clip' : vcLabel,
          maxLabelBytes,
        ),
        'relativeMediaPath': vc['relativeMediaPath'],
        'mediaDurationMs': (vc['mediaDurationMs'] as num).toInt(),
        'width': 0,
        'height': 0,
        'fps': 30.0,
        'audioRate': 0.0,
        'channels': 0,
        'tracks': <String, Json>{},
        'createdAt': safeCreated,
        'origin': origin,
        'metadata': ?metadata,
      });

      final vcTimelineStart = (vc['timelineStartMs'] as num).toInt();
      final vcTimelineEnd = (vc['timelineEndMs'] as num).toInt();
      final vcSourceStart = (vc['sourceStartMs'] as num).toInt();
      var rangeCursor = 0;
      for (var rangeIndex = 0; rangeIndex < rawRanges.length; rangeIndex++) {
        final pair = rawRanges[rangeIndex];
        if (pair is! List || pair.length != 2) continue;
        final rangeStart = (pair[0] as num).toInt();
        final rangeEnd = (pair[1] as num).toInt();
        if (rangeEnd <= rangeStart) continue;
        final segStart = max(vcTimelineStart, rangeStart);
        final segEnd = min(vcTimelineEnd, rangeEnd);
        if (segEnd > segStart) {
          final offsetInClip = segStart - vcTimelineStart;
          final srcStart = vcSourceStart + offsetInClip;
          final srcEnd = srcStart + (segEnd - segStart);
          final tlStart = rangeCursor + (segStart - rangeStart);
          final tlEnd = rangeCursor + (segEnd - rangeStart);
          final overlayId = deterministicUuid(
            '$projectId:overlay:$vcId:$rangeIndex:$segStart-$segEnd',
          );
          migratedClips.add({
            'id': overlayId,
            'assetId': assetId,
            'track': 'overlay',
            'sourceStartMs': srcStart,
            'sourceEndMs': srcEnd,
            'timelineStartMs': tlStart,
            'timelineEndMs': tlEnd,
            'label': vcLabel.isEmpty ? null : _clampUtf8(vcLabel, maxLabelBytes),
            'groupId': null,
            'muted': vc['muted'] == true,
            'volume': (vc['volume'] as num?)?.toDouble() ?? 0.0,
            'fitMode': (vc['fitMode'] as String?) ?? 'fit',
            'layerOverride': null,
            'zIndex': 10,
            'placeholder': false,
          });
        }
        rangeCursor += rangeEnd - rangeStart;
      }
    }
  }

  project['version'] = 2;
  project['assets'] = migratedAssets;
  project['clips'] = migratedClips;
  project['groups'] = migratedGroups;
  _fillCollections(project);
  if (migratedClips.isNotEmpty) {
    project['editedDuration'] = timelineDurationOf(migratedClips);
  } else if (media.isEmpty) {
    project['editedDuration'] = 0;
  }
  return project;
}
