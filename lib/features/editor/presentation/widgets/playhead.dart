import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../controllers/editor_controller.dart';

/// The playhead line and its cap, placed over a timeline of [pxPerMs].
///
/// The engine is only polled ten times a second, so while playing the position is
/// estimated for every frame in between. Each frame only moves this widget.
class PlayheadNeedle extends StatefulWidget {
  const PlayheadNeedle(
    this.editor, {
    super.key,
    required this.left,
    required this.pxPerMs,
    required this.capTop,
    required this.bottom,
    required this.color,
  });
  final EditorController editor;

  /// Where 0 ms is.
  final double left;
  final double pxPerMs, capTop, bottom;
  final Color color;

  @override
  State<PlayheadNeedle> createState() => _PlayheadNeedleState();
}

class _PlayheadNeedleState extends State<PlayheadNeedle>
    with SingleTickerProviderStateMixin {
  /// Never run further than this past a poll, in case the engine is stalled.
  static const _maxLeadMs = 250.0;

  /// A larger error than this is a jump and not a late or early poll.
  static const _snapMs = 300.0;
  static const _blendMs = 200.0;

  late final Ticker _ticker = createTicker(_tick);
  late final _shown = ValueNotifier(widget.editor.position.toDouble());
  bool _still = false;
  double _now = 0, _polledAt = 0, _error = 0, _speed = 1;
  int _polled = 0, _duration = 0;

  @override
  void initState() {
    super.initState();
    _listen(widget.editor);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    _sync();
  }

  @override
  void didUpdateWidget(PlayheadNeedle old) {
    super.didUpdateWidget(old);
    if (old.editor == widget.editor) return;
    _unlisten(old.editor);
    _listen(widget.editor);
    _ticker.stop();
    _sync();
  }

  @override
  void dispose() {
    _unlisten(widget.editor);
    _ticker.dispose();
    _shown.dispose();
    super.dispose();
  }

  void _listen(EditorController e) {
    e.addListener(_sync);
    e.playhead.addListener(_sync);
  }

  void _unlisten(EditorController e) {
    e.removeListener(_sync);
    e.playhead.removeListener(_sync);
  }

  void _sync() {
    final e = widget.editor;
    if (!e.playing || e.scrubbing || _still) {
      _ticker.stop();
      _shown.value = e.position.toDouble();
      return;
    }
    _duration = e.duration;
    if (_ticker.isActive && _polled == e.position) return;
    if (!_ticker.isActive) {
      _now = 0;
      _shown.value = e.position.toDouble();
      _ticker.start();
    }
    _polled = e.position;
    _polledAt = _now;
    _speed = e.speed;
    _error = _shown.value - _polled;
    if (_error.abs() > _snapMs * max(1, _speed)) {
      _error = 0;
      _shown.value = _polled.toDouble();
    }
  }

  void _tick(Duration elapsed) {
    // Dragging can start without a notification.
    if (widget.editor.scrubbing) return _sync();
    _now = elapsed.inMicroseconds / 1000;
    final since = _now - _polledAt;
    final estimate =
        _polled +
        min(since, _maxLeadMs) * _speed +
        _error * (1 - min(1, since / _blendMs));
    // When ahead of the engine, wait for it instead of stepping back.
    _shown.value = max(_shown.value, estimate).clamp(0, _duration).toDouble();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: ValueListenableBuilder(
        valueListenable: _shown,
        builder: (_, ms, child) => Transform.translate(
          offset: Offset(widget.left + ms * widget.pxPerMs, 0),
          child: child,
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              key: const ValueKey('playhead-needle'),
              left: -1,
              top: widget.capTop + 8,
              bottom: widget.bottom,
              width: 2.2,
              child: ColoredBox(color: widget.color),
            ),
            Positioned(
              left: -7,
              top: widget.capTop,
              width: 14,
              height: 13,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: widget.color,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(4),
                    bottom: Radius.circular(8),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
