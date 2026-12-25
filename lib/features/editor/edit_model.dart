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
