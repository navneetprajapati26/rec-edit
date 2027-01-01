import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../generated/recorder.g.dart';
import '../domain/commands.dart';
import '../domain/edit_model.dart';
import '../domain/track_model.dart';
import '../presentation/controllers/editor_controller.dart';

// Only encoded images cross Pigeon. A sheet is rendered from project data,
// never from desktop pixels or a screenshot of the Flutter window.
class Inspection {
  Inspection(this.e, Json inputState, this.a)
    : state = _prepareState(e, inputState),
      timeline = Timeline(inputState['ranges']),
      isV2 = _isV2Timeline(e, inputState);
  final EditorController e;
  final Json state, a;
  final Timeline timeline;
  final bool isV2;

  static bool _isV2Timeline(EditorController e, Json state) {
    final clips = state['clips'] is List ? state['clips'] as List : e.clips;
    final ranges = state['ranges'] is List ? state['ranges'] as List : const [];
    return e.isMultiClipProject && 
        (clips.isNotEmpty || ranges.isEmpty || e.isEmptyContainer);
  }

  static Json _prepareState(EditorController e, Json inputState) {
    final copy = clone(inputState);
    if (e.isMultiClipProject) {
      copy['assets'] ??= e.assets;
      copy['clips'] ??= e.clips;
      copy['tracks'] ??= e.tracks;
      copy['groups'] ??= e.groups;
    }
    return copy;
  }

  int get effectiveDuration {
    if (isV2) {
      final clips = state['clips'] is List ? clipsOf(state) : e.clips;
      return clips.isEmpty ? 0 : timelineDurationOf(clips);
    }
    return timeline.duration;
  }

  /// The clips a frame source stands for in a project with clips.
  String? _roleOf(String source) => switch (source) {
    'webcam' => 'camera',
    'screen' => _hasRole('screen') ? 'screen' : 'video',
    _ => null,
  };
  bool _hasRole(String role) =>
      clipsOf(state).any((c) => c['sourceRole'] == role);

  /// The asset and source time shown at [editedMs], or null in a gap.
  ({String? assetId, int sourceMs})? _shownAt(int editedMs) => isV2
      ? pictureSourceAt(
          state,
          editedMs,
          role: _roleOf(a['source'] ?? 'composite'),
        )
      : (assetId: null, sourceMs: timeline.sourceAt(editedMs));

  /// The timeline with only the clips of [role], each filling the canvas. Raw
  /// tracks exist for the first recording only; this works for every clip.
  Json _only(String role) {
    final shown = fullCanvasFrame(state['layout']);
    return {
      ...state,
      'clips': [
        for (final c in clipsOf(state))
          isAudioClip(c)
              ? c
              : {
                  ...c,
                  'layerOverride': {
                    ...shown,
                    'visible': c['sourceRole'] == role,
                  },
                },
      ],
      'tracks': [
        for (final t in tracksOf(state)) {...t, 'hidden': false, 'solo': false},
      ],
    };
  }

  int get start => a['startMs'] ?? 0;
  int get end => a['endMs'] ?? effectiveDuration;
  void checkRange() {
    if (effectiveDuration <= 0) invalid('Empty timeline');
    if (start >= end || end > effectiveDuration) {
      invalid('Range outside timeline');
    }
  }

  List<int> samples(int count) {
    checkRange();
    final int step = a['intervalMs'] ?? max(1, ((end - start) / count).ceil());
    return [
      for (int t = start; t < end && t < start + count * step; t += step) t,
    ];
  }

  Future<List<FrameSample>> frames(
    List<int> times, {
    String? track,
    int? width,
    int? height,
    bool measure = false,
  }) async {
    final String source = track ?? a['source'] ?? 'composite';
    if (times.any((t) => t < 0 || t >= effectiveDuration)) {
      invalid(
        'Frame outside timeline (effective duration: $effectiveDuration ms)',
      );
    }
    if (e.project['flattened'] == true && source == 'webcam') {
      invalid('No separate webcam');
    }
    final role = isV2 ? _roleOf(source) : null;
    if (role != null && !_hasRole(role)) {
      invalid('No $source clip on the timeline. Use source "composite".');
    }
    return e.api.sampleFrames(
      e.id,
      jsonEncode(role == null ? state : _only(role)),
      role == null ? source : 'composite',
      source == 'composite' || isV2
          ? times
          : times.map(timeline.sourceAt).toList(),
      width ?? a['maximumWidth'] ?? 960,
      height ?? a['maximumHeight'] ?? 720,
      a['imageFormat'] == 'png',
      (a['imageQuality'] ?? .85) + 0.0,
      measure,
    );
  }

  Future<Json> activity() async {
    final List<int> times = a['timestamps'] != null
        ? List<int>.from(a['timestamps'])
        : samples(a['maximumFrames'] ?? 120);
    if (times.length < 2) invalid('Select at least two sample positions');
    final items = await frames(times, width: 240, height: 136, measure: true);
    final cutoff = a['threshold'] ?? .008;
    return {
      'metric': 'mean absolute luma change / 255',
      'threshold': cutoff,
      'source': a['source'] ?? 'composite',
      'intervalMs': times[1] - times.first,
      'samples': [
        for (int i = 1; i < times.length; i++)
          {
            'startMs': times[i - 1],
            'endMs': times[i],
            'score': items[i].change,
            'static': items[i].change <= cutoff,
            'representativeMs': times[i],
          },
      ],
    };
  }

  Future<Json> images(List<int> times) async {
    final framesOut = await frames(times);
    final blocks = <Json>[];
    for (final (i, item) in framesOut.indexed) {
      if (a['includeEditingOverlays'] == true) {
        final surface = _Surface(item.width, item.height);
        await surface.image(item, surface.bounds);
        surface.label(timestamp(times[i], precise: true), 10, 10);
        blocks.add(await surface.finish());
      } else {
        blocks.add({
          'mimeType': a['imageFormat'] == 'png' ? 'image/png' : 'image/jpeg',
          'data': base64Encode(item.image),
        });
      }
    }
    return {
      'frames': [
        for (final (i, item) in framesOut.indexed)
          {
            'requestedMs': times[i],
            'actualMs': item.actualMs,
            'sourceMs': _shownAt(times[i])?.sourceMs,
            if (isV2) 'assetId': _shownAt(times[i])?.assetId,
            'actualTimebase': isV2 || (a['source'] ?? 'composite') == 'composite'
                ? a['timelineMode'] ?? 'edited'
                : 'source',
            'width': item.width,
            'height': item.height,
          },
      ],
      '_images': blocks,
    };
  }

  static const _sheetLabelHeight = 22;

  /// A contact sheet. `maximumWidth` and `maximumHeight` limit the whole image.
  Future<Json> sheet() async {
    final int columns = a['columns'] ?? 3, rows = a['rows'] ?? 3;
    if (columns * rows > 24) invalid('Page in batches of 24 frames');
    final times = samples(columns * rows);
    final usedColumns = min(columns, times.length);
    final usedRows = (times.length / columns).ceil();
    final int? maxWidth = a['maximumWidth'], maxHeight = a['maximumHeight'];
    final limited = maxWidth != null || maxHeight != null;
    final ratio =
        (state['layout']['width'] as num) / (state['layout']['height'] as num);
    // The room for one frame, without its label.
    final roomWidth = limited ? (maxWidth ?? 8192) / usedColumns : 320.0;
    final roomHeight = limited
        ? (maxHeight ?? 8192) / usedRows - _sheetLabelHeight
        : 180.0;
    var width = min(roomWidth, roomHeight * ratio);
    // Keeps the finished image under 8 million pixels.
    width = min(width, sqrt(8000000 / (usedColumns * usedRows) * ratio));
    final w = width.floor(), h = (width / ratio).floor();
    if (w < 48 || h < 32) {
      invalid('Frames would be too small. Use fewer columns and rows, or a larger sheet');
    }
    final items = await frames(times, width: w, height: h);
    final surface = _Surface(
      usedColumns * w,
      (h + _sheetLabelHeight) * usedRows,
    );
    for (final (i, item) in items.indexed) {
      final x = (i % columns * w).toDouble(),
          y = (i ~/ columns * (h + _sheetLabelHeight)).toDouble();
      await surface.image(
        item,
        Rect.fromLTWH(x, y, w.toDouble(), h.toDouble()),
      );
      surface.label(timestamp(times[i], precise: true), x + 4, y + h + 2);
    }
    return {
      'timestamps': times,
      'actualMs': [for (final item in items) item.actualMs],
      'columns': columns,
      'width': surface.w,
      'height': surface.h,
      'cellWidth': w,
      'cellHeight': h,
      '_images': [await surface.finish()],
    };
  }

  /// The tracks a drawing shows, from front to back, with their frame source.
  List<({String title, String? source})> _drawnTracks({
    required bool pictures,
    required bool sound,
  }) {
    final recorded = e.project['trackIDs'];
    final hasCamera = isV2
        ? _hasRole('camera')
        : e.project['flattened'] != true &&
              (recorded is! Map ||
                  recorded.isEmpty ||
                  recorded.containsKey('camera'));
    final hasScreen =
        !isV2 &&
            (recorded is! Map ||
                recorded.isEmpty ||
                recorded.containsKey('screen') ||
                !hasCamera) ||
        isV2 && _hasRole('screen');
    final names = [
      if (isV2 && _hasRole('video'))
        ('Video', hasScreen ? 'composite' : 'screen'),
      if (hasCamera) ('Webcam', 'webcam'),
      if (hasScreen) ('Screen', 'screen'),
    ];
    return [
      if (pictures)
        for (final (i, (name, source)) in names.indexed)
          (title: 'V${names.length - i} $name', source: source),
      if (sound) (title: isV2 ? 'A1 Sound' : 'A1 Mic', source: null),
    ];
  }

  bool get _hasSound => isV2 ? _sounds.isNotEmpty : e.hasAudioTrack;
  List<Json> get _sounds =>
      soundClipsOf(tracksOf(state), clipsOf(state), assetsOf(state));

  /// The peak at an edited time, or null when no peaks can be read. A recording's
  /// peaks cover its source. With clips each asset has its own, which also fits an
  /// edit that is not saved yet.
  Future<double Function(int editedMs)?> _soundLevels() async {
    double at(List<double> peaks, int ms, int length) =>
        peaks[(ms * peaks.length ~/ length).clamp(0, peaks.length - 1)];
    if (!isV2) {
      final length = (e.project['duration'] as num?)?.toInt() ?? 0;
      if (e.peaks.isEmpty || length <= 0) return null;
      return (ms) => at(e.peaks, timeline.sourceAt(ms), length);
    }
    final sounds = _sounds;
    final assets = {
      for (final asset in assetsOf(state)) asset['id'] as String: asset,
    };
    final peaks = <String, List<double>>{};
    for (final assetId in {for (final c in sounds) c['assetId'] as String}) {
      try {
        peaks[assetId] = await e.api.getAssetWaveform(e.id, assetId);
      } catch (_) {
        // Its part of the drawing stays flat.
      }
    }
    if (peaks.values.every((v) => v.isEmpty)) return null;
    return (ms) {
      var level = 0.0;
      for (final c in sounds) {
        final int start = c['timelineStartMs'];
        final own = peaks[c['assetId']] ?? const [];
        if (own.isEmpty || ms < start || ms >= c['timelineEndMs']) continue;
        final int source = c['sourceStartMs'] + ms - start;
        final int length = assets[c['assetId']]!['mediaDurationMs'];
        level = max(level, at(own, source, length) * (c['volume'] as num));
      }
      return level;
    };
  }

  Future<Json> graph(String kind) async {
    checkRange();
    final int w = a['width'] ?? 1200, h = a['height'] ?? 420;
    final editor = kind == 'get_editor_screenshot',
        wave = kind == 'get_waveform_image';
    if (wave && !_hasSound) {
      invalid('There is no sound: the timeline has no unmuted audio');
    }
    final sound = _hasSound && a['includeWaveform'] != false;
    final levels = sound ? await _soundLevels() : null;
    if (wave && levels == null) {
      invalid('Waveform not ready or unavailable. Try again in a moment');
    }
    final surface = _Surface(w, h);
    final canvas = surface.canvas;
    final double top = editor ? h * .56 : 0;
    if (editor) {
      final t = min(e.position, max(0, effectiveDuration - 1));
      final frame = (await frames(
        [t],
        width: (w * .7).round(),
        height: top.floor(),
      )).first;
      await surface.image(frame, Rect.fromLTWH(0, 0, w * .7, top));
      surface.label('PROGRAM    ${timestamp(t, precise: true)}', w * .71, 10);
      final boxes = {
        for (final key in ['screen', 'camera'])
          if (!isV2)
            key: state['layout'][key]
          else if (pictureClipsAt(tracksOf(state), clipsOf(state), t)
                  .where((c) => c['sourceRole'] == key)
                  .lastOrNull
              case final clip?)
            key: resolveClipFrame(clip, tracksOf(state), state['layout']),
      };
      for (final (i, MapEntry(:key, value: f)) in boxes.entries.indexed) {
        surface.label(
          '$key   ${f["width"].round()} × ${f["height"].round()}',
          w * .71,
          40 + i * 42.0,
        );
        surface.label(
          'X ${f["x"].round()}   Y ${f["y"].round()}',
          w * .71,
          56 + i * 42.0,
        );
      }
    }
    final tracks = _drawnTracks(pictures: !wave, sound: sound);
    final width = w - 100.0;
    final row = (h - top - 32) / max(1, tracks.length);
    double x(int ms) => 90 + width * (ms - start) / (end - start);
    for (int i = 0; i < width / 125; i++) {
      final time = start + ((end - start) * i / (width / 125)).round();
      surface.label(timestamp(time, precise: true), x(time), top + 4);
    }
    for (final (i, (:title, :source)) in tracks.indexed) {
      final y = top + 26 + i * row;
      surface.label(title, 6, y + 4);
      final audio = source == null;
      canvas.drawRect(
        Rect.fromLTWH(90, y, width, row - 3),
        Paint()
          ..color = Color(
            audio
                ? 0xff16463d
                : source == 'webcam'
                ? 0xff594a71
                : 0xff284e74,
          ),
      );
      if (audio) {
        if (levels == null) {
          surface.label('Waveform not ready', 96, y + row / 2 - 8);
          continue;
        }
        for (var px = 0; px < width; px += 2) {
          final v = levels(start + ((end - start) * px / width).floor());
          final d = sqrt(v) * row * .46;
          canvas.drawLine(
            Offset(90.0 + px, y + row / 2 - d),
            Offset(90.0 + px, y + row / 2 + d),
            Paint()..color = const Color(0xff72dbb0),
          );
        }
      } else if (a['includeThumbnails'] != false) {
        final times = samples(min(10, max(1, width ~/ 120)));
        final items = await frames(
          times,
          track: source,
          width: 160,
          height: 100,
        );
        for (final (j, item) in items.indexed) {
          await surface.image(
            item,
            Rect.fromLTWH(x(times[j]), y, width / items.length, row - 4),
          );
        }
      }
    }
    void line(int t, Color color) {
      if (t < start || t > end) return;
      canvas.drawLine(
        Offset(x(t), top + 22),
        Offset(x(t), h.toDouble()),
        Paint()
          ..color = color
          ..strokeWidth = 2,
      );
    }

    void shade(int a, int b, Color color) {
      if (b <= start || a >= end) return;
      canvas.drawRect(
        Rect.fromLTRB(x(max(a, start)), top + 24, x(min(b, end)), h.toDouble()),
        Paint()..color = color,
      );
    }

    if (a['includeCuts'] != false) {
      var cursor = 0;
      final cuts = isV2
          ? {
              for (final c in clipsOf(state)) ...[
                c['timelineStartMs'] as int,
                c['timelineEndMs'] as int,
              ],
            }
          : {for (final r in timeline.ranges) cursor += r.last - r.first};
      for (final cut in cuts) {
        line(cut, Colors.white70);
      }
    }
    if (a['includeMarkers'] != false) {
      for (final marker in state['markers'] ?? []) {
        final int? t = isV2
            ? marker['sourceMs']
            : timeline.editedAt(marker['sourceMs']);
        if (t != null) line(t, Colors.amber);
      }
    }
    if (a['includeSilenceSuggestions'] != false) {
      for (final r in e.operation?.result?['sections'] ?? []) {
        shade(
          r['editedCut'][0],
          r['editedCut'][1],
          Colors.orange.withValues(alpha: .2),
        );
      }
      for (final r in e.proposal?.cuts ?? <List<int>>[]) {
        shade(r.first, r.last, Colors.deepOrange.withValues(alpha: .28));
      }
    }
    if (e.markIn != null || e.markOut != null) {
      shade(
        e.markIn ?? 0,
        e.markOut ?? effectiveDuration,
        Colors.amber.withValues(alpha: .25),
      );
    }
    if (a['includePlayhead'] != false) line(e.position, Colors.redAccent);
    return {
      'startMs': start,
      'endMs': end,
      'tracks': [for (final t in tracks) t.title],
      if (sound && levels == null) 'waveform': 'not ready',
      if (!_hasSound) 'waveform': 'no unmuted audio',
      'width': w,
      'height': h,
      'timeOriginX': 90,
      'pixelsPerMs': width / (end - start),
      '_images': [await surface.finish()],
    };
  }
}

class _Surface {
  _Surface(this.w, this.h) {
    canvas.drawColor(const Color(0xff181818), BlendMode.src);
  }
  final int w, h;
  final recorder = ui.PictureRecorder();
  late final canvas = Canvas(recorder);
  Rect get bounds => Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
  void label(String text, double x, double y) {
    final p = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          fontFamily: 'Menlo',
          fontSize: 11,
          color: Colors.white,
          backgroundColor: Color(0xc0181818),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    p.paint(canvas, Offset(x, y));
    p.dispose();
  }

  Future<void> image(FrameSample item, Rect box) async {
    final codec = await ui.instantiateImageCodec(item.image);
    final image = (await codec.getNextFrame()).image;
    paintImage(canvas: canvas, rect: box, image: image, fit: BoxFit.contain);
    image.dispose();
    codec.dispose();
  }

  Future<Json> finish() async {
    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    picture.dispose();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return {
      'mimeType': 'image/png',
      'data': base64Encode(bytes!.buffer.asUint8List()),
    };
  }
}
