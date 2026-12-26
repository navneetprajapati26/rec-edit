import 'dart:convert';
import 'dart:math';

typedef Json = Map<String, dynamic>;
Json clone(Json value) => jsonDecode(jsonEncode(value)) as Json;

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
      change((edit) => edit['layout'] = clone(layout));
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
  return {
    tutorial: base,
    'Full Screen with Webcam Overlay': full,
    'Screen Only': screen,
    'Webcam Only': camera,
    'Circular Webcam Overlay': circle,
    'Camera + Visual Slot (AI)': cameraVisualSlot,
    'Mobile Reels / Shorts (9:16)': reels,
  };
}

void resizeCanvas(Json layout, double width, double height) {
  for (final key in ['screen', 'camera']) {
    final frame = layout[key] as Json;
    for (final field in ['x', 'width']) {
      frame[field] *= width / layout['width'];
    }
    for (final field in ['y', 'height']) {
      frame[field] *= height / layout['height'];
    }
    for (final field in ['padding', 'radius', 'border']) {
      frame[field] *=
          min(width, height) /
          min(layout['width'] as num, layout['height'] as num);
    }
    if (frame['shape'] == 'circle') {
      frame['width'] = frame['height'] = min(
        frame['width'] as num,
        frame['height'] as num,
      );
    }
  }
  layout['width'] = width;
  layout['height'] = height;
}
