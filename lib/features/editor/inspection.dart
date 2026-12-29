import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../generated/recorder.g.dart';
import 'commands.dart';
import 'edit_model.dart';
import 'editor_controller.dart';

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

  int _sourceMsAt(int editedMs) =>
      isV2 ? editedMs : timeline.sourceAt(editedMs);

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
    if (e.project['flattened'] && source == 'webcam') {
      invalid('No separate webcam');
    }
    return e.api.sampleFrames(
      e.id,
      jsonEncode(state),
      source,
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
            'sourceMs': _sourceMsAt(times[i]),
            'actualTimebase': (a['source'] ?? 'composite') == 'composite'
                ? a['timelineMode'] ?? 'edited'
                : 'source',
            'width': item.width,
            'height': item.height,
          },
      ],
      '_images': blocks,
    };
  }

  Future<Json> sheet() async {
    final int columns = a['columns'] ?? 3, rows = a['rows'] ?? 3;
    final int w = a['maximumWidth'] ?? 320, h = a['maximumHeight'] ?? 180;
    if (columns * rows > 24 ||
        w * columns * h * rows > 8000000 ||
        w * columns > 8192 ||
        h * rows > 8192) {
      invalid('Reduce sheet size or page in batches of 24');
    }
    final times = samples(columns * rows);
    final items = await frames(times, width: w, height: h);
    final surface = _Surface(
      columns * w,
      (h + 22) * (items.length / columns).ceil(),
    );
    for (final (i, item) in items.indexed) {
      final x = (i % columns * w).toDouble(),
          y = (i ~/ columns * (h + 22)).toDouble();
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
      '_images': [await surface.finish()],
    };
  }

  Future<Json> graph(String kind) async {
    checkRange();
    final int w = a['width'] ?? 1200, h = a['height'] ?? 420;
    final editor = kind == 'get_editor_screenshot',
        wave = kind == 'get_waveform_image';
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
      for (final (i, key) in ['screen', 'camera'].indexed) {
        final f = state['layout'][key];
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
    final tracks = [
      if (!wave && !e.project['flattened']) 'V2 Webcam',
      if (!wave) 'V1 Screen',
      if (e.hasAudioTrack && a['includeWaveform'] != false) 'A1 Mic',
    ];
    final width = w - 100.0;
    final row = (h - top - 32) / max(1, tracks.length);
    double x(int ms) => 90 + width * (ms - start) / (end - start);
    for (int i = 0; i < width / 125; i++) {
      final time = start + ((end - start) * i / (width / 125)).round();
      surface.label(timestamp(time, precise: true), x(time), top + 4);
    }
    for (final (i, title) in tracks.indexed) {
      final y = top + 26 + i * row;
      surface.label(title, 6, y + 4);
      final audio = title.startsWith('A');
      canvas.drawRect(
        Rect.fromLTWH(90, y, width, row - 3),
        Paint()
          ..color = Color(
            audio
                ? 0xff16463d
                : title.startsWith('V2')
                ? 0xff594a71
                : 0xff284e74,
          ),
      );
      if (audio) {
        if (e.peaks.isEmpty) invalid('Waveform not ready or unavailable');
        for (var px = 0; px < width; px += 2) {
          final t = timeline.sourceAt(
            start + ((end - start) * px / width).floor(),
          );
          final v =
              e.peaks[min(
                e.peaks.length - 1,
                t * e.peaks.length ~/ e.project['duration'],
              )];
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
          track: title.startsWith('V2') ? 'webcam' : 'screen',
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

    int cursor = 0;
    if (a['includeCuts'] != false) {
      for (final r in timeline.ranges) {
        cursor += r.last - r.first;
        line(cursor, Colors.white70);
      }
    }
    if (a['includeMarkers'] != false) {
      for (final marker in state['markers'] ?? []) {
        final t = timeline.editedAt(marker['sourceMs']);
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
        e.markOut ?? timeline.duration,
        Colors.amber.withValues(alpha: .25),
      );
    }
    if (a['includePlayhead'] != false) line(e.position, Colors.redAccent);
    return {
      'startMs': start,
      'endMs': end,
      'tracks': tracks,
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
