import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../library/workspace.dart';
import 'edit_model.dart';
import 'editor_controller.dart';
import 'panels.dart';

String _shortDuration(int ms) {
  final totalSec = (ms / 1000).round();
  final h = totalSec ~/ 3600;
  final m = (totalSec % 3600) ~/ 60;
  final s = totalSec % 60;
  if (h > 0) return '${h}h ${m}m';
  if (m > 0) return '${m}m ${s}s';
  if (ms < 10000) return '${(ms / 1000).toStringAsFixed(1)}s';
  return '${s}s';
}

String _rulerLabel(int ms, int totalMs) {
  if (ms == 0) return '0';
  final secs = ms ~/ 1000;
  if (totalMs < 10000) return '${(ms / 1000).toStringAsFixed(1)}s';
  final m = secs ~/ 60;
  final s = (secs % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

class TimelineView extends StatefulWidget {
  const TimelineView(this.editor, {super.key});
  final EditorController editor;
  @override
  State<TimelineView> createState() => _TimelineViewState();
}

class _TimelineViewState extends State<TimelineView> {
  final scroll = ScrollController();
  double zoom = 1;
  int? lastPosition;
  double dragX = 0;
  double viewport = 1;
  double maxZoom = 1;
  String? _camCacheKey;
  List<Uint8List> _camFrames = const [];
  String? _draggingVisualClipId;
  String _visualDragMode = '';
  Json? _originVisualClip;
  double _visualDragDx = 0;
  int _visualMinStart = 0;
  int _visualMaxEnd = 0;

  void _startVisualDrag(EditorController e, Json clip, String mode) {
    if (e.blocked) return;
    final clipId = clip['id'] as String;
    final origStart = clip['timelineStartMs'] as int;
    final origEnd = clip['timelineEndMs'] as int;
    final projectDuration = (e.project['duration'] as int?) ?? e.duration;
    var minStart = 0;
    var maxEnd = projectDuration;
    for (final other in visualClipsOf(e.edit)) {
      if (other['id'] == clipId) continue;
      final otherStart = other['timelineStartMs'] as int;
      final otherEnd = other['timelineEndMs'] as int;
      if (otherEnd <= origStart && otherEnd > minStart) {
        minStart = otherEnd;
      }
      if (otherStart >= origEnd && otherStart < maxEnd) {
        maxEnd = otherStart;
      }
    }
    e.history.begin();
    e.selectedVisualClipId = clipId;
    e.select('visualClip');
    _draggingVisualClipId = clipId;
    _visualDragMode = mode;
    _originVisualClip = clone(clip);
    _visualDragDx = 0;
    _visualMinStart = minStart;
    _visualMaxEnd = maxEnd;
  }

  void _updateVisualDrag(
    EditorController e,
    double deltaDx,
    double width,
    int editedLength,
  ) {
    final clipId = _draggingVisualClipId;
    final origin = _originVisualClip;
    if (clipId == null || origin == null || width <= 0) return;
    _visualDragDx += deltaDx;
    final deltaMs = (_visualDragDx / width * editedLength).round();
    final origStart = origin['timelineStartMs'] as int;
    final origEnd = origin['timelineEndMs'] as int;
    final origSourceStart = origin['sourceStartMs'] as int;
    final origSourceEnd = origin['sourceEndMs'] as int;
    final mediaDuration = origin['mediaDurationMs'] as int;
    final span = origEnd - origStart;
    final sourceSpan = origSourceEnd - origSourceStart;
    final minClipMs = max(1, min(100, min(span, sourceSpan)));

    if (_visualDragMode == 'move') {
      final maxStart = max(_visualMinStart, _visualMaxEnd - span);
      final newStart = (origStart + deltaMs).clamp(_visualMinStart, maxStart);
      e.updateVisualClip(clipId, (c) {
        c['timelineStartMs'] = newStart;
        c['timelineEndMs'] = newStart + span;
      });
    } else if (_visualDragMode == 'left') {
      final minDelta = max(_visualMinStart - origStart, -origSourceStart);
      final maxDelta = min(span, sourceSpan) - minClipMs;
      final d = deltaMs.clamp(minDelta, max(minDelta, maxDelta));
      e.updateVisualClip(clipId, (c) {
        c['timelineStartMs'] = origStart + d;
        c['sourceStartMs'] = origSourceStart + d;
      });
    } else if (_visualDragMode == 'right') {
      final minDelta = -(min(span, sourceSpan) - minClipMs);
      final maxDelta = min(
        _visualMaxEnd - origEnd,
        mediaDuration - origSourceEnd,
      );
      final d = deltaMs.clamp(min(minDelta, maxDelta), maxDelta);
      e.updateVisualClip(clipId, (c) {
        c['timelineEndMs'] = origEnd + d;
        c['sourceEndMs'] = origSourceEnd + d;
      });
    }
  }

  void _endVisualDrag(EditorController e) {
    if (_draggingVisualClipId == null) return;
    _draggingVisualClipId = null;
    _originVisualClip = null;
    _visualDragMode = '';
    _visualDragDx = 0;
    e.history.end();
    e.refresh();
  }

  void _ensureCameraFrames(EditorController e, int desiredCount) {
    if (e.project['flattened'] == true) return;
    final sampleCount = desiredCount.clamp(4, 24);
    final key = '${e.id}|${e.token}|$sampleCount|${e.duration}';
    if (_camCacheKey == key) return;
    _camCacheKey = key;
    final length = max(1, e.duration);
    final times = [
      for (var i = 0; i < sampleCount; i++)
        e.timeline.sourceAt(
          min(length - 1, ((i + 0.5) * length / sampleCount).floor()),
        ),
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _camCacheKey != key) return;
      _loadCameraFrames(e, key, times);
    });
  }

  Future<void> _loadCameraFrames(
    EditorController e,
    String key,
    List<int> times,
  ) async {
    try {
      final samples = await e.api.sampleFrames(
        e.id,
        jsonEncode(e.edit),
        'webcam',
        times,
        160,
        120,
        false,
        0.72,
        false,
      );
      if (!mounted || _camCacheKey != key) return;
      setState(() {
        _camFrames = [for (final s in samples) s.image];
      });
    } catch (_) {
      if (!mounted || _camCacheKey != key) return;
      setState(() => _camFrames = const []);
    }
  }

  void scale(double value) {
    final e = widget.editor;
    final fraction = e.duration == 0 ? 0.0 : e.position / e.duration;
    final anchor = (fraction * viewport * zoom - scroll.offset).clamp(
      0,
      viewport,
    );
    setState(() {
      zoom = value.clamp(1, maxZoom);
      e.token++;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients) return;
      scroll.jumpTo(
        (fraction * viewport * zoom - anchor).clamp(
          0,
          scroll.position.maxScrollExtent,
        ),
      );
    });
  }

  int get token => widget.editor.token;

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.editor;
    final length = max(1, e.duration);
    final a = e.markIn ?? 0, b = e.markOut ?? length;
    final hasMarks = e.markIn != null || e.markOut != null;

    // Build discrete clip segments (in edited ms) from retained ranges.
    final segments = <(int start, int end)>[];
    var cursor = 0;
    for (final r in e.timeline.ranges) {
      final segLen = r[1] - r[0];
      if (segLen > 0) {
        segments.add((cursor, cursor + segLen));
        cursor += segLen;
      }
    }
    final splits = [for (final s in segments) s.$2];

    return Container(
      decoration: BoxDecoration(
        color: panel,
        borderRadius: cardRadius,
        border: Border.all(color: line),
      ),
      clipBehavior: Clip.antiAlias,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      child: Column(
        children: [
          // Clean Clipchamp-inspired toolbar: Cut tool first, simple & scannable.
          LayoutBuilder(
            builder: (context, barConstraints) {
              final primary = <Widget>[
                // Prominent Cut / Split tool (scissors)
                Container(
                  decoration: BoxDecoration(
                    color: elevated,
                    borderRadius: radius,
                    border: Border.all(color: line),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      tool(
                        'Split at playhead (⌘B)',
                        Icons.content_cut_rounded,
                        () => e.cut('split'),
                        color: textPrimary,
                      ),
                      if (hasMarks) ...[
                        Container(width: 1, height: 18, color: line),
                        tool(
                          'Delete selected range',
                          Icons.delete_outline_rounded,
                          () => e.cut('delete'),
                          color: recordRed,
                        ),
                        tool(
                          'Keep selected range',
                          Icons.crop_rounded,
                          () => e.cut('trim'),
                          color: accent,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                tool('Mark in (I)', Icons.first_page_rounded, () => e.mark(true)),
                tool('Mark out (O)', Icons.last_page_rounded, () => e.mark(false)),
                tool(
                  'Clear selection',
                  Icons.clear_rounded,
                  hasMarks ? e.clear : null,
                ),
                tool(
                  'Add marker (M)',
                  Icons.bookmark_add_outlined,
                  () => e.markAt(e.position),
                ),
                tool(
                  'Add visual clip',
                  Icons.video_call_outlined,
                  e.blocked ? null : () => e.importVisualClip(),
                  color: accent,
                ),
                tool('Previous frame', Icons.skip_previous_rounded, () => e.step(-1)),
                tool('Next frame', Icons.skip_next_rounded, () => e.step(1)),
                if (segments.length > 1 || e.duration != e.project['duration'])
                  tool(
                    'Reset all cuts',
                    Icons.restore_rounded,
                    () => e.cut('reset'),
                  ),
              ];
              final zoomControls = <Widget>[
                if (barConstraints.maxWidth >= 860)
                  tool('Maximize timeline', Icons.open_in_full_rounded, () {
                    e.view.maximized = e.view.maximized == 'timeline'
                        ? ''
                        : 'timeline';
                    e.refresh();
                  }),
                tool('Fit timeline', Icons.fit_screen_rounded, () => scale(1)),
                tool(
                  'Zoom out',
                  Icons.remove_rounded,
                  zoom <= 1 ? null : () => scale(zoom / 2),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    '${zoom.round()}×',
                    style: const TextStyle(fontSize: 11, color: muted),
                  ),
                ),
                tool('Zoom in', Icons.add_rounded, () => scale(zoom * 2)),
                tool(
                  'Zoom to frames',
                  Icons.view_week_outlined,
                  () => scale(maxZoom),
                ),
              ];
              if (barConstraints.maxWidth < 860) {
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ...primary,
                      const SizedBox(width: 10),
                      ...zoomControls,
                    ],
                  ),
                );
              }
              return Row(
                children: [
                  ...primary,
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        hasMarks
                            ? '${timestamp(a, precise: true)} – ${timestamp(b, precise: true)}'
                            : '${segments.length} ${segments.length == 1 ? "clip" : "clips"}  ·  Tap a clip or cut with scissors',
                        style: const TextStyle(color: muted, fontSize: 11),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  ...zoomControls,
                ],
              );
            },
          ),
          const SizedBox(height: 6),
          // Timeline body: compact track header rail + Clipchamp-style rounded clip canvas.
          Expanded(
            child: Row(
              children: [
                TrackHeaders(e),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final pad = 16.0;
                      viewport = max(40, constraints.maxWidth - pad * 2);
                      maxZoom = max(
                        1,
                        length * e.grid.fps / 1000 * 24 / viewport,
                      );
                      zoom = min(zoom, maxZoom);
                      final width = viewport * zoom;
                      final count = max(1, (width / 110).ceil());
                      double x(int ms) => ms / length * width;

                      if (lastPosition != e.position &&
                          !e.scrubbing &&
                          scroll.hasClients) {
                        final playhead = x(e.position);
                        if (playhead < scroll.offset ||
                            playhead > scroll.offset + viewport) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (!mounted || !scroll.hasClients) return;
                            scroll.jumpTo(
                              (playhead - viewport * .25).clamp(
                                0,
                                scroll.position.maxScrollExtent,
                              ),
                            );
                          });
                        }
                      }
                      lastPosition = e.position;

                      int time(double localX) =>
                          ((localX - pad) / width * length)
                              .round()
                              .clamp(0, length);

                      int snap(int ms) {
                        if (!e.view.snap) return ms;
                        for (final p in splits) {
                          if ((x(ms) - x(p)).abs() < 6) return p;
                        }
                        return ms;
                      }

                      // Clipchamp-style thick rounded pill trim handles with white vertical grip bar.
                      // Positioned flush inside the selected clip border so they never cover adjacent clips.
                      Widget pillHandle(bool left, {bool visible = true}) =>
                          Positioned(
                            left: pad + x(left ? a : b) - (left ? 0 : 12),
                            top: 26,
                            bottom: 10,
                            width: visible ? 12 : 16,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.resizeLeftRight,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onHorizontalDragStart: (_) {
                                  e.scrubbing = true;
                                  dragX = x(left ? a : b);
                                  e.select('layout');
                                },
                                onHorizontalDragEnd: (_) => e.scrubbing = false,
                                onHorizontalDragCancel: () =>
                                    e.scrubbing = false,
                                onHorizontalDragUpdate: (d) {
                                  dragX += d.delta.dx;
                                  final ms = e.grid.snap(
                                    time(dragX + pad),
                                    length,
                                  );
                                  if (left) {
                                    e.markIn = ms.clamp(
                                      0,
                                      max(0, e.grid.time(e.grid.index(b) - 1)),
                                    );
                                  } else {
                                    e.markOut = ms.clamp(
                                      min(
                                        length,
                                        e.grid.time(e.grid.index(a) + 1),
                                      ),
                                      length,
                                    );
                                  }
                                  e.seek(
                                    left
                                        ? e.markIn!
                                        : max(
                                            0,
                                            e.grid.time(
                                              e.grid.index(e.markOut!) - 1,
                                            ),
                                          ),
                                  );
                                },
                                child: visible
                                    ? Container(
                                        decoration: BoxDecoration(
                                          color: accent,
                                          borderRadius:
                                              BorderRadius.horizontal(
                                                left: Radius.circular(
                                                  left ? 10 : 2,
                                                ),
                                                right: Radius.circular(
                                                  left ? 2 : 10,
                                                ),
                                              ),
                                        ),
                                        child: Center(
                                          child: Container(
                                            width: 2.2,
                                            height: 22,
                                            decoration: const BoxDecoration(
                                              color: Colors.white,
                                              borderRadius: pillRadius,
                                            ),
                                          ),
                                        ),
                                      )
                                    : const SizedBox.expand(),
                              ),
                            ),
                          );

                      final hasCamera = e.project['flattened'] != true;
                      final cameraOnly = isCameraOnlyProject(e.project);
                      final visualClips = visualClipsOf(e.edit);
                      final visibleVisuals = visualClipsOverlappingEditedRange(
                        visualClips,
                        e.timeline,
                      );
                      final hasAudio = (e.project['channels'] ?? 0) > 0;
                      const rulerH = 26.0;
                      const gap = 6.0;
                      final audioH = hasAudio ? 28.0 : 0.0;
                      final videoAvail = max(
                        48.0,
                        constraints.maxHeight -
                            rulerH -
                            10 -
                            audioH -
                            (hasCamera ? gap : 0) -
                            (hasAudio ? gap : 0),
                      );
                      final camH = hasCamera ? videoAvail * 0.44 : 0.0;
                      final screenH =
                          hasCamera ? videoAvail * 0.56 : videoAvail;
                      final screenTop = rulerH + (hasCamera ? camH + gap : 0);

                      final majorTicks = max(2, (width / 120).floor());
                      final dotTicks = majorTicks * 2;
                      final durationLabel = _shortDuration(b - a);
                      final pillEstWidth = max(44.0, durationLabel.length * 7.5 + 18);
                      final pillLeft = (pad + (x(a) + x(b)) / 2 - pillEstWidth / 2)
                          .clamp(pad, max(pad, width + pad - pillEstWidth))
                          .toDouble();
                      final pillLocalLeft = pillLeft - pad;
                      final pillLocalRight = pillLocalLeft + pillEstWidth;

                      return Scrollbar(
                        controller: scroll,
                        thumbVisibility: true,
                        child: SingleChildScrollView(
                          controller: scroll,
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: width + pad * 2,
                            height: constraints.maxHeight,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                // Main gesture surface (tap to seek/cut, double-tap to select clip, drag to scrub)
                                Positioned.fill(
                                  left: pad,
                                  right: pad,
                                  bottom: 10,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTapDown: (d) {
                                      final pos = snap(
                                        time(d.localPosition.dx + pad),
                                      );
                                      e.select('layout');
                                      e.seek(pos);
                                      if (e.view.tool == 'Razor') {
                                        e.cut('split');
                                      } else if (e.view.tool == 'Trim') {
                                        e.mark(
                                          e.markIn == null || e.markOut != null,
                                        );
                                      }
                                    },
                                    onDoubleTapDown: (d) {
                                      final pos = time(
                                        d.localPosition.dx + pad,
                                      );
                                      for (final seg in segments) {
                                        if (pos >= seg.$1 && pos <= seg.$2) {
                                          e.markIn = seg.$1;
                                          e.markOut = seg.$2;
                                          e.select('layout');
                                          e.refresh();
                                          break;
                                        }
                                      }
                                    },
                                    onDoubleTap: () {},
                                    onHorizontalDragStart: (_) {
                                      e.select('layout');
                                      e.scrubbing = true;
                                    },
                                    onHorizontalDragCancel: () =>
                                        e.scrubbing = false,
                                    onHorizontalDragUpdate: (d) =>
                                        e.seek(time(d.localPosition.dx + pad)),
                                    onHorizontalDragEnd: (_) =>
                                        e.scrubbing = false,
                                    child: ListenableBuilder(
                                      listenable: scroll,
                                      builder: (_, _) {
                                        final offset = scroll.hasClients
                                            ? scroll.offset
                                            : 0.0;
                                        final cell = width / count;
                                        final first = max(
                                          0,
                                          (offset / cell).floor() - 1,
                                        );
                                        final last = min(
                                          count,
                                          ((offset + viewport) / cell).ceil() +
                                              1,
                                        );

                                        return Stack(
                                          children: [
                                            // Minimal Clipchamp-style ruler with subtle dots (hide ticks covered by floating duration pill)
                                            for (
                                              var i = 0;
                                              i <= dotTicks;
                                              i++
                                            )
                                              if (!hasMarks ||
                                                  ((i / dotTicks) * width) <
                                                      pillLocalLeft - 22 ||
                                                  ((i / dotTicks) * width) >
                                                      pillLocalRight + 10)
                                                Positioned(
                                                  left:
                                                      (i / dotTicks) * width -
                                                      (i % 2 == 0 ? 0 : 2),
                                                  top: i % 2 == 0 ? 3 : 9,
                                                  child: i % 2 == 0
                                                      ? Text(
                                                          _rulerLabel(
                                                            (i / dotTicks *
                                                                    length)
                                                                .round(),
                                                            length,
                                                          ),
                                                          style:
                                                              const TextStyle(
                                                                fontSize: 10,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w500,
                                                                color: muted,
                                                                fontFeatures: [
                                                                  FontFeature.tabularFigures(),
                                                                ],
                                                              ),
                                                        )
                                                      : Container(
                                                          width: 3,
                                                          height: 3,
                                                          decoration:
                                                              const BoxDecoration(
                                                                color: line,
                                                                shape: BoxShape
                                                                    .circle,
                                                              ),
                                                        ),
                                                ),

                                            // Rounded webcam filmstrip clip pills (top row)
                                            if (hasCamera) ...[
                                              Builder(
                                                builder: (_) {
                                                  _ensureCameraFrames(
                                                    e,
                                                    count,
                                                  );
                                                  return const SizedBox.shrink();
                                                },
                                              ),
                                              for (final (idx, seg)
                                                  in segments.indexed)
                                                Positioned(
                                                  left:
                                                      x(seg.$1) +
                                                      (idx == 0 ? 0 : 2),
                                                  width: max(
                                                    6,
                                                    x(seg.$2) -
                                                        x(seg.$1) -
                                                        (idx == 0 ? 0 : 2) -
                                                        (idx ==
                                                                segments
                                                                        .length -
                                                                    1
                                                            ? 0
                                                            : 2),
                                                  ),
                                                  top: rulerH,
                                                  height: camH,
                                                  child: ClipRRect(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          10,
                                                        ),
                                                    child: DecoratedBox(
                                                      decoration: BoxDecoration(
                                                        color: const Color(
                                                          0xff231f3a,
                                                        ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              10,
                                                            ),
                                                        border: Border.all(
                                                          color: const Color(
                                                            0xff4f467a,
                                                          ),
                                                        ),
                                                      ),
                                                      child: Stack(
                                                        fit: StackFit.expand,
                                                        children: [
                                                          if (_camFrames
                                                              .isNotEmpty)
                                                            for (
                                                              var k = 0;
                                                              k <
                                                                  _camFrames
                                                                      .length;
                                                              k++
                                                            )
                                                              Positioned(
                                                                left:
                                                                    k *
                                                                        (width /
                                                                            _camFrames
                                                                                .length) -
                                                                    x(seg.$1),
                                                                width:
                                                                    (width /
                                                                        _camFrames
                                                                            .length) +
                                                                    1,
                                                                top: 0,
                                                                bottom: 0,
                                                                child: Image.memory(
                                                                  _camFrames[k],
                                                                  fit: BoxFit
                                                                      .cover,
                                                                  gaplessPlayback:
                                                                      true,
                                                                  errorBuilder:
                                                                      (
                                                                        _,
                                                                        _,
                                                                        _,
                                                                      ) => const SizedBox.shrink(),
                                                                ),
                                                              ),
                                                          if (x(seg.$2) -
                                                                  x(seg.$1) >
                                                              42)
                                                            Positioned(
                                                              left: 8,
                                                              top: 0,
                                                              bottom: 0,
                                                              child: Center(
                                                                child: Container(
                                                                  padding:
                                                                      const EdgeInsets.all(
                                                                        4,
                                                                      ),
                                                                  decoration: BoxDecoration(
                                                                    color: appBackground
                                                                        .withValues(
                                                                          alpha:
                                                                              0.72,
                                                                        ),
                                                                    borderRadius:
                                                                        BorderRadius.circular(
                                                                          6,
                                                                        ),
                                                                  ),
                                                                  child: Icon(
                                                                    e.edit['muted'] ==
                                                                            true
                                                                        ? Icons
                                                                              .volume_off_rounded
                                                                        : Icons
                                                                              .volume_up_rounded,
                                                                    size: 13,
                                                                    color:
                                                                        textPrimary,
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                            ],

                                            // Rounded screen filmstrip clip pills (main row)
                                            if (cameraOnly &&
                                                visualClips.isEmpty)
                                              Positioned(
                                                left: 0,
                                                width: width,
                                                top: screenTop,
                                                height: screenH,
                                                child: DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    color: secondary.withValues(
                                                      alpha: 0.45,
                                                    ),
                                                    border: Border.all(
                                                      color: line,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          10,
                                                        ),
                                                  ),
                                                  child: const Center(
                                                    child: Text(
                                                      'No screen track yet — add visual clips to populate this lane',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        color: muted,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              )
                                            else if (cameraOnly)
                                              Positioned(
                                                left: 0,
                                                width: width,
                                                top: screenTop,
                                                height: screenH,
                                                child: DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    color: secondary.withValues(
                                                      alpha: 0.45,
                                                    ),
                                                    border: Border.all(
                                                      color: line,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          10,
                                                        ),
                                                  ),
                                                ),
                                              )
                                            else
                                              for (final (idx, seg)
                                                  in segments.indexed)
                                                Positioned(
                                                  left:
                                                      x(seg.$1) +
                                                      (idx == 0 ? 0 : 2),
                                                  width: max(
                                                    6,
                                                    x(seg.$2) -
                                                        x(seg.$1) -
                                                        (idx == 0 ? 0 : 2) -
                                                        (idx ==
                                                                segments
                                                                        .length -
                                                                    1
                                                            ? 0
                                                            : 2),
                                                  ),
                                                  top: screenTop,
                                                  height: screenH,
                                                  child: ClipRRect(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          10,
                                                        ),
                                                    child: DecoratedBox(
                                                      decoration: BoxDecoration(
                                                        color: secondary,
                                                        border: Border.all(
                                                          color: line,
                                                        ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              10,
                                                            ),
                                                      ),
                                                      child: Stack(
                                                        fit: StackFit.expand,
                                                        children: [
                                                          for (
                                                            var i = first;
                                                            i < last;
                                                            i++
                                                          )
                                                            Positioned(
                                                              left:
                                                                  i * cell -
                                                                  x(seg.$1),
                                                              width: cell,
                                                              top: 0,
                                                              bottom: 0,
                                                              child: Thumbnail(
                                                                e.api,
                                                                e.id,
                                                                key: ValueKey(
                                                                  '$token-$i-$count',
                                                                ),
                                                                token: token,
                                                                time: min(
                                                                  length - 1,
                                                                  ((i + .5) *
                                                                          length /
                                                                          count)
                                                                      .floor(),
                                                                ),
                                                              ),
                                                            ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),

                                            // Rounded audio waveform clip pills (matching splits across all tracks)
                                            if (hasAudio) ...[
                                              for (final (idx, seg)
                                                  in segments.indexed)
                                                Positioned(
                                                  left:
                                                      x(seg.$1) +
                                                      (idx == 0 ? 0 : 2),
                                                  width: max(
                                                    6,
                                                    x(seg.$2) -
                                                        x(seg.$1) -
                                                        (idx == 0 ? 0 : 2) -
                                                        (idx ==
                                                                segments
                                                                        .length -
                                                                    1
                                                            ? 0
                                                            : 2),
                                                  ),
                                                  bottom: 0,
                                                  height: audioH,
                                                  child: Container(
                                                    decoration: BoxDecoration(
                                                      color: const Color(
                                                        0xff102c25,
                                                      ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            8,
                                                          ),
                                                      border: Border.all(
                                                        color: const Color(
                                                          0xff1f5c4c,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              Positioned(
                                                left: offset,
                                                width: viewport + pad,
                                                bottom: 0,
                                                height: audioH,
                                                child: CustomPaint(
                                                  painter: WavePainter(
                                                    e.peaks,
                                                    e.timeline,
                                                    e.project['duration'],
                                                    e.edit['muted']
                                                        ? 0
                                                        : (e.edit['volume']
                                                                  as num)
                                                              .toDouble(),
                                                    offset,
                                                    width,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        );
                                      },
                                    ),
                                  ),
                                ),

                                // Silence proposal highlights
                                if (e.previewEdit == null && e.proposal != null)
                                  for (final (i, r) in e.proposal!.cuts.indexed)
                                    if (!e.proposal!.excluded.contains(i))
                                      Positioned(
                                        left: pad + x(r.first),
                                        width: max(2, x(r.last) - x(r.first)),
                                        top: rulerH,
                                        bottom: 10,
                                        child: IgnorePointer(
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: warn.withValues(
                                                alpha: 0.28,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                              border: Border.all(
                                                color: warn.withValues(
                                                  alpha: 0.65,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),

                                // Timeline markers
                                for (final marker in e.edit['markers'] ?? [])
                                  if (e.timeline.editedAt(marker['sourceMs']) !=
                                      null)
                                    Positioned(
                                      left:
                                          pad +
                                          x(
                                            e.timeline.editedAt(
                                              marker['sourceMs'],
                                            )!,
                                          ) -
                                          8,
                                      top: 2,
                                      child: GestureDetector(
                                        onTap: () => e.seek(
                                          e.timeline.editedAt(
                                            marker['sourceMs'],
                                          )!,
                                        ),
                                        onSecondaryTap: () =>
                                            applyMarker(e, marker['id']),
                                        child: Tooltip(
                                          message: marker['label'],
                                          child: const Icon(
                                            Icons.bookmark_rounded,
                                            color: warn,
                                            size: 16,
                                          ),
                                        ),
                                      ),
                                    ),

                                // Selected clip rounded border + floating duration pill (Clipchamp style!)
                                if (hasMarks) ...[
                                  Positioned(
                                    left: pad + x(a),
                                    width: max(0, x(b) - x(a)),
                                    top: rulerH,
                                    bottom: 10,
                                    child: IgnorePointer(
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: accent.withValues(alpha: 0.14),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                          border: Border.all(
                                            color: accent,
                                            width: 2.5,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    left: pillLeft,
                                    top: 0,
                                    child: IgnorePointer(
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 9,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xff1b2b4c),
                                          borderRadius: pillRadius,
                                          border: Border.all(
                                            color: accent.withValues(
                                              alpha: 0.75,
                                            ),
                                          ),
                                        ),
                                        child: Text(
                                          durationLabel,
                                          style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xffdce7ff),
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],

                                // Non-destructive visual / AI overlay clips in the Screen/Visuals lane
                                for (final clip in visibleVisuals)
                                  Builder(
                                    key: ValueKey(
                                      '${clip['id']}-${clip['segmentSourceStartMs']}-${clip['segmentSourceEndMs']}',
                                    ),
                                    builder: (_) {
                                      final clipId = clip['id'] as String;
                                      final isSelected =
                                          e.selected == 'visualClip' &&
                                          e.selectedVisualClipId == clipId;
                                      final isAi =
                                          clip['origin'] == 'ai_generated';
                                      final isMuted = clip['muted'] == true;
                                      final label =
                                          (clip['label'] as String?) ??
                                          'Visual clip';
                                      final editedStart =
                                          clip['editedStartMs'] as int;
                                      final editedEnd =
                                          clip['editedEndMs'] as int;
                                      final segSourceStart =
                                          clip['segmentSourceStartMs'] as int;
                                      final segSourceEnd =
                                          clip['segmentSourceEndMs'] as int;
                                      final clipStart =
                                          clip['timelineStartMs'] as int;
                                      final clipEnd =
                                          clip['timelineEndMs'] as int;
                                      final canTrimLeft =
                                          segSourceStart == clipStart;
                                      final canTrimRight =
                                          segSourceEnd == clipEnd;
                                      final rawLeft = pad + x(editedStart);
                                      final rawRight = pad + x(editedEnd);
                                      final maxRight = pad + width;
                                      final clipWidth = min(
                                        width,
                                        max(12.0, rawRight - rawLeft),
                                      );
                                      final clipLeft = rawLeft
                                          .clamp(
                                            pad,
                                            max(pad, maxRight - clipWidth),
                                          )
                                          .toDouble();
                                      final baseColor = isAi
                                          ? const Color(0xff1e3a5f)
                                          : const Color(0xff123c42);
                                      final borderColor = isSelected
                                          ? (isAi
                                                ? const Color(0xff60a5fa)
                                                : const Color(0xff2dd4bf))
                                          : (isAi
                                                ? const Color(0xff3b82f6)
                                                : const Color(0xff14b8a6));
                                      final showHandles = clipWidth >= 24;
                                      final handleW = showHandles ? 7.0 : 0.0;
                                      return Positioned(
                                        left: clipLeft,
                                        width: clipWidth,
                                        top: screenTop + 3,
                                        height: max(20.0, screenH - 6),
                                        child: Container(
                                          decoration: BoxDecoration(
                                            color: baseColor.withValues(
                                              alpha: 0.92,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                            border: Border.all(
                                              color: borderColor,
                                              width: isSelected ? 2 : 1.2,
                                            ),
                                          ),
                                          clipBehavior: Clip.antiAlias,
                                          child: Row(
                                            children: [
                                              if (showHandles && canTrimLeft)
                                                MouseRegion(
                                                  cursor: SystemMouseCursors
                                                      .resizeLeftRight,
                                                  child: GestureDetector(
                                                    behavior: HitTestBehavior
                                                        .opaque,
                                                    onHorizontalDragStart: (_) =>
                                                        _startVisualDrag(
                                                          e,
                                                          clip,
                                                          'left',
                                                        ),
                                                    onHorizontalDragUpdate: (d) =>
                                                        _updateVisualDrag(
                                                          e,
                                                          d.delta.dx,
                                                          width,
                                                          length,
                                                        ),
                                                    onHorizontalDragEnd: (_) =>
                                                        _endVisualDrag(e),
                                                    onHorizontalDragCancel: () =>
                                                        _endVisualDrag(e),
                                                    child: SizedBox(
                                                      width: handleW,
                                                      height: double.infinity,
                                                      child: Center(
                                                        child: Container(
                                                          width: 2,
                                                          height: 14,
                                                          decoration: BoxDecoration(
                                                            color: borderColor,
                                                            borderRadius:
                                                                pillRadius,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              Expanded(
                                                child: MouseRegion(
                                                  cursor: SystemMouseCursors
                                                      .grab,
                                                  child: GestureDetector(
                                                    behavior: HitTestBehavior
                                                        .opaque,
                                                    onTap: () {
                                                      e.selectedVisualClipId =
                                                          clipId;
                                                      e.select('visualClip');
                                                    },
                                                    onHorizontalDragStart: (_) =>
                                                        _startVisualDrag(
                                                          e,
                                                          clip,
                                                          'move',
                                                        ),
                                                    onHorizontalDragUpdate: (d) =>
                                                        _updateVisualDrag(
                                                          e,
                                                          d.delta.dx,
                                                          width,
                                                          length,
                                                        ),
                                                    onHorizontalDragEnd: (_) =>
                                                        _endVisualDrag(e),
                                                    onHorizontalDragCancel: () =>
                                                        _endVisualDrag(e),
                                                    child: Padding(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 5,
                                                          ),
                                                      child: Row(
                                                        children: [
                                                          if (isAi &&
                                                              clipWidth >= 46)
                                                            Container(
                                                              margin:
                                                                  const EdgeInsets.only(
                                                                    right: 4,
                                                                  ),
                                                              padding:
                                                                  const EdgeInsets.symmetric(
                                                                    horizontal:
                                                                        4,
                                                                    vertical: 1,
                                                                  ),
                                                              decoration: BoxDecoration(
                                                                color: const Color(
                                                                  0xff3b82f6,
                                                                ),
                                                                borderRadius:
                                                                    BorderRadius.circular(
                                                                      4,
                                                                    ),
                                                              ),
                                                              child: const Text(
                                                                'AI',
                                                                style: TextStyle(
                                                                  fontSize: 8,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w700,
                                                                  color: Colors
                                                                      .white,
                                                                ),
                                                              ),
                                                            ),
                                                          if (clipWidth >= 28)
                                                            Expanded(
                                                              child: Text(
                                                                label,
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style: const TextStyle(
                                                                  fontSize: 10,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600,
                                                                  color:
                                                                      textPrimary,
                                                                ),
                                                              ),
                                                            ),
                                                          if (isMuted &&
                                                              clipWidth >= 56)
                                                            const Padding(
                                                              padding:
                                                                  EdgeInsets.only(
                                                                    left: 3,
                                                                  ),
                                                              child: Icon(
                                                                Icons
                                                                    .volume_off_rounded,
                                                                size: 11,
                                                                color: muted,
                                                              ),
                                                            ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              if (showHandles && canTrimRight)
                                                MouseRegion(
                                                  cursor: SystemMouseCursors
                                                      .resizeLeftRight,
                                                  child: GestureDetector(
                                                    behavior: HitTestBehavior
                                                        .opaque,
                                                    onHorizontalDragStart: (_) =>
                                                        _startVisualDrag(
                                                          e,
                                                          clip,
                                                          'right',
                                                        ),
                                                    onHorizontalDragUpdate: (d) =>
                                                        _updateVisualDrag(
                                                          e,
                                                          d.delta.dx,
                                                          width,
                                                          length,
                                                        ),
                                                    onHorizontalDragEnd: (_) =>
                                                        _endVisualDrag(e),
                                                    onHorizontalDragCancel: () =>
                                                        _endVisualDrag(e),
                                                    child: SizedBox(
                                                      width: handleW,
                                                      height: double.infinity,
                                                      child: Center(
                                                        child: Container(
                                                          width: 2,
                                                          height: 14,
                                                          decoration: BoxDecoration(
                                                            color: borderColor,
                                                            borderRadius:
                                                                pillRadius,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),

                                // Pill trim handles (visible when range/clip selected; invisible edge-drag targets otherwise)
                                pillHandle(true, visible: hasMarks),
                                pillHandle(false, visible: hasMarks),

                                // Crisp Clipchamp-style playhead needle + shield cap
                                Positioned(
                                  left: pad + x(e.position) - 1,
                                  top: 12,
                                  bottom: 8,
                                  child: IgnorePointer(
                                    child: Container(
                                      width: 2.2,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: pad + x(e.position) - 7,
                                  top: 4,
                                  child: IgnorePointer(
                                    child: Container(
                                      width: 14,
                                      height: 13,
                                      decoration: const BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.vertical(
                                          top: Radius.circular(4),
                                          bottom: Radius.circular(8),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class WavePainter extends CustomPainter {
  WavePainter(
    this.peaks,
    this.timeline,
    this.duration,
    this.gain,
    this.offset,
    this.width,
  );
  final List<double> peaks;
  final Timeline timeline;
  final int duration;
  final double gain, offset, width;
  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty || width <= 0 || duration <= 0) return;
    final paint = Paint()
      ..color = success
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final length = timeline.duration;
    if (length <= 0) return;
    for (double i = 4; i < size.width - 4; i += 4) {
      final time = timeline.sourceAt((length * (offset + i) / width).floor());
      final idx = min(peaks.length - 1, time * peaks.length ~/ duration);
      final height = max(1.0, sqrt(peaks[idx] * gain) * (size.height * 0.42));
      final mid = size.height / 2;
      canvas.drawLine(Offset(i, mid - height), Offset(i, mid + height), paint);
    }
  }

  @override
  bool shouldRepaint(WavePainter old) =>
      offset != old.offset ||
      width != old.width ||
      peaks != old.peaks ||
      old.gain != gain ||
      old.timeline.duration != timeline.duration;
}
