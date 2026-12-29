import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/media_widgets.dart';
import '../library/workspace.dart';
import 'edit_model.dart';
import 'editor_controller.dart';
import 'panels.dart';
import 'preset_dialog.dart';
import 'track_header.dart';
import 'track_model.dart';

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
  const TimelineView(
    this.editor, {
    super.key,
    this.onCopyAiPrompt,
    this.presets,
  });
  final EditorController editor;

  /// Layouts offered while there are no tracks. Defaults to the built-in ones.
  final Map<String, Json>? presets;
  final VoidCallback? onCopyAiPrompt;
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
  String? _v2MediaCacheProjectId;
  final Map<String, Future<String?>> _assetThumbCache = {};
  final Map<String, Future<List<double>>> _assetWaveformCache = {};
  String? _draggingVisualClipId;
  String _visualDragMode = '';
  Json? _originVisualClip;
  double _visualDragDx = 0;
  int _visualMinStart = 0;
  int _visualMaxEnd = 0;

  // Phase 10 v2 multi-clip drag state
  String? _draggingClipId;
  String _clipDragMode = ''; // 'move', 'left', 'right'
  Json? _originClip;
  List<Json>? _originGroupMembers;
  int? _snapGuideMs;

  // While a clip is dragged the scale stays fixed, so that the clip follows the
  // pointer, and the lanes grow to the right as needed.
  double? _dragScale; // Pixels per millisecond.
  int _dragContentMs = 0;
  Offset _dragStart = Offset.zero, _dragPointer = Offset.zero;
  double _dragStartScroll = 0;
  Timer? _dragScroll;

  // A move is only shown until the clip is dropped.
  int _moveDelta = 0;
  int _dragRevision = 0;
  List<Json>? _placed;

  /// Set for the one frame in which a drop is laid out, to animate it.
  bool _settling = false;
  static const _slide = Duration(milliseconds: 180);
  String? _hoveredDropTrack;
  Json? _hoveredAsset;
  bool _multiSelectMode = false;

  // Track list: headers and lanes scroll together.
  static const _rulerH = 24.0, _lanesBottomPad = 8.0, _windowStep = 400.0;
  final _headerScroll = ScrollController(), _laneScroll = ScrollController();
  final _headerViewKey = GlobalKey(), _lanesKey = GlobalKey();

  /// Scroll position in steps of [_windowStep], so clips are only rebuilt when
  /// others may have come into view.
  final _window = ValueNotifier((0, 0));
  String? _reorderId, _resizeTrackId;
  int? _reorderGap;
  Offset _reorderPointer = Offset.zero;
  Timer? _reorderScroll;
  double _resizeHeight = 0;

  // Trackpad & touchscreen pinch-to-zoom state
  double? _panZoomStartZoom;
  bool _panZoomActive = false;
  final Map<int, Offset> _touchPointers = {};
  double? _touchStartDistance;
  double? _touchStartZoom;
  double? _pendingScrollOffset;
  bool _scrollSyncScheduled = false;

  bool get _isPinching => _panZoomActive || _touchPointers.length >= 2;

  String _formatZoomLabel(double value) => (value - value.round()).abs() < 0.05
      ? '${value.round()}×'
      : '${value.toStringAsFixed(1)}×';

  bool get _isAdditivePressed {
    final kb = HardwareKeyboard.instance;
    return kb.isMetaPressed || kb.isControlPressed || kb.isShiftPressed;
  }

  List<int> _snapTargets(
    EditorController e, {
    Set<String> excludeClipIds = const {},
  }) {
    final targets = <int>[0, e.position];
    for (final c in e.clips) {
      if (excludeClipIds.contains(c['id'])) continue;
      targets.add(c['timelineStartMs'] as int);
      targets.add(c['timelineEndMs'] as int);
    }
    return targets;
  }

  (int ms, int? guide) _snapMs(
    EditorController e,
    int candidateMs,
    double width,
    int totalLength, {
    Set<String> excludeClipIds = const {},
  }) {
    if (!e.view.snap || width <= 0 || totalLength <= 0) {
      return (candidateMs, null);
    }
    final thresholdMs = max(1, (8.0 / width * totalLength).round());
    int? best;
    var bestDist = thresholdMs + 1;
    for (final target in _snapTargets(e, excludeClipIds: excludeClipIds)) {
      final dist = (candidateMs - target).abs();
      if (dist <= thresholdMs && dist < bestDist) {
        best = target;
        bestDist = dist;
      }
    }
    return best != null ? (best, best) : (candidateMs, null);
  }

  void _startClipDrag(
    EditorController e,
    Json clip,
    String mode,
    Offset pointer,
    double scale,
    int contentDuration,
  ) {
    if (e.blocked || _draggingClipId != null) return;
    final clipId = clip['id'] as String;
    if (!e.selectedClipIds.contains(clipId)) {
      e.selectClip(clipId, show: false);
    }
    e.history.begin();
    final gid = mode == 'move' ? clip['groupId'] as String? : null;
    setState(() {
      _draggingClipId = clipId;
      _clipDragMode = mode;
      _originClip = clone(clip);
      _originGroupMembers = [
        for (final c in e.clips)
          if (c['id'] == clipId || (gid != null && c['groupId'] == gid)) c,
      ];
      _snapGuideMs = null;
      _dragScale = scale;
      _dragContentMs = contentDuration;
      _dragStart = _dragPointer = pointer;
      _dragStartScroll = scroll.hasClients ? scroll.offset : 0;
      _dragRevision = e.revision;
      _moveDelta = 0;
      _placed = null;
    });
  }

  void _updateClipDrag(EditorController e, Offset pointer) {
    if (_draggingClipId == null) return;
    _dragPointer = pointer;
    _applyClipDrag(e);
    _autoScrollDrag(e);
  }

  /// Scrolls sideways while the pointer is held near an edge of the lanes.
  void _autoScrollDrag(EditorController e) {
    double speed() {
      final box = scroll.hasClients
          ? scroll.position.context.notificationContext?.findRenderObject()
          : null;
      if (box is! RenderBox) return 0;
      const edge = 36.0;
      final x = box.globalToLocal(_dragPointer).dx;
      // Only in the direction of the drag, as a clip may be held at an edge.
      if (_dragPointer.dx > _dragStart.dx && x > box.size.width - edge) {
        return min(edge, x - box.size.width + edge) / 3;
      }
      if (_dragPointer.dx < _dragStart.dx && x < edge) {
        return -min(edge, edge - x) / 3;
      }
      return 0;
    }

    if (speed() == 0) {
      _dragScroll?.cancel();
      _dragScroll = null;
      return;
    }
    _dragScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted || _draggingClipId == null || !scroll.hasClients) return;
      final target = (scroll.offset + speed()).clamp(
        0.0,
        scroll.position.maxScrollExtent,
      );
      if (target == scroll.offset) return;
      scroll.jumpTo(target);
      _applyClipDrag(e);
    });
  }

  void _applyClipDrag(EditorController e) {
    final clipId = _draggingClipId;
    final origin = _originClip;
    final members = _originGroupMembers;
    final scale = _dragScale;
    if (clipId == null || origin == null || members == null || scale == null) {
      return;
    }
    final scrolled = scroll.hasClients ? scroll.offset - _dragStartScroll : 0;
    final rawDeltaMs =
        ((_dragPointer.dx - _dragStart.dx + scrolled) / scale).round();
    final origStart = origin['timelineStartMs'] as int;
    final origEnd = origin['timelineEndMs'] as int;
    final width = _dragContentMs * scale;

    int? guide;
    int end;
    if (_clipDragMode == 'move') {
      final movingIds = {for (final m in members) m['id'] as String};
      final minOrigStart = members
          .map((m) => m['timelineStartMs'] as int)
          .reduce(min);
      var desiredDelta = max(rawDeltaMs, -minOrigStart);
      final snapped = _snapMs(
        e,
        origStart + desiredDelta,
        width,
        _dragContentMs,
        excludeClipIds: movingIds,
      );
      desiredDelta = max(snapped.$1 - origStart, -minOrigStart);
      guide = snapped.$2;
      if (guide == null) {
        final snappedEnd = _snapMs(
          e,
          origEnd + desiredDelta,
          width,
          _dragContentMs,
          excludeClipIds: movingIds,
        );
        if (snappedEnd.$2 != null) {
          desiredDelta = max(snappedEnd.$1 - origEnd, -minOrigStart);
          guide = snappedEnd.$2;
        }
      }
      _moveDelta = desiredDelta;
      final clips = e.clips;
      final moved = [
        for (final c in clips)
          movingIds.contains(c['id'])
              ? {...c, 'timelineStartMs': (c['timelineStartMs'] as int) + 1}
              : c,
      ];
      final locked = e.lockedTrackError(moved);
      final placed = locked != null
          ? null
          : moveClipsPast(
              clips,
              movingIds,
              desiredDelta,
              lockedTrackIds: {
                for (final t in e.tracks)
                  if (t['locked'] == true) (t['id'] as String).toLowerCase(),
              },
            );
      final problem =
          locked ??
          (placed == null ? 'A clip in the way is linked to a locked track.' : null);
      if (locked != null) _moveDelta = 0;
      if (placed != null) _placed = placed;
      if (e.error != problem) {
        e.error = problem;
        e.refresh();
      }
      end = max(
        timelineDurationOf(_placed ?? clips),
        members.map((m) => m['timelineEndMs'] as int).reduce(max) + _moveDelta,
      );
    } else {
      final left = _clipDragMode == 'left';
      final snapped = _snapMs(
        e,
        (left ? origStart : origEnd) + rawDeltaMs,
        width,
        _dragContentMs,
        excludeClipIds: {clipId},
      );
      guide = snapped.$2;
      e.trimClip(
        clipId,
        newTimelineStartMs: left ? snapped.$1 : null,
        newTimelineEndMs: left ? null : snapped.$1,
      );
      end = timelineDurationOf(e.clips);
    }
    setState(() {
      _snapGuideMs = guide;
      // In large steps, so that the ruler does not slide all the time.
      final step = max(1, (viewport / 2 / scale).round());
      while (_dragContentMs < end + step ~/ 4) {
        _dragContentMs += step;
      }
    });
  }

  void _endClipDrag(EditorController e) {
    if (_draggingClipId == null) return;
    final scale = _dragScale!;
    // An undo in the middle of a drag wins over the drop.
    final placed = e.revision == _dragRevision ? _placed : null;
    final moved = _clipDragMode == 'move';
    if (moved && placed != null) e.placeClips(placed);
    setState(() {
      _clearClipDrag();
      _settling = moved;
      // Keep the scale, so that a clip dropped past the end stays in place.
      zoom = max(1, _contentMs(e) * scale / viewport);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _settling = false);
    e.history.end();
    e.refresh();
  }

  void _clearClipDrag() {
    _dragScroll?.cancel();
    _dragScroll = null;
    _draggingClipId = null;
    _clipDragMode = '';
    _originClip = null;
    _originGroupMembers = null;
    _snapGuideMs = null;
    _dragScale = null;
    _placed = null;
    _moveDelta = 0;
  }

  /// The time the lanes cover when nothing is dragged.
  static int _contentMs(EditorController e) =>
      max(10000, max(e.duration, timelineDurationOf(e.clips)));

  Future<void> _showClipMenu(
    BuildContext context,
    Offset globalPos,
    EditorController e,
    Json clip,
  ) async {
    final clipId = clip['id'] as String;
    if (!e.selectedClipIds.contains(clipId)) {
      e.selectClip(clipId, show: false);
    }
    final groupId = clip['groupId'] as String?;
    final isAudio = isAudioClip(clip);
    final isHidden = !isAudio && EditorController.isClipHidden(clip);
    final canGroup = e.selectedClipIds.length >= 2;
    final canPickToGroup = e.clips.length >= 2;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        globalPos.dx,
        globalPos.dy,
        globalPos.dx + 1,
        globalPos.dy + 1,
      ),
      items: [
        const PopupMenuItem(
          value: 'split',
          child: Row(
            children: [
              Icon(Icons.content_cut_rounded, size: 16),
              SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Split at playhead',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'duplicate',
          child: Row(
            children: [
              Icon(Icons.copy_rounded, size: 16),
              SizedBox(width: 8),
              Flexible(
                child: Text('Duplicate', overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'earlier',
          child: Row(
            children: [
              Icon(Icons.arrow_back_rounded, size: 16),
              SizedBox(width: 8),
              Flexible(
                child: Text('Move earlier', overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'later',
          child: Row(
            children: [
              Icon(Icons.arrow_forward_rounded, size: 16),
              SizedBox(width: 8),
              Flexible(
                child: Text('Move later', overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
        if (canGroup)
          PopupMenuItem(
            value: 'group',
            child: Row(
              children: [
                const Icon(Icons.link_rounded, size: 16),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Group selected (${e.selectedClipIds.length})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        if (canPickToGroup)
          const PopupMenuItem(
            value: 'group_with',
            child: Row(
              children: [
                Icon(Icons.add_link_rounded, size: 16),
                SizedBox(width: 8),
                Flexible(
                  child: Text('Group with…', overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
        if (groupId != null)
          const PopupMenuItem(
            value: 'ungroup',
            child: Row(
              children: [
                Icon(Icons.link_off_rounded, size: 16),
                SizedBox(width: 8),
                Flexible(
                  child: Text('Ungroup', overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
        if (!isAudio)
          PopupMenuItem(
            value: 'toggle_visibility',
            child: Row(
              children: [
                Icon(
                  isHidden
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 16,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    isHidden ? 'Show clip' : 'Hide clip',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        if (widget.onCopyAiPrompt != null)
          const PopupMenuItem(
            value: 'prompt',
            child: Row(
              children: [
                Icon(Icons.auto_awesome_outlined, size: 16),
                SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Copy AI Prompt',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'remove',
          child: Row(
            children: [
              Icon(Icons.delete_outline_rounded, size: 16, color: recordRed),
              SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Remove from timeline',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: recordRed),
                ),
              ),
            ],
          ),
        ),
      ],
    );
    if (action == null) return;
    switch (action) {
      case 'split':
        e.splitClipAtPlayhead(clipId: clipId);
      case 'duplicate':
        e.duplicateClip(clipId);
      case 'earlier':
        e.reorderClip(clipId, -1);
      case 'later':
        e.reorderClip(clipId, 1);
      case 'group':
        if (context.mounted) {
          await groupClipsWithConflictCheck(context, e);
        }
      case 'group_with':
        if (context.mounted) {
          await showGroupClipsDialog(
            context,
            e,
            initialClipIds: e.selectedClipIds.isNotEmpty
                ? e.selectedClipIds
                : [clipId],
          );
        }
      case 'ungroup':
        if (groupId != null) e.ungroupClips(groupId);
      case 'toggle_visibility':
        e.setClipVisibility(clipId, isHidden);
      case 'prompt':
        widget.onCopyAiPrompt?.call();
      case 'remove':
        e.removeClip(clipId, deleteWholeGroup: false);
    }
  }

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
    if (e.project['flattened'] == true || e.timeline.ranges.isEmpty) return;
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

  void _scheduleScrollSync(double targetOffset) {
    _pendingScrollOffset = targetOffset;
    if (_scrollSyncScheduled) return;
    _scrollSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollSyncScheduled = false;
      final target = _pendingScrollOffset;
      _pendingScrollOffset = null;
      if (!mounted || target == null || !scroll.hasClients) return;
      scroll.jumpTo(target.clamp(0.0, scroll.position.maxScrollExtent));
    });
  }

  void _zoomAtViewportX(double value, double localX, {required double pad}) {
    if (viewport <= 0 || maxZoom <= 1.0 || _dragScale != null) return;
    final currentZoom = zoom.clamp(1.0, maxZoom);
    final nextZoom = value.clamp(1.0, maxZoom);
    if ((nextZoom - currentZoom).abs() < 0.0001) return;
    final currentOffset = scroll.hasClients ? scroll.offset : 0.0;
    final anchor = (localX - pad).clamp(0.0, viewport);
    final contentWidth = viewport * currentZoom;
    final fraction = contentWidth <= 0
        ? 0.0
        : ((currentOffset + anchor) / contentWidth).clamp(0.0, 1.0);
    setState(() {
      zoom = nextZoom;
    });
    _scheduleScrollSync(max(0.0, fraction * viewport * nextZoom - anchor));
  }

  void _resetTouchPinchBaseline() {
    if (_touchPointers.length < 2) {
      _touchStartDistance = null;
      _touchStartZoom = null;
      return;
    }
    final points = _touchPointers.values.take(2).toList(growable: false);
    final dist = (points[0] - points[1]).distance;
    if (dist < 1.0) {
      _touchStartDistance = null;
      _touchStartZoom = null;
      return;
    }
    _touchStartDistance = dist;
    _touchStartZoom = zoom;
  }

  Widget _wrapPinchZoom({required double pad, required Widget child}) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (event.kind != PointerDeviceKind.touch) return;
        final wasPinching = _isPinching;
        _touchPointers[event.pointer] = event.localPosition;
        if (_touchPointers.length == 2) {
          _resetTouchPinchBaseline();
          if (!wasPinching && mounted) setState(() {});
        }
      },
      onPointerMove: (event) {
        if (!_touchPointers.containsKey(event.pointer)) return;
        _touchPointers[event.pointer] = event.localPosition;
        if (_touchPointers.length < 2) return;
        final points = _touchPointers.values.take(2).toList(growable: false);
        final dist = (points[0] - points[1]).distance;
        if (dist < 1.0) return;
        if (_touchStartDistance == null || _touchStartZoom == null) {
          _touchStartDistance = dist;
          _touchStartZoom = zoom;
          return;
        }
        final midX = (points[0].dx + points[1].dx) * 0.5;
        final ratio = dist / _touchStartDistance!;
        _zoomAtViewportX(_touchStartZoom! * ratio, midX, pad: pad);
      },
      onPointerUp: (event) {
        if (_touchPointers.remove(event.pointer) == null) return;
        final prevCount = _touchPointers.length + 1;
        _resetTouchPinchBaseline();
        if (prevCount >= 2 && _touchPointers.length < 2 && mounted) {
          setState(() {});
        }
      },
      onPointerCancel: (event) {
        if (_touchPointers.remove(event.pointer) == null) return;
        final prevCount = _touchPointers.length + 1;
        _resetTouchPinchBaseline();
        if (prevCount >= 2 && _touchPointers.length < 2 && mounted) {
          setState(() {});
        }
      },
      onPointerPanZoomStart: (event) {
        _panZoomStartZoom = zoom;
        _panZoomActive = false;
      },
      onPointerPanZoomUpdate: (event) {
        final startZoom = _panZoomStartZoom ?? zoom;
        if (!_panZoomActive && (event.scale - 1.0).abs() > 0.005) {
          _panZoomActive = true;
          if (mounted) setState(() {});
        }
        if (!_panZoomActive) return;
        _zoomAtViewportX(
          startZoom * event.scale,
          event.localPosition.dx,
          pad: pad,
        );
      },
      onPointerPanZoomEnd: (event) {
        final wasActive = _panZoomActive;
        _panZoomStartZoom = null;
        _panZoomActive = false;
        if (wasActive && mounted) setState(() {});
      },
      onPointerSignal: (event) {
        if (event is PointerScaleEvent) {
          GestureBinding.instance.pointerSignalResolver.register(event, (e) {
            final scaleEvent = e as PointerScaleEvent;
            _zoomAtViewportX(
              zoom * scaleEvent.scale,
              scaleEvent.localPosition.dx,
              pad: pad,
            );
          });
        } else if (event is PointerScrollEvent &&
            event.scrollDelta.dy != 0 &&
            (HardwareKeyboard.instance.isControlPressed ||
                HardwareKeyboard.instance.isMetaPressed)) {
          GestureBinding.instance.pointerSignalResolver.register(event, (e) {
            final scrollEvent = e as PointerScrollEvent;
            final factor = exp(-scrollEvent.scrollDelta.dy * 0.004)
                .clamp(0.5, 2.0);
            _zoomAtViewportX(
              zoom * factor,
              scrollEvent.localPosition.dx,
              pad: pad,
            );
          });
        }
      },
      child: child,
    );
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
    _scheduleScrollSync(max(0.0, fraction * viewport * zoom - anchor));
  }

  int get token => widget.editor.token;

  @override
  void initState() {
    super.initState();
    _headerScroll.addListener(() => _follow(_headerScroll, _laneScroll));
    _laneScroll.addListener(() {
      _follow(_laneScroll, _headerScroll);
      _updateWindow();
    });
    scroll.addListener(_updateWindow);
  }

  static void _follow(ScrollController from, ScrollController to) {
    if (!from.hasClients || !to.hasClients) return;
    final target = from.offset.clamp(0.0, to.position.maxScrollExtent);
    if (target != to.offset) to.jumpTo(target);
  }

  void _updateWindow() {
    int step(ScrollController c) =>
        c.hasClients ? c.offset ~/ _windowStep : 0;
    _window.value = (step(scroll), step(_laneScroll));
  }

  @override
  void dispose() {
    if (_reorderId != null) widget.editor.draggingTrack = false;
    _reorderId = null;
    _stopReorder();
    if (_draggingClipId != null) widget.editor.history.end();
    _dragScroll?.cancel();
    _headerScroll.dispose();
    _laneScroll.dispose();
    _window.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _syncV2MediaCaches(String projectId) {
    if (_v2MediaCacheProjectId == projectId) return;
    _v2MediaCacheProjectId = projectId;
    _assetThumbCache.clear();
    _assetWaveformCache.clear();
  }

  Future<String?> _assetThumbFor(
    EditorController e,
    String assetId,
    int timeMs,
  ) {
    _syncV2MediaCaches(e.id);
    final bucketMs = (max(0, timeMs) ~/ 500) * 500;
    final key = '${e.id}|$assetId|$bucketMs';
    return _assetThumbCache.putIfAbsent(
      key,
      () => e.api
          .getAssetThumbnail(e.id, assetId, bucketMs)
          .catchError((_) => null),
    );
  }

  Future<List<double>> _assetWaveformFor(
    EditorController e,
    String assetId,
    String? relativePath,
  ) {
    _syncV2MediaCaches(e.id);
    final key = '${e.id}|$assetId';
    return _assetWaveformCache.putIfAbsent(key, () async {
      try {
        final peaks = await e.api.getAssetWaveform(e.id, assetId);
        if (peaks.isNotEmpty) return peaks;
      } catch (_) {}
      if (relativePath == 'Media/sources.mov' && e.peaks.isNotEmpty) {
        return e.peaks;
      }
      return const [];
    });
  }

  Widget _clipFilmstrip({
    required EditorController e,
    required String assetId,
    required int sourceStartMs,
    required int sourceEndMs,
    required double clipWidth,
    required bool isHidden,
  }) {
    final span = max(1, sourceEndMs - sourceStartMs);
    final tileCount = min(12, max(1, (clipWidth / 52).floor()));
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Opacity(
            opacity: isHidden ? 0.35 : 0.88,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < tileCount; i++)
                  Expanded(
                    child: FutureBuilder<String?>(
                      future: _assetThumbFor(
                        e,
                        assetId,
                        sourceStartMs + (span * (i + 0.5) / tileCount).round(),
                      ),
                      builder: (context, snapshot) {
                        final path = snapshot.data;
                        if (path == null || path.isEmpty) {
                          return const SizedBox.shrink();
                        }
                        return SizedBox.expand(
                          child: platformImage(
                            path,
                            fit: BoxFit.cover,
                            cacheWidth: 160,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: isHidden ? 0.65 : 0.45),
                  Colors.black.withValues(alpha: isHidden ? 0.5 : 0.14),
                  Colors.black.withValues(alpha: isHidden ? 0.65 : 0.45),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _clipWaveform({
    required EditorController e,
    required String assetId,
    required String? relativePath,
    required int sourceStartMs,
    required int sourceEndMs,
    required int mediaDurationMs,
    required double volume,
    required bool isMuted,
  }) {
    return IgnorePointer(
      child: FutureBuilder<List<double>>(
        future: _assetWaveformFor(e, assetId, relativePath),
        builder: (context, snapshot) {
          final peaks =
              snapshot.data ??
              (relativePath == 'Media/sources.mov'
                  ? e.peaks
                  : const <double>[]);
          if (peaks.isEmpty) return const SizedBox.shrink();
          return CustomPaint(
            painter: ClipWavePainter(
              peaks: peaks,
              sourceStartMs: sourceStartMs,
              sourceEndMs: sourceEndMs,
              mediaDurationMs: mediaDurationMs,
              gain: isMuted ? 0.0 : volume.clamp(0.0, 1.0),
              color: isMuted
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                        .withValues(alpha: 0.45)
                  : success,
            ),
          );
        },
      ),
    );
  }

  Widget _buildMultiClipTimeline(BuildContext context, EditorController e) {
    final allClips = e.clips;
    final allGroups = e.groups;
    final tracks = e.tracks;
    final contentDuration = _contentMs(e);
    final hasSelection = e.selectedClipIds.isNotEmpty;
    final selectedNonAudio = [
      for (final c in e.selectedClips)
        if (!isAudioClip(c)) c,
    ];
    final hasNonAudioSelection = selectedNonAudio.isNotEmpty;
    final allSelectedNonAudioHidden =
        hasNonAudioSelection &&
        selectedNonAudio.every(EditorController.isClipHidden);
    final canGroup = e.selectedClipIds.length >= 2;
    final activeGroup = e.selectedGroup;
    final selectingMultiple = _multiSelectMode && allClips.length >= 2;

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: cardRadius,
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      child: Column(
        children: [
          LayoutBuilder(
            builder: (context, barConstraints) {
              final primary = <Widget>[
                Container(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHigh,
                    borderRadius: radius,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      tool(
                        'Split at playhead (⌘B)',
                        Icons.content_cut_rounded,
                        allClips.isEmpty ? null : () => e.splitClipAtPlayhead(),
                        color: allClips.isEmpty
                            ? Theme.of(context).colorScheme.onSurfaceVariant
                            : Theme.of(context).colorScheme.onSurface,
                      ),
                      if (hasSelection) ...[
                        Container(
                          width: 1,
                          height: 18,
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                        if (hasNonAudioSelection)
                          tool(
                            allSelectedNonAudioHidden
                                ? 'Show selected'
                                : 'Hide selected',
                            allSelectedNonAudioHidden
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            e.toggleSelectedClipsVisibility,
                            color: allSelectedNonAudioHidden
                                ? warn
                                : Theme.of(context).colorScheme.onSurface,
                          ),
                        tool(
                          'Duplicate selected clip',
                          Icons.copy_rounded,
                          () => e.duplicateClip(e.selectedClipIds.first),
                        ),
                        tool(
                          'Remove from timeline',
                          Icons.delete_outline_rounded,
                          () => e.removeSelectedClips(),
                          color: recordRed,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                tool(
                  'Snap to edges & playhead',
                  Icons.grid_4x4_rounded,
                  () {
                    e.view.snap = !e.view.snap;
                    e.refresh();
                  },
                  color: e.view.snap
                      ? accent
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                if (allClips.length >= 2) ...[
                  Tooltip(
                    message: selectingMultiple
                        ? 'Cancel multi-select (does not group)'
                        : 'Select multiple clips to group them',
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 30),
                        backgroundColor: selectingMultiple
                            ? accent.withValues(alpha: 0.2)
                            : null,
                        side: selectingMultiple
                            ? BorderSide(color: accent.withValues(alpha: 0.7))
                            : null,
                      ),
                      onPressed: () =>
                          setState(() => _multiSelectMode = !_multiSelectMode),
                      icon: Icon(
                        selectingMultiple
                            ? Icons.check_box_rounded
                            : Icons.checklist_rounded,
                        size: 15,
                        color: selectingMultiple
                            ? accent
                            : Theme.of(context).colorScheme.onSurface,
                      ),
                      label: Text(
                        selectingMultiple && e.selectedClipIds.isNotEmpty
                            ? 'Select (${e.selectedClipIds.length})'
                            : 'Select',
                        style: TextStyle(
                          fontSize: 11,
                          color: selectingMultiple
                              ? Theme.of(context).colorScheme.onSurface
                              : null,
                          fontWeight: selectingMultiple
                              ? FontWeight.w600
                              : null,
                        ),
                      ),
                    ),
                  ),
                  if (selectingMultiple) ...[
                    const SizedBox(width: 4),
                    Tooltip(
                      message: canGroup
                          ? 'Group ${e.selectedClipIds.length} selected clips and exit'
                          : 'Exit select mode without grouping',
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          minimumSize: const Size(0, 30),
                        ),
                        onPressed: () {
                          if (e.selectedClipIds.length >= 2) {
                            groupClipsWithConflictCheck(context, e);
                          }
                          setState(() => _multiSelectMode = false);
                        },
                        icon: const Icon(Icons.check_rounded, size: 14),
                        label: const Text(
                          'Done',
                          style: TextStyle(fontSize: 11),
                        ),
                      ),
                    ),
                  ] else
                    Tooltip(
                      message: canGroup
                          ? 'Group ${e.selectedClipIds.length} selected clips'
                          : 'Pick clips to group (or use Select tool)',
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 30),
                        ),
                        onPressed: canGroup
                            ? () => groupClipsWithConflictCheck(context, e)
                            : () => showGroupClipsDialog(context, e),
                        icon: const Icon(Icons.link_rounded, size: 15),
                        label: Text(
                          canGroup
                              ? 'Group (${e.selectedClipIds.length})'
                              : 'Group',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                    ),
                ],
                if (activeGroup != null)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 30),
                    ),
                    onPressed: () =>
                        e.ungroupClips(activeGroup['id'] as String),
                    icon: const Icon(Icons.link_off_rounded, size: 15),
                    label: const Text(
                      'Ungroup',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
                if (widget.onCopyAiPrompt != null)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 30),
                    ),
                    onPressed: widget.onCopyAiPrompt,
                    icon: const Icon(Icons.auto_awesome_outlined, size: 14),
                    label: const Text(
                      'Copy AI Prompt',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
                if (e.duration > 0) ...[
                  tool(
                    'Previous frame',
                    Icons.skip_previous_rounded,
                    () => e.step(-1),
                  ),
                  tool('Next frame', Icons.skip_next_rounded, () => e.step(1)),
                ],
              ];
              final zoomControls = <Widget>[
                if (barConstraints.maxWidth >= 900)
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
                  child: Tooltip(
                    message: 'Pinch on trackpad or touchscreen, or Cmd/Ctrl + scroll to zoom',
                    child: Text(
                      _formatZoomLabel(zoom),
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                tool('Zoom in', Icons.add_rounded, () => scale(zoom * 2)),
              ];
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ...primary,
                    const SizedBox(width: 12),
                    Text(
                      allClips.isEmpty
                          ? 'Empty timeline'
                          : '${allClips.length} ${allClips.length == 1 ? "clip" : "clips"}'
                                '${allGroups.isNotEmpty ? " · ${allGroups.length} ${allGroups.length == 1 ? "group" : "groups"}" : ""}',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 11,
                      ),
                    ),
                    const SizedBox(width: 12),
                    ...zoomControls,
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 6),
          Expanded(
            child: tracks.isEmpty
                ? _emptyPrompt(e)
                : _trackArea(e, tracks, allClips, contentDuration),
          ),
        ],
      ),
    );
  }

  /// Shown until the project has a track: pick a layout, or start with one track.
  Widget _emptyPrompt(EditorController e) {
    final scheme = Theme.of(context).colorScheme;
    const label = TextStyle(fontFamily: appFont, fontSize: 11);
    final presets = widget.presets ?? builtins();
    return DragTarget<Json>(
      onWillAcceptWithDetails: (d) => _isAssetDrag(d.data),
      onAcceptWithDetails: (d) => e.addClipFromAsset(d.data, startMs: 0),
      builder: (_, candidates, _) => CustomPaint(
        painter: _DashedClipPainter(
          color: accent.withValues(alpha: candidates.isEmpty ? 0.5 : 1),
          borderRadius: 12,
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Choose a layout or add a track',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Or drop an asset here to start.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final entry in presets.entries)
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        label: Text(
                          entry.key,
                          style: label,
                        ),
                        onPressed: () =>
                            choosePreset(context, e, entry.key, entry.value),
                      ),
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      avatar: const Icon(Icons.add_rounded, size: 14),
                      label: Text(
                        'Add video track',
                        style: label,
                      ),
                      onPressed: () => _addTrack(e, 'video'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static bool _isAssetDrag(Json data) =>
      data.containsKey('id') && data.containsKey('mediaDurationMs');

  void _addTrack(EditorController e, String kind) {
    final id = e.addTrack(kind);
    if (id != null) e.selectTrack(id);
  }

  /// Track headers beside the lanes. Both scroll up and down together; the ruler
  /// stays, and only the lanes scroll sideways.
  Widget _trackArea(
    EditorController e,
    List<Json> tracks,
    List<Json> clips,
    int contentDuration,
  ) => LayoutBuilder(
    builder: (context, area) {
      final compact = area.maxWidth < 600;
      final rows = _TrackRows(
        tracks,
        resizing: _resizeTrackId,
        resizedHeight: _resizeHeight,
      );
      return Row(
        children: [
          SizedBox(
            width: compact ? 124 : 214,
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _trackHeaders(e, rows, compact),
            ),
          ),
          Expanded(child: _trackLanes(e, rows, clips, contentDuration)),
        ],
      );
    },
  );

  Widget _trackHeaders(EditorController e, _TrackRows rows, bool compact) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        SizedBox(
          height: _rulerH,
          child: Row(
            children: [
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  'Tracks',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                ),
              ),
              for (final (kind, icon) in [
                ('video', Icons.video_call_outlined),
                ('audio', Icons.music_note_outlined),
              ])
                IconButton(
                  tooltip: 'Add $kind track',
                  onPressed: () => _addTrack(e, kind),
                  iconSize: 17,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 26,
                    height: 22,
                  ),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(26, 22),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: Icon(icon, semanticLabel: 'Add $kind track'),
                ),
            ],
          ),
        ),
        Expanded(
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false),
            child: SingleChildScrollView(
              key: _headerViewKey,
              controller: _headerScroll,
              physics: const ClampingScrollPhysics(),
              child: SizedBox(
                height: rows.height,
                child: Stack(
                  children: [
                    for (final (i, track) in rows.tracks.indexed)
                      Positioned(
                        key: ValueKey('track-${track['id']}'),
                        left: 0,
                        right: 0,
                        top: rows.top(i),
                        height: rows.heights[i],
                        child: TrackHeader(
                          editor: e,
                          track: track,
                          compact: compact,
                          highlighted: _hoveredDropTrack == track['id'],
                          dragging: _reorderId == track['id'],
                          onDragStart: (d) =>
                              _startReorder(e, track, d.globalPosition),
                          onDragUpdate: (d) =>
                              _moveReorder(e, d.globalPosition),
                          onDragEnd: () => _endReorder(e),
                          onDragCancel: () => _endReorder(e, commit: false),
                          onResize: (dy) => _resizeTrack(e, track, dy),
                          onResizeEnd: () => _endResize(e),
                        ),
                      ),
                    if (_reorderGap case final gap?)
                      _insertionLine(rows, gap),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: _lanesBottomPad),
      ],
    );
  }

  Widget _insertionLine(_TrackRows rows, int gap) => Positioned(
    key: const ValueKey('track-insertion-line'),
    left: 0,
    right: 0,
    top: rows.gapY(gap) - 1.5,
    height: 3,
    child: const IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(color: accent, borderRadius: pillRadius),
      ),
    ),
  );

  void _startReorder(EditorController e, Json track, Offset pointer) {
    if (e.blocked || _reorderId != null) return;
    e.draggingTrack = true;
    HardwareKeyboard.instance.addHandler(_reorderKey);
    _reorderId = track['id'] as String;
    _moveReorder(e, pointer);
    // Keeps scrolling while the pointer rests near an edge.
    _reorderScroll = Timer.periodic(const Duration(milliseconds: 30), (_) {
      final box = _headerViewKey.currentContext?.findRenderObject();
      if (box is! RenderBox || !_headerScroll.hasClients) return;
      final y = box.globalToLocal(_reorderPointer).dy;
      final step = y < 16
          ? -8.0
          : y > box.size.height - 16
          ? 8.0
          : 0.0;
      final target = (_headerScroll.offset + step).clamp(
        0.0,
        _headerScroll.position.maxScrollExtent,
      );
      if (target == _headerScroll.offset) return;
      _headerScroll.jumpTo(target);
      _moveReorder(e, _reorderPointer);
    });
  }

  bool _reorderKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        _reorderId == null) {
      return false;
    }
    // [EditorController.draggingTrack] stays set until the pointer is released.
    _stopReorder();
    return true;
  }

  void _moveReorder(EditorController e, Offset pointer) {
    final id = _reorderId;
    final box = _headerViewKey.currentContext?.findRenderObject();
    if (id == null || box is! RenderBox) return;
    _reorderPointer = pointer;
    final rows = _TrackRows(e.tracks);
    final y = box.globalToLocal(pointer).dy + _headerScroll.offset;
    final gap = rows.gapAt(id, y);
    if (gap != _reorderGap) setState(() => _reorderGap = gap);
  }

  void _stopReorder() {
    _reorderScroll?.cancel();
    _reorderScroll = null;
    HardwareKeyboard.instance.removeHandler(_reorderKey);
    if (_reorderId == null) return;
    _reorderId = null;
    _reorderGap = null;
    if (mounted) setState(() {});
  }

  void _endReorder(EditorController e, {bool commit = true}) {
    final id = _reorderId, gap = _reorderGap;
    e.draggingTrack = false;
    _stopReorder();
    if (!commit || id == null || gap == null) return;
    final from = e.tracks.indexWhere((t) => t['id'] == id);
    final to = gap > from ? gap - 1 : gap;
    if (from >= 0 && to != from) e.moveTrackTo(id, to);
  }

  void _resizeTrack(EditorController e, Json track, double dy) {
    if (e.blocked) return;
    setState(() {
      if (_resizeTrackId != track['id']) {
        _resizeTrackId = track['id'] as String;
        _resizeHeight = (track['height'] as num).toDouble();
      }
      _resizeHeight += dy;
    });
  }

  void _endResize(EditorController e) {
    final id = _resizeTrackId;
    if (id == null) return;
    final height = _TrackRows.clampHeight(_resizeHeight).round();
    setState(() => _resizeTrackId = null);
    e.updateTrack(id, {'height': height});
  }

  Widget _trackLanes(
    EditorController e,
    _TrackRows rows,
    List<Json> allClips,
    int clipsDuration,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final selectingMultiple = _multiSelectMode && allClips.length >= 2;
    final groupById = {for (final g in e.groups) g['id'] as String: g};
    const pad = 16.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        viewport = max(40.0, constraints.maxWidth - pad * 2);
        final dragScale = _dragScale;
        final contentDuration = dragScale == null
            ? clipsDuration
            : max(clipsDuration, _dragContentMs);
        if (dragScale == null) {
          maxZoom = max(
            1.0,
            contentDuration * e.grid.fps / 1000 * 12 / viewport,
          );
          zoom = min(zoom, maxZoom);
        }
        final width = dragScale == null
            ? viewport * zoom
            : contentDuration * dragScale;
        final movingIds = {
          if (_clipDragMode == 'move')
            for (final m in _originGroupMembers ?? const <Json>[]) m['id'],
        };
        final lanesH = max(
          0.0,
          constraints.maxHeight - _rulerH - _lanesBottomPad,
        );
        double x(int ms) => ms / contentDuration * width;
        int msAtLocalX(double localX) =>
            ((localX - pad) / width * contentDuration).round().clamp(
              0,
              contentDuration,
            );
        void seekAt(double localX) => e.seek(
          e.duration == 0 ? 0 : min(msAtLocalX(localX), e.duration),
        );
        final majorTicks = max(2, (width / 110).floor());

        Widget lane(int i) {
          final track = rows.tracks[i];
          final id = track['id'] as String;
          return Positioned(
            key: ValueKey('lane-$id'),
            left: pad,
            width: width,
            top: rows.top(i),
            height: rows.heights[i],
            child: Builder(
              builder: (_) {
                final asset = _hoveredDropTrack == id ? _hoveredAsset : null;
                final color =
                    asset != null && e.assetTrackError(asset, id) != null
                    ? scheme.error
                    : trackColor(context, track);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) {
                    e.clearClipSelection();
                    if (e.duration > 0) seekAt(d.localPosition.dx + pad);
                  },
                  child: Container(
                    decoration: BoxDecoration(
                      color: asset != null
                          ? color.withValues(alpha: 0.16)
                          : scheme.surfaceContainer.withValues(alpha: 0.48),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: asset != null ? color : scheme.outlineVariant,
                        width: asset != null ? 1.5 : 1,
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        }

        Offset? inLanes(Offset global) {
          final box = _lanesKey.currentContext?.findRenderObject();
          return box is RenderBox ? box.globalToLocal(global) : null;
        }

        void hover(Json? asset, [Offset? pointer]) {
          final at = pointer == null ? null : inLanes(pointer);
          final row = at == null ? -1 : rows.rowAt(at.dy);
          final id = row < 0 ? null : rows.tracks[row]['id'] as String;
          if (id == _hoveredDropTrack && asset == _hoveredAsset) return;
          setState(() {
            _hoveredDropTrack = id;
            _hoveredAsset = asset;
          });
        }

        // One target for all tracks, so that a drop on a clip counts too. An
        // asset that cannot stay is still accepted, to be able to say why.
        Widget dropTarget(Widget child) => DragTarget<Json>(
          onWillAcceptWithDetails: (d) => _isAssetDrag(d.data),
          onMove: (d) {
            if (_isAssetDrag(d.data)) hover(d.data, d.offset);
          },
          onLeave: (_) => hover(null),
          onAcceptWithDetails: (d) {
            hover(null);
            final at = inLanes(d.offset);
            final row = at == null ? -1 : rows.rowAt(at.dy);
            if (row < 0) return;
            final snapped = _snapMs(
              e,
              msAtLocalX(at!.dx),
              width,
              contentDuration,
            );
            e.addClipFromAsset(
              d.data,
              startMs: snapped.$1,
              trackId: rows.tracks[row]['id'] as String,
            );
          },
          builder: (_, _, _) => child,
        );

        // Only clips near the visible part are built. The dragged clip stays, or
        // its gesture would be lost.
        Widget clipLayer((int, int) window) {
          final left = window.$1 * _windowStep - _windowStep;
          final right = left + viewport + _windowStep * 3;
          final top = window.$2 * _windowStep - _windowStep;
          final bottom = top + lanesH + _windowStep * 3;
          final built = <Widget>[], held = <Widget>[];
          final placedStart = {
            for (final c in _placed ?? const <Json>[])
              c['id']: c['timelineStartMs'] as int,
          };
          for (final clip in allClips) {
            final i = rows.indexOf(clip['trackId']);
            if (i < 0) continue;
            final moving = movingIds.contains(clip['id']);
            final startMs = clip['timelineStartMs'] as int;
            final slotMs = placedStart[clip['id']] ?? startMs;
            final start = x(moving ? startMs + _moveDelta : slotMs);
            final clipWidth = max(
              14.0,
              x((clip['timelineEndMs'] as int) - startMs),
            );
            final laneTop = rows.top(i);
            if (clip['id'] != _draggingClipId &&
                (start > right ||
                    start + clipWidth < left ||
                    laneTop > bottom ||
                    laneTop + rows.heights[i] < top)) {
              continue;
            }
            final track = rows.tracks[i];
            final inactive = isTrackInactive(rows.tracks, track);
            // Where the clip will land, when that is not under the pointer.
            if (moving && _placed != null && slotMs != startMs + _moveDelta) {
              built.add(
                Positioned(
                  key: ValueKey('slot-${clip['id']}'),
                  left: pad + x(slotMs),
                  width: clipWidth,
                  top: laneTop + 2,
                  height: rows.heights[i] - 4,
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _DashedClipPainter(
                        color: trackColor(context, track),
                      ),
                    ),
                  ),
                ),
              );
            }
            (moving ? held : built).add(
              AnimatedPositioned(
                key: ValueKey('v2clip-${clip['id']}'),
                duration: _settling || (movingIds.isNotEmpty && !moving)
                    ? _slide
                    : Duration.zero,
                curve: Curves.easeOutCubic,
                left: pad + start,
                width: clipWidth,
                top: laneTop + 2,
                height: rows.heights[i] - 4,
                child: Opacity(
                  opacity: inactive ? 0.4 : 1,
                  child: AnimatedContainer(
                    duration: _slide,
                    decoration: BoxDecoration(
                      color: scheme.surface.withValues(alpha: moving ? 0.85 : 0),
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: moving ? 0.35 : 0,
                          ),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: _clipPill(
                      e,
                      clip: clip,
                      track: track,
                      groupById: groupById,
                      clipWidth: clipWidth,
                      width: width,
                      contentDuration: contentDuration,
                      selectingMultiple: selectingMultiple,
                    ),
                  ),
                ),
              ),
            );
          }
          // The held clips are last, so that they pass in front of the others.
          return Stack(
            clipBehavior: Clip.none,
            children: [...built, ...held],
          );
        }

        final lanes = SizedBox(
          key: _lanesKey,
          width: width + pad * 2,
          height: max(rows.height, lanesH),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: e.clearClipSelection,
                ),
              ),
              for (var i = 0; i < rows.tracks.length; i++) lane(i),
              if (allClips.isEmpty) _emptyLanesHint(pad, width, lanesH),
              Positioned.fill(
                child: ValueListenableBuilder(
                  valueListenable: _window,
                  builder: (_, window, _) => clipLayer(window),
                ),
              ),
              for (final (i, track) in rows.tracks.indexed)
                if (track['locked'] == true)
                  Positioned(
                    left: pad,
                    width: width,
                    top: rows.top(i),
                    height: rows.heights[i],
                    child: IgnorePointer(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: CustomPaint(
                          painter: _LockedPainter(
                            scheme.onSurface.withValues(alpha: 0.14),
                          ),
                        ),
                      ),
                    ),
                  ),
              if (_reorderGap case final gap?) _insertionLine(rows, gap),
            ],
          ),
        );

        return _wrapPinchZoom(
          pad: pad,
          child: RawScrollbar(
            controller: _laneScroll,
            thumbVisibility: rows.height > lanesH,
            thickness: 5,
            radius: const Radius.circular(3),
            thumbColor: scheme.onSurfaceVariant.withValues(alpha: 0.45),
            padding: const EdgeInsets.only(
              top: _rulerH,
              bottom: _lanesBottomPad,
            ),
            notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
            child: Scrollbar(
              controller: scroll,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: scroll,
                scrollDirection: Axis.horizontal,
                physics: _isPinching
                    ? const NeverScrollableScrollPhysics()
                    : null,
                child: SizedBox(
                  width: width + pad * 2,
                  height: constraints.maxHeight,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: pad,
                        right: pad,
                        top: 0,
                        height: _rulerH,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (d) {
                            if (!selectingMultiple) e.clearClipSelection();
                            seekAt(d.localPosition.dx + pad);
                          },
                          onHorizontalDragUpdate: (d) =>
                              seekAt(d.localPosition.dx + pad),
                          child: Stack(
                            children: [
                              for (var i = 0; i <= majorTicks; i++)
                                Positioned(
                                  left: (i / majorTicks) * width,
                                  top: 3,
                                  child: Text(
                                    _rulerLabel(
                                      (i / majorTicks * contentDuration)
                                          .round(),
                                      contentDuration,
                                    ),
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w500,
                                      color: scheme.onSurfaceVariant,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        top: _rulerH,
                        bottom: _lanesBottomPad,
                        child: ScrollConfiguration(
                          behavior: ScrollConfiguration.of(context)
                              .copyWith(scrollbars: false),
                          child: SingleChildScrollView(
                            controller: _laneScroll,
                            physics: _isPinching
                                ? const NeverScrollableScrollPhysics()
                                : const ClampingScrollPhysics(),
                            child: dropTarget(lanes),
                          ),
                        ),
                      ),

                      // Start time of the dragged clip
                      if (movingIds.isNotEmpty)
                        Positioned(
                          key: const ValueKey('clip-drag-time'),
                          left:
                              pad +
                              x(
                                (_originClip!['timelineStartMs'] as int) +
                                    _moveDelta,
                              ),
                          top: 1,
                          child: IgnorePointer(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.inverseSurface,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                _dragTimeLabel(
                                  (_originClip!['timelineStartMs'] as int) +
                                      _moveDelta,
                                ),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onInverseSurface,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),

                      // Magnetic snap guide line
                      if (_snapGuideMs != null)
                        Positioned(
                          left: pad + x(_snapGuideMs!) - 0.75,
                          top: _rulerH,
                          bottom: _lanesBottomPad,
                          child: IgnorePointer(
                            child: Container(
                              width: 1.5,
                              color: warn.withValues(alpha: 0.9),
                            ),
                          ),
                        ),

                      // Playhead needle + shield cap
                      Positioned(
                        left: pad + x(e.position) - 1,
                        top: 10,
                        bottom: _lanesBottomPad,
                        child: IgnorePointer(
                          child: Container(width: 2.2, color: scheme.onSurface),
                        ),
                      ),
                      Positioned(
                        left: pad + x(e.position) - 7,
                        top: 2,
                        child: IgnorePointer(
                          child: Container(
                            width: 14,
                            height: 13,
                            decoration: BoxDecoration(
                              color: scheme.onSurface,
                              borderRadius: const BorderRadius.vertical(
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
            ),
          ),
        );
      },
    );
  }

  static String _dragTimeLabel(int ms) {
    final tenths = (ms / 100).round();
    final seconds = tenths ~/ 10;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}'
        '.${tenths % 10}';
  }

  Widget _emptyLanesHint(double pad, double width, double height) => Positioned(
    left: pad + 12,
    width: max(120, min(viewport - 24, width - 24)),
    top: 8,
    height: max(32, height - 16),
    child: IgnorePointer(
      child: CustomPaint(
        painter: _DashedClipPainter(
          color: accent.withValues(alpha: 0.5),
          borderRadius: 12,
        ),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            'Drop an asset here, record a screen/camera clip, or add an AI Clip Slot',
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    ),
  );

  Widget _clipPill(
    EditorController e, {
    required Json clip,
    required Json track,
    required Map<String, Json> groupById,
    required double clipWidth,
    required double width,
    required int contentDuration,
    required bool selectingMultiple,
  }) {
    final clipId = clip['id'] as String;
    final isAudio = isAudioClip(clip);
    final locked = track['locked'] == true;
    // Clips that can only be tapped.
    final fixed = selectingMultiple || locked;
    final asset = e.assetById(clip['assetId'] as String? ?? '');
    final isPlaceholder =
        clip['placeholder'] == true || asset?['kind'] == 'ai_placeholder';
    final isSelected = e.selectedClipIds.contains(clipId);
    final groupId = clip['groupId'] as String?;
    final group = groupId != null ? groupById[groupId] : null;
    final groupColor = parseGroupColor(group?['color'] as String?);
    final baseColor = isPlaceholder ? warn : trackColor(context, track);
    final accentBorder = isSelected
        ? Theme.of(context).colorScheme.onSurface
        : (groupColor ?? baseColor);
    final label =
        (clip['label'] as String?) ??
        (asset?['label'] as String?) ??
        (track['name'] as String);
    final tlStart = clip['timelineStartMs'] as int;
    final tlEnd = clip['timelineEndMs'] as int;

    final showHandles = !fixed && clipWidth >= 26;
    final isMuted = clip['muted'] == true;
    final isHidden = !isAudio && EditorController.isClipHidden(clip);
    final assetId = clip['assetId'] as String? ?? '';
    final relativeMediaPath = asset?['relativeMediaPath'] as String?;
    final srcStart = ((clip['sourceStartMs'] as num?) ?? 0).round();
    final srcEnd = ((clip['sourceEndMs'] as num?) ?? (tlEnd - tlStart)).round();
    final mediaDur = max(
      1,
      ((asset?['mediaDurationMs'] as num?) ?? srcEnd).round(),
    );
    final clipVolume = ((clip['volume'] as num?) ?? 1.0).toDouble();
    final showFilmstrip =
        !isAudio &&
        !isPlaceholder &&
        assetId.isNotEmpty &&
        relativeMediaPath != null;
    final showWaveform =
        isAudio && assetId.isNotEmpty && relativeMediaPath != null;

    Widget clipBody = Container(
      decoration: BoxDecoration(
        color: baseColor.withValues(
          alpha: isHidden ? 0.08 : (isPlaceholder ? 0.14 : 0.28),
        ),
        borderRadius: BorderRadius.circular(8),
        border: isPlaceholder
            ? null
            : Border.all(color: accentBorder, width: isSelected ? 2 : 1.2),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showFilmstrip)
            Positioned.fill(
              child: _clipFilmstrip(
                e: e,
                assetId: assetId,
                sourceStartMs: srcStart,
                sourceEndMs: srcEnd,
                clipWidth: clipWidth,
                isHidden: isHidden,
              ),
            ),
          if (showWaveform)
            Positioned.fill(
              child: _clipWaveform(
                e: e,
                assetId: assetId,
                relativePath: relativeMediaPath,
                sourceStartMs: srcStart,
                sourceEndMs: srcEnd,
                mediaDurationMs: mediaDur,
                volume: clipVolume,
                isMuted: isMuted,
              ),
            ),
          Row(
            children: [
              if (showHandles)
                MouseRegion(
                  cursor: SystemMouseCursors.resizeLeftRight,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (d) => _startClipDrag(
                      e,
                      clip,
                      'left',
                      d.globalPosition,
                      width / contentDuration,
                      contentDuration,
                    ),
                    onHorizontalDragUpdate: (d) =>
                        _updateClipDrag(e, d.globalPosition),
                    onHorizontalDragEnd: (_) => _endClipDrag(e),
                    onHorizontalDragCancel: () => _endClipDrag(e),
                    child: SizedBox(
                      width: 7,
                      height: double.infinity,
                      child: Center(
                        child: Container(
                          width: 2,
                          height: 14,
                          decoration: BoxDecoration(
                            color: accentBorder,
                            borderRadius: pillRadius,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: MouseRegion(
                  cursor: fixed
                      ? SystemMouseCursors.click
                      : SystemMouseCursors.grab,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => e.selectClip(
                      clipId,
                      additive: selectingMultiple || _isAdditivePressed,
                    ),
                    onSecondaryTapDown: (d) =>
                        _showClipMenu(context, d.globalPosition, e, clip),
                    onHorizontalDragStart: fixed
                        ? null
                        : (d) => _startClipDrag(
                            e,
                            clip,
                            'move',
                            d.globalPosition,
                            width / contentDuration,
                            contentDuration,
                          ),
                    onHorizontalDragUpdate: fixed
                        ? null
                        : (d) => _updateClipDrag(e, d.globalPosition),
                    onHorizontalDragEnd: fixed ? null : (_) => _endClipDrag(e),
                    onHorizontalDragCancel: fixed
                        ? null
                        : () => _endClipDrag(e),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Row(
                        children: [
                          if (selectingMultiple)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: Icon(
                                isSelected
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                size: 14,
                                color: isSelected ? accent : Colors.white70,
                              ),
                            ),
                          if (group != null && clipWidth >= 56)
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => selectingMultiple
                                  ? e.selectClip(clipId, additive: true)
                                  : e.selectGroup(groupId!),
                              child: Container(
                                margin: const EdgeInsets.only(right: 4),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: (groupColor ?? accent).withValues(
                                    alpha: 0.85,
                                  ),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Icon(
                                  Icons.link_rounded,
                                  size: 9,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          if ((isPlaceholder || asset?['kind'] == 'image') &&
                              clipWidth >= 60)
                            Container(
                              margin: const EdgeInsets.only(right: 4),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: isPlaceholder
                                    ? warn
                                    : const Color(0xff22d3ee),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                isPlaceholder ? 'AI Slot' : 'IMG',
                                style: TextStyle(
                                  fontSize: 8,
                                  fontWeight: FontWeight.w700,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.surfaceContainerLowest,
                                ),
                              ),
                            ),
                          if (clipWidth >= 28)
                            Expanded(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurface,
                                ),
                              ),
                            ),
                          if (locked && clipWidth >= 44)
                            Padding(
                              padding: const EdgeInsets.only(right: 3),
                              child: Icon(
                                Icons.lock_rounded,
                                size: 11,
                                color: Theme.of(context).colorScheme.onSurface,
                              ),
                            ),
                          if (isHidden && clipWidth >= 44)
                            const Padding(
                              padding: EdgeInsets.only(right: 3),
                              child: Icon(
                                Icons.visibility_off_rounded,
                                size: 11,
                                color: warn,
                              ),
                            ),
                          if (isMuted && isAudio && clipWidth >= 48)
                            Icon(
                              Icons.volume_off_rounded,
                              size: 11,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (showHandles)
                MouseRegion(
                  cursor: SystemMouseCursors.resizeLeftRight,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (d) => _startClipDrag(
                      e,
                      clip,
                      'right',
                      d.globalPosition,
                      width / contentDuration,
                      contentDuration,
                    ),
                    onHorizontalDragUpdate: (d) =>
                        _updateClipDrag(e, d.globalPosition),
                    onHorizontalDragEnd: (_) => _endClipDrag(e),
                    onHorizontalDragCancel: () => _endClipDrag(e),
                    child: SizedBox(
                      width: 7,
                      height: double.infinity,
                      child: Center(
                        child: Container(
                          width: 2,
                          height: 14,
                          decoration: BoxDecoration(
                            color: accentBorder,
                            borderRadius: pillRadius,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );

    if (isPlaceholder) {
      clipBody = CustomPaint(
        painter: _DashedClipPainter(
          color: accentBorder,
          borderRadius: 8,
          strokeWidth: isSelected ? 2 : 1.25,
        ),
        child: clipBody,
      );
    }

    return clipBody;
  }


  @override
  Widget build(BuildContext context) {
    final e = widget.editor;
    if (e.isMultiClipProject) {
      return _buildMultiClipTimeline(context, e);
    }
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
        color: Theme.of(context).colorScheme.surface,
        borderRadius: cardRadius,
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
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
                    color: Theme.of(context).colorScheme.surfaceContainerHigh,
                    borderRadius: radius,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      tool(
                        'Split at playhead (⌘B)',
                        Icons.content_cut_rounded,
                        () => e.cut('split'),
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                      if (hasMarks) ...[
                        Container(
                          width: 1,
                          height: 18,
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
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
                tool(
                  'Mark in (I)',
                  Icons.first_page_rounded,
                  () => e.mark(true),
                ),
                tool(
                  'Mark out (O)',
                  Icons.last_page_rounded,
                  () => e.mark(false),
                ),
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
                  'Snap to edges & playhead',
                  Icons.grid_4x4_rounded,
                  () {
                    e.view.snap = !e.view.snap;
                    e.refresh();
                  },
                  color: e.view.snap
                      ? accent
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                tool(
                  'Add visual clip',
                  Icons.video_call_outlined,
                  e.blocked ? null : () => e.importVisualClip(),
                  color: accent,
                ),
                if (widget.onCopyAiPrompt != null)
                  tool(
                    'Copy AI Prompt',
                    Icons.auto_awesome_outlined,
                    widget.onCopyAiPrompt,
                  ),
                tool(
                  'Previous frame',
                  Icons.skip_previous_rounded,
                  () => e.step(-1),
                ),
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
                  child: Tooltip(
                    message: 'Pinch on trackpad or touchscreen, or Cmd/Ctrl + scroll to zoom',
                    child: Text(
                      _formatZoomLabel(zoom),
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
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
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 11,
                        ),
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
                          ((localX - pad) / width * length).round().clamp(
                            0,
                            length,
                          );

                      int snap(int ms) {
                        if (!e.view.snap) return ms;
                        for (final p in splits) {
                          if ((x(ms) - x(p)).abs() < 6) return p;
                        }
                        return ms;
                      }

                      // Clipchamp-style thick rounded pill trim handles with white vertical grip bar.
                      // Positioned flush inside the selected clip border so they never cover adjacent clips.
                      Widget pillHandle(
                        bool left, {
                        bool visible = true,
                      }) => Positioned(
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
                            onHorizontalDragCancel: () => e.scrubbing = false,
                            onHorizontalDragUpdate: (d) {
                              dragX += d.delta.dx;
                              final ms = e.grid.snap(time(dragX + pad), length);
                              if (left) {
                                e.markIn = ms.clamp(
                                  0,
                                  max(0, e.grid.time(e.grid.index(b) - 1)),
                                );
                              } else {
                                e.markOut = ms.clamp(
                                  min(length, e.grid.time(e.grid.index(a) + 1)),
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
                                      borderRadius: BorderRadius.horizontal(
                                        left: Radius.circular(left ? 10 : 2),
                                        right: Radius.circular(left ? 2 : 10),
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
                      final screenH = hasCamera
                          ? videoAvail * 0.56
                          : videoAvail;
                      final screenTop = rulerH + (hasCamera ? camH + gap : 0);

                      final majorTicks = max(2, (width / 120).floor());
                      final dotTicks = majorTicks * 2;
                      final durationLabel = _shortDuration(b - a);
                      final pillEstWidth = max(
                        44.0,
                        durationLabel.length * 7.5 + 18,
                      );
                      final pillLeft =
                          (pad + (x(a) + x(b)) / 2 - pillEstWidth / 2)
                              .clamp(pad, max(pad, width + pad - pillEstWidth))
                              .toDouble();
                      final pillLocalLeft = pillLeft - pad;
                      final pillLocalRight = pillLocalLeft + pillEstWidth;

                      return _wrapPinchZoom(
                        pad: pad,
                        child: Scrollbar(
                          controller: scroll,
                          thumbVisibility: true,
                          child: SingleChildScrollView(
                            controller: scroll,
                            scrollDirection: Axis.horizontal,
                            physics: _isPinching
                                ? const NeverScrollableScrollPhysics()
                                : null,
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
                                            e.markIn == null ||
                                                e.markOut != null,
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
                                      onHorizontalDragUpdate: (d) => e.seek(
                                        time(d.localPosition.dx + pad),
                                      ),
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
                                                              (i /
                                                                      dotTicks *
                                                                      length)
                                                                  .round(),
                                                              length,
                                                            ),
                                                            style: TextStyle(
                                                              fontSize: 10,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w500,
                                                              color: Theme.of(context)
                                                                  .colorScheme
                                                                  .onSurfaceVariant,
                                                              fontFeatures: [
                                                                FontFeature.tabularFigures(),
                                                              ],
                                                            ),
                                                          )
                                                        : Container(
                                                            width: 3,
                                                            height: 3,
                                                            decoration: BoxDecoration(
                                                              color: Theme.of(context)
                                                                  .colorScheme
                                                                  .outlineVariant,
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
                                                                  segments.length -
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
                                                                              _camFrames.length) -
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
                                                                    errorBuilder: (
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
                                                                      color: Theme.of(context)
                                                                          .colorScheme
                                                                          .surfaceContainerLowest
                                                                          .withValues(alpha: 0.72),
                                                                      borderRadius:
                                                                          BorderRadius.circular(
                                                                            6,
                                                                          ),
                                                                    ),
                                                                    child: Icon(
                                                                      e.edit['muted'] ==
                                                                              true
                                                                          ? Icons.volume_off_rounded
                                                                          : Icons.volume_up_rounded,
                                                                      size: 13,
                                                                      color: Theme.of(
                                                                        context,
                                                                      ).colorScheme.onSurface,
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
                                                      color: Theme.of(context)
                                                          .colorScheme
                                                          .surfaceContainer
                                                          .withValues(
                                                            alpha: 0.45,
                                                          ),
                                                      border: Border.all(
                                                        color: Theme.of(context)
                                                            .colorScheme
                                                            .outlineVariant,
                                                      ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            10,
                                                          ),
                                                    ),
                                                    child: Center(
                                                      child: Text(
                                                        'No screen track yet — add visual clips to populate this lane',
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          color: Theme.of(context)
                                                              .colorScheme
                                                              .onSurfaceVariant,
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
                                                      color: Theme.of(context)
                                                          .colorScheme
                                                          .surfaceContainer
                                                          .withValues(
                                                            alpha: 0.45,
                                                          ),
                                                      border: Border.all(
                                                        color: Theme.of(context)
                                                            .colorScheme
                                                            .outlineVariant,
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
                                                                  segments.length -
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
                                                          color: Theme.of(context)
                                                              .colorScheme
                                                              .surfaceContainer,
                                                          border: Border.all(
                                                            color: Theme.of(context)
                                                                .colorScheme
                                                                .outlineVariant,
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
                                                                  segments.length -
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
                                  if (e.previewEdit == null &&
                                      e.proposal != null)
                                    for (final (i, r)
                                        in e.proposal!.cuts.indexed)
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
                                  if (e.timeline.ranges.isNotEmpty)
                                    for (final marker
                                        in e.edit['markers'] ?? [])
                                      if (e.timeline.editedAt(
                                            marker['sourceMs'],
                                          ) !=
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
                                            color: accent.withValues(
                                              alpha: 0.14,
                                            ),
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
                                              borderRadius:
                                                  BorderRadius.circular(8),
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
                                                      onHorizontalDragStart:
                                                          (_) =>
                                                              _startVisualDrag(
                                                                e,
                                                                clip,
                                                                'left',
                                                              ),
                                                      onHorizontalDragUpdate:
                                                          (d) =>
                                                              _updateVisualDrag(
                                                                e,
                                                                d.delta.dx,
                                                                width,
                                                                length,
                                                              ),
                                                      onHorizontalDragEnd: (
                                                        _,
                                                      ) => _endVisualDrag(e),
                                                      onHorizontalDragCancel:
                                                          () =>
                                                              _endVisualDrag(e),
                                                      child: SizedBox(
                                                        width: handleW,
                                                        height: double.infinity,
                                                        child: Center(
                                                          child: Container(
                                                            width: 2,
                                                            height: 14,
                                                            decoration:
                                                                BoxDecoration(
                                                                  color:
                                                                      borderColor,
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
                                                    cursor:
                                                        SystemMouseCursors.grab,
                                                    child: GestureDetector(
                                                      behavior: HitTestBehavior
                                                          .opaque,
                                                      onTap: () {
                                                        e.selectedVisualClipId =
                                                            clipId;
                                                        e.select('visualClip');
                                                      },
                                                      onHorizontalDragStart:
                                                          (_) =>
                                                              _startVisualDrag(
                                                                e,
                                                                clip,
                                                                'move',
                                                              ),
                                                      onHorizontalDragUpdate:
                                                          (d) =>
                                                              _updateVisualDrag(
                                                                e,
                                                                d.delta.dx,
                                                                width,
                                                                length,
                                                              ),
                                                      onHorizontalDragEnd: (
                                                        _,
                                                      ) => _endVisualDrag(e),
                                                      onHorizontalDragCancel:
                                                          () =>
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
                                                                      vertical:
                                                                          1,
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
                                                                  style: TextStyle(
                                                                    fontSize:
                                                                        10,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w600,
                                                                    color: Theme.of(
                                                                      context,
                                                                    ).colorScheme.onSurface,
                                                                  ),
                                                                ),
                                                              ),
                                                            if (isMuted &&
                                                                clipWidth >= 56)
                                                              Padding(
                                                                padding:
                                                                    EdgeInsets.only(
                                                                      left: 3,
                                                                    ),
                                                                child: Icon(
                                                                  Icons
                                                                      .volume_off_rounded,
                                                                  size: 11,
                                                                  color: Theme.of(
                                                                    context,
                                                                  ).colorScheme.onSurfaceVariant,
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
                                                      onHorizontalDragStart:
                                                          (_) =>
                                                              _startVisualDrag(
                                                                e,
                                                                clip,
                                                                'right',
                                                              ),
                                                      onHorizontalDragUpdate:
                                                          (d) =>
                                                              _updateVisualDrag(
                                                                e,
                                                                d.delta.dx,
                                                                width,
                                                                length,
                                                              ),
                                                      onHorizontalDragEnd: (
                                                        _,
                                                      ) => _endVisualDrag(e),
                                                      onHorizontalDragCancel:
                                                          () =>
                                                              _endVisualDrag(e),
                                                      child: SizedBox(
                                                        width: handleW,
                                                        height: double.infinity,
                                                        child: Center(
                                                          child: Container(
                                                            width: 2,
                                                            height: 14,
                                                            decoration:
                                                                BoxDecoration(
                                                                  color:
                                                                      borderColor,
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

class ClipWavePainter extends CustomPainter {
  const ClipWavePainter({
    required this.peaks,
    required this.sourceStartMs,
    required this.sourceEndMs,
    required this.mediaDurationMs,
    required this.gain,
    required this.color,
  });

  final List<double> peaks;
  final int sourceStartMs;
  final int sourceEndMs;
  final int mediaDurationMs;
  final double gain;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty || mediaDurationMs <= 0 || size.width <= 0) return;
    final span = sourceEndMs - sourceStartMs;
    if (span <= 0) return;
    final paint = Paint()
      ..color = color.withValues(alpha: 0.78)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final mid = size.height / 2;
    for (double i = 3; i < size.width - 3; i += 4) {
      final frac = i / size.width;
      final srcMs = sourceStartMs + span * frac;
      final idx = (srcMs * peaks.length / mediaDurationMs).floor().clamp(
        0,
        peaks.length - 1,
      );
      final amp = gain <= 0 ? 0.0 : sqrt(peaks[idx].clamp(0.0, 1.0) * gain);
      final bar = max(1.0, amp * (size.height * 0.42));
      canvas.drawLine(Offset(i, mid - bar), Offset(i, mid + bar), paint);
    }
  }

  @override
  bool shouldRepaint(ClipWavePainter old) =>
      old.peaks != peaks ||
      old.sourceStartMs != sourceStartMs ||
      old.sourceEndMs != sourceEndMs ||
      old.mediaDurationMs != mediaDurationMs ||
      old.gain != gain ||
      old.color != color;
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

class _DashedClipPainter extends CustomPainter {
  const _DashedClipPainter({
    required this.color,
    this.borderRadius = 8,
    this.strokeWidth = 1.25,
  });

  final Color color;
  final double borderRadius;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(borderRadius),
    );
    final path = Path()..addRRect(rrect);
    const dashLength = 5.0;
    const gapLength = 3.5;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = (distance + dashLength).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance += dashLength + gapLength;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedClipPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// Positions of the tracks, top to bottom, with a fixed gap between them.
class _TrackRows {
  _TrackRows(this.tracks, {String? resizing, double resizedHeight = 0})
    : heights = [
        for (final t in tracks)
          clampHeight(
            t['id'] == resizing
                ? resizedHeight
                : (t['height'] as num).toDouble(),
          ),
      ] {
    var y = 0.0;
    for (final (i, h) in heights.indexed) {
      _tops.add(y);
      _index[(tracks[i]['id'] as String).toLowerCase()] = i;
      y += h + _gap;
    }
    height = max(0, y - _gap);
  }

  static const _gap = 4.0;
  static double clampHeight(double value) =>
      value.clamp(minTrackHeight.toDouble(), maxTrackHeight.toDouble());

  final List<Json> tracks;
  final List<double> heights;
  final _tops = <double>[];
  final _index = <String, int>{};
  late final double height;

  double top(int index) => _tops[index];
  int indexOf(Object? trackId) => _index['$trackId'.toLowerCase()] ?? -1;

  /// The track at [y], counting the gap below it, or the last one.
  int rowAt(double y) {
    for (var i = 0; i < tracks.length; i++) {
      if (y < top(i) + heights[i] + _gap) return i;
    }
    return tracks.length - 1;
  }

  /// Where a line above the track at [gap] goes, or below the last track.
  double gapY(int gap) => gap == 0
      ? 1.5
      : gap == tracks.length
      ? height - 1.5
      : top(gap) - _gap / 2;

  /// The gap nearest [y] that keeps the track [id] among tracks of its kind.
  int gapAt(String id, double y) {
    final kind = tracks[indexOf(id)]['kind'];
    final first = tracks.indexWhere((t) => t['kind'] == kind);
    final last = tracks.lastIndexWhere((t) => t['kind'] == kind);
    var gap = first;
    for (var i = first; i <= last; i++) {
      if (y > top(i) + heights[i] / 2) gap = i + 1;
    }
    return gap;
  }
}

/// Diagonal lines over a locked track.
class _LockedPainter extends CustomPainter {
  _LockedPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    // Long zoomed tracks only need the lines inside the visible part.
    final clip = canvas.getLocalClipBounds();
    const step = 9.0;
    final from = (max(0.0, clip.left) / step).floor() * step - size.height;
    final to = min(size.width, clip.right);
    for (var x = from; x < to; x += step) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), paint);
    }
  }

  @override
  bool shouldRepaint(_LockedPainter old) => old.color != color;
}
