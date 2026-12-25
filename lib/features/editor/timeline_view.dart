import 'panels.dart';

import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../library/workspace.dart';
import 'edit_model.dart';
import 'editor_controller.dart';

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

  void scale(double value) {
    final e = widget.editor;
    final fraction = e.position / e.duration;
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
    final length = e.duration;
    final a = e.markIn ?? 0, b = e.markOut ?? length;
    final hasMarks = e.markIn != null || e.markOut != null;
    return Container(
      decoration: BoxDecoration(
        color: panel,
        borderRadius: cardRadius,
        border: Border.all(color: line),
      ),
      clipBehavior: Clip.antiAlias,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Column(
          children: [
            LayoutBuilder(
              builder: (context, barConstraints) {
                final controls = <Widget>[
                  tool('Maximize timeline', Icons.open_in_full, () {
                    e.view.maximized = e.view.maximized == 'timeline'
                        ? ''
                        : 'timeline';
                    e.refresh();
                  }),
                  tool(
                    'Add marker (M)',
                    Icons.bookmark_add_outlined,
                    () => e.markAt(e.position),
                  ),
                  tool('Mark in (I)', Icons.first_page, () => e.mark(true)),
                  tool('Mark out (O)', Icons.last_page, () => e.mark(false)),
                  tool(
                    'Split at playhead (⌘B)',
                    Icons.content_cut,
                    () => e.cut('split'),
                  ),
                  tool(
                    'Keep selected range',
                    Icons.crop,
                    hasMarks ? () => e.cut('trim') : null,
                  ),
                  tool(
                    'Delete selected range',
                    Icons.delete_outline,
                    hasMarks ? () => e.cut('delete') : null,
                  ),
                  tool('Reset all cuts', Icons.restore, () => e.cut('reset')),
                  tool('Clear selection', Icons.clear, hasMarks ? e.clear : null),
                  tool('Previous frame', Icons.skip_previous, () => e.step(-1)),
                  tool('Next frame', Icons.skip_next, () => e.step(1)),
                ];
                final zoomControls = <Widget>[
                  tool('Fit timeline', Icons.fit_screen, () => scale(1)),
                  tool(
                    'Zoom out',
                    Icons.remove,
                    zoom <= 1 ? null : () => scale(zoom / 2),
                  ),
                  Text('${zoom.round()}×'),
                  tool('Zoom in', Icons.add, () => scale(zoom * 2)),
                  tool(
                    'Zoom to frames',
                    Icons.view_week_outlined,
                    () => scale(maxZoom),
                  ),
                ];
                final label = hasMarks
                    ? '${timestamp(a, precise: true)} – ${timestamp(b, precise: true)}'
                    : 'Frame ${e.grid.index(e.position) + 1}   ·   Double-click a clip to select';
                if (barConstraints.maxWidth < 860) {
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ...controls,
                        const SizedBox(width: 8),
                        ...zoomControls,
                      ],
                    ),
                  );
                }
                return Row(
                  children: [
                    ...controls,
                    Expanded(
                      child: Text(
                        label,
                        style: const TextStyle(color: muted, fontSize: 12),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ...zoomControls,
                  ],
                );
              },
            ),
            Expanded(
              child: Row(
                children: [
                  TrackHeaders(e),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        viewport = constraints.maxWidth - 20;
                        maxZoom = max(
                          1,
                          length * e.grid.fps / 1000 * 24 / viewport,
                        );
                        zoom = min(zoom, maxZoom);
                        final width = viewport * zoom;
                        final count = max(1, (width / 115).ceil());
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
                        int time(double x) => ((x - 10) / width * length)
                            .round()
                            .clamp(0, length);
                        Widget handle(bool left) => Positioned(
                          left: x(left ? a : b),
                          top: 21,
                          bottom: 12,
                          width: 20,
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
                              onHorizontalDragCancel: () => e.scrubbing = false,
                              onHorizontalDragUpdate: (d) {
                                dragX += d.delta.dx;
                                final ms = e.grid.snap(
                                  time(dragX + 10),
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
                              child: Center(
                                child: Container(width: 7, color: Colors.amber),
                              ),
                            ),
                          ),
                        );
                        var cursor = 0;
                        final splits = <int>[];
                        for (final r in e.timeline.ranges) {
                          cursor += r[1] - r[0];
                          splits.add(cursor);
                        }
                        int snap(int ms) {
                          if (!e.view.snap) return ms;
                          for (final p in splits) {
                            if ((x(ms) - x(p)).abs() < 5) return p;
                          }
                          return ms;
                        }

                        final hasCamera = !e.project['flattened'];
                        final audio = e.project['channels'] > 0;
                        final row =
                            (constraints.maxHeight - 33 - (audio ? 26 : 0)) /
                            (hasCamera ? 2 : 1);
                        return Scrollbar(
                          controller: scroll,
                          thumbVisibility: true,
                          child: SingleChildScrollView(
                            controller: scroll,
                            scrollDirection: Axis.horizontal,
                            child: SizedBox(
                              width: width + 20,
                              height: constraints.maxHeight,
                              child: Stack(
                                children: [
                                  Positioned.fill(
                                    left: 10,
                                    right: 10,
                                    bottom: 12,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTapDown: (d) {
                                        e.select('layout');
                                        e.seek(
                                          snap(time(d.localPosition.dx + 10)),
                                        );
                                        if (e.view.tool == 'Razor') {
                                          e.cut('split');
                                        }
                                        if (e.view.tool == 'Trim') {
                                          e.mark(
                                            e.markIn == null ||
                                                e.markOut != null,
                                          );
                                        }
                                      },
                                      onDoubleTapDown: (d) {
                                        final pos = time(
                                          d.localPosition.dx + 10,
                                        );
                                        var start = 0;
                                        for (final end in splits) {
                                          if (pos < end || end == length) {
                                            e.markIn = start;
                                            e.markOut = end;
                                            e.select('layout');
                                            break;
                                          }
                                          start = end;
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
                                          e.seek(time(d.localPosition.dx + 10)),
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
                                            ((offset + viewport) / cell)
                                                    .ceil() +
                                                1,
                                          );
                                          final frameWidth =
                                              width *
                                              1000 /
                                              length /
                                              e.grid.fps;
                                          return Stack(
                                            children: [
                                              for (
                                                var i = first;
                                                i < last;
                                                i++
                                              ) ...[
                                                Positioned(
                                                  left: i * cell,
                                                  width: cell,
                                                  top: 0,
                                                  child: Text(
                                                    frameWidth >= 5
                                                        ? 'F ${e.grid.index(i * length ~/ count) + 1}'
                                                        : timestamp(
                                                            i * length ~/ count,
                                                            precise:
                                                                length / count <
                                                                1000,
                                                          ),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.clip,
                                                    style: const TextStyle(
                                                      fontSize: 10,
                                                      color: muted,
                                                    ),
                                                  ),
                                                ),
                                                Positioned(
                                                  left: i * cell,
                                                  width: cell,
                                                  top:
                                                      21 +
                                                      (hasCamera ? row : 0),
                                                  bottom: audio ? 26 : 0,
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
                                              if (hasCamera)
                                                Positioned(
                                                  left: offset,
                                                  width: viewport + 20,
                                                  top: 21,
                                                  height: row - 2,
                                                  child: ColoredBox(
                                                    color: const Color(
                                                      0xff554769,
                                                    ),
                                                    child: Align(
                                                      alignment:
                                                          Alignment.centerLeft,
                                                      child: Text(
                                                        '  V2    ${e.project["name"]}   ·   Webcam',
                                                        style: panelTitle,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              Positioned(
                                                left: offset,
                                                width: viewport + 20,
                                                top: 21 + (hasCamera ? row : 0),
                                                height: row - 2,
                                                child: DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    border: Border.all(
                                                      color: accent,
                                                    ),
                                                    color: const Color(
                                                      0x33287cca,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              if (audio)
                                                Positioned(
                                                  left: offset,
                                                  width: viewport + 20,
                                                  bottom: 0,
                                                  height: 26,
                                                  child: const ColoredBox(
                                                    color: Color(0xff173e33),
                                                  ),
                                                ),
                                              if (frameWidth >= 5)
                                                for (
                                                  var i = (offset / frameWidth)
                                                      .floor();
                                                  i * frameWidth <
                                                      min(
                                                        width,
                                                        offset + viewport + 20,
                                                      );
                                                  i++
                                                )
                                                  Positioned(
                                                    left: i * frameWidth,
                                                    top: 15,
                                                    bottom: 0,
                                                    child: Container(
                                                      width: 1,
                                                      color: Colors.white24,
                                                    ),
                                                  ),
                                              if (audio)
                                                Positioned(
                                                  left: offset,
                                                  width: viewport + 20,
                                                  height: 26,
                                                  bottom: 0,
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
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                  for (final marker in e.edit['markers'] ?? [])
                                    if (e.timeline.editedAt(
                                          marker['sourceMs'],
                                        ) !=
                                        null)
                                      Positioned(
                                        left: x(
                                          e.timeline.editedAt(
                                            marker['sourceMs'],
                                          )!,
                                        ),
                                        top: 0,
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
                                              Icons.bookmark,
                                              color: warn,
                                              size: 18,
                                            ),
                                          ),
                                        ),
                                      ),
                                  for (final end in splits.take(
                                    splits.length - 1,
                                  ))
                                    Positioned(
                                      left: 10 + x(end),
                                      top: 21,
                                      bottom: 12,
                                      child: IgnorePointer(
                                        child: Container(
                                          width: 2,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  if (e.previewEdit == null &&
                                      e.proposal != null)
                                    for (final (i, r)
                                        in e.proposal!.cuts.indexed)
                                      if (!e.proposal!.excluded.contains(i))
                                        Positioned(
                                          left: 10 + x(r.first),
                                          width: max(1, x(r.last) - x(r.first)),
                                          top: 21,
                                          bottom: 12,
                                          child: IgnorePointer(
                                            child: ColoredBox(
                                              color: Colors.deepOrange
                                                  .withValues(alpha: .46),
                                            ),
                                          ),
                                        ),
                                  if (hasMarks)
                                    Positioned(
                                      left: 10 + x(a),
                                      width: max(0, x(b) - x(a)),
                                      top: 21,
                                      bottom: 12,
                                      child: IgnorePointer(
                                        child: Container(
                                          decoration: BoxDecoration(
                                            color: Colors.amber.withValues(
                                              alpha: .18,
                                            ),
                                            border: Border.all(
                                              color: Colors.amber,
                                              width: 2,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  Positioned(
                                    left: 10 + x(e.position),
                                    top: 0,
                                    bottom: 12,
                                    child: IgnorePointer(
                                      child: Container(
                                        width: 2,
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          boxShadow: [
                                            BoxShadow(
                                              color: accent.withValues(
                                                alpha: 0.7,
                                              ),
                                              blurRadius: 6,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  handle(true),
                                  handle(false),
                                  Positioned(
                                    left: 4 + x(e.position),
                                    top: 0,
                                    child: IgnorePointer(
                                      child: Container(
                                        width: 14,
                                        height: 10,
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius:
                                              const BorderRadius.vertical(
                                                top: Radius.circular(3),
                                                bottom: Radius.circular(6),
                                              ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: accent.withValues(
                                                alpha: 0.5,
                                              ),
                                              blurRadius: 4,
                                            ),
                                          ],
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
    if (peaks.isEmpty) return;
    final paint = Paint()
      ..color = accent
      ..strokeWidth = 1.5;
    final length = timeline.duration;
    for (double i = 0; i < size.width; i += 3) {
      final time = timeline.sourceAt((length * (offset + i) / width).floor());
      final height = max(
        .5,
        sqrt(
              peaks[min(peaks.length - 1, time * peaks.length ~/ duration)] *
                  gain,
            ) *
            12,
      );
      canvas.drawLine(Offset(i, 13 - height), Offset(i, 13 + height), paint);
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
