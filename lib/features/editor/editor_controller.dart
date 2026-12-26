import 'dart:async';
import 'dart:math';

import 'commands.dart';

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../generated/recorder.g.dart';
import 'edit_model.dart';
import 'speech.dart';
import '../silence/proposal.dart';
part 'analysis.dart';
part 'workbench.dart';

class EditorController extends ChangeNotifier implements EditorLifecycle {
  EditorController(this.api, this.project)
    : history = EditHistory(project['edit']) {
    if (!kIsWeb) EditorLifecycle.setUp(this);
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => _poll());
    _waveform();
  }
  final ProjectApi api;
  Workbench view = Workbench();
  final drafts = <String, Json>{};
  Json exportStatus = {};
  late Json exportConfig = {
    'filename': project['name'].toString().replaceAll(RegExp(r'[:/]'), '-'),
    'codec': 'H.264',
    'height': 1080,
    'mbps': 14,
    'fps': 30,
    'selected': false,
    'omitAudio': false,
  };

  final Json project;
  final EditHistory history;
  String get id => project['id'];
  Json get edit => history.value;
  Json get layout => edit['layout'];
  EditProposal? proposal, previewEdit;
  AnalysisOperation? operation;
  SpeechOperation? speechOperation;
  Json? lastTranscript;
  String? _transcriptProjectId;
  String? _previousScriptText;
  int scriptRevision = 0;
  Json? get cachedTranscript =>
      _transcriptProjectId == id ? lastTranscript : null;
  Json get projectScript {
    final raw = project['script'];
    if (raw is Map) {
      return {
        'text': raw['text'] as String? ?? '',
        'updatedAt': raw['updatedAt'],
        'version': raw['version'] ?? 1,
      };
    }
    if (project['scriptText'] is String) {
      return {
        'text': project['scriptText'] as String,
        'updatedAt': null,
        'version': 1,
      };
    }
    return {'text': '', 'updatedAt': null, 'version': 1};
  }

  Future<void> setProjectScript(String text) async {
    final previous = projectScript['text'] as String;
    await api.updateScript(id, text);
    _previousScriptText = previous;
    if (text.trim().isEmpty) {
      project['script'] = null;
      project.remove('scriptText');
    } else {
      final now = DateTime.now().millisecondsSinceEpoch / 1000.0;
      project['script'] = {'text': text, 'updatedAt': now, 'version': 1};
      if (project.containsKey('scriptText')) {
        project['scriptText'] = text;
      }
    }
    scriptRevision++;
    refresh();
  }

  bool get canUndoScript => _previousScriptText != null;

  Future<void> undoProjectScript() async {
    final previous = _previousScriptText;
    if (previous == null) return;
    await api.updateScript(id, previous);
    _previousScriptText = null;
    if (previous.trim().isEmpty) {
      project['script'] = null;
      project.remove('scriptText');
    } else {
      final now = DateTime.now().millisecondsSinceEpoch / 1000.0;
      project['script'] = {'text': previous, 'updatedAt': now, 'version': 1};
      if (project.containsKey('scriptText')) {
        project['scriptText'] = previous;
      }
    }
    scriptRevision++;
    refresh();
  }

  bool showSilence = false, transition = false, externalBusy = false;
  bool get blocked =>
      transition || previewEdit != null || externalBusy || _closed;
  void refresh() {
    if (!_closed) notifyListeners();
  }

  Timeline get timeline => Timeline(previewEdit?.retained ?? edit['ranges']);
  int get duration => timeline.duration;
  late final grid = FrameGrid(project['fps']);
  int _seekVersion = 0;
  void step(int delta) {
    selected = 'layout';
    seek(grid.time(grid.index(position) + delta));
  }

  int position = 0, revision = 0, saved = 0;
  int token = DateTime.now().microsecondsSinceEpoch;
  int? markIn, markOut;
  String selected = 'layout';
  String? selectedVisualClipId;
  bool playing = false, muted = false, scrubbing = false;
  double speed = 1, progress = 0;
  List<double> peaks = [];
  String? error, saveError;
  bool _closed = false, _polling = false;
  late final Timer _timer;
  Future<void>? _sending;
  int _submitted = 0;
  Timer? _refresh;
  bool get layerSelected => selected == 'screen' || selected == 'camera';
  List<Json> get visualClips => visualClipsOf(edit);
  Json? get selectedVisualClip {
    final clipId = selectedVisualClipId;
    if (clipId == null) return null;
    for (final clip in visualClipsOf(edit)) {
      if (clip['id'] == clipId) return clip;
    }
    return null;
  }
  String get saveLabel => saveError != null
      ? 'Save failed'
      : saved < revision
      ? 'Saving…'
      : 'Saved';

  Future<void> _waveform() async {
    try {
      peaks = await api.waveform(id);
      if (!_closed) notifyListeners();
    } catch (e) {
      debugPrint('Waveform unavailable: $e');
    }
  }

  Future<void> _poll() async {
    if (_closed || _polling) return;
    _polling = true;
    try {
      final version = _seekVersion;
      final info = jsonDecode(await api.editorStatus());
      if (_closed || info['position'] == null) return;
      final old = (position, playing, saved, progress, saveError, error);
      if (!scrubbing &&
          version == _seekVersion &&
          (playing || info["playing"] == true)) {
        position = (info['position'] as int).clamp(0, duration);
      }
      playing = info['playing'];
      if (_stopAt != null && position >= _stopAt!) {
        seek(_stopAt!);
      }
      saved = info['saved'];
      progress = (info['progress'] as num).toDouble();
      if (info['saveError'] != '') {
        saveError = info['saveError'];
      } else if (saved == revision) {
        saveError = null;
      }
      if (info['error'] != '') error = info['error'];
      if (old != (position, playing, saved, progress, saveError, error)) {
        notifyListeners();
      }
    } catch (e) {
      if (!_closed) {
        error = e.toString();
        notifyListeners();
      }
    } finally {
      _polling = false;
    }
  }

  void select(String key) {
    selected = key;
    notifyListeners();
  }

  Future<void> command(EditorAction action, [double value = 0]) async {
    try {
      await api.editorCommand(action, value);
    } catch (e) {
      if (!_closed) {
        error = e.toString();
        notifyListeners();
      }
    }
  }

  int? _stopAt;
  Future<void> playSection(int a, int b) async {
    seek(a);
    _stopAt = b;
    await command(EditorAction.playPause);
  }

  void seek(int ms) {
    _stopAt = null;
    _seekVersion++;
    playing = false;
    position = grid.snap(ms, duration);
    notifyListeners();
    command(EditorAction.seek, position.toDouble());
  }

  void mark(bool start) {
    final boundary = grid.snap(position, duration);
    if (start && boundary == duration || !start && boundary == 0) return;
    if (start) {
      markIn = boundary;
      if ((markOut ?? duration) <= boundary) markOut = null;
    } else {
      markOut = boundary;
      if ((markIn ?? 0) >= boundary) markIn = null;
    }
    selected = 'layout';
    notifyListeners();
  }

  void clear() {
    markIn = null;
    markOut = null;
    selected = 'layout';
    notifyListeners();
  }

  void change(void Function(Json) fn) {
    if (blocked) return;
    final before = edit;
    history.change(fn);
    if (before != edit) _updated();
  }

  void changeLayout(void Function(Json) fn) =>
      change((value) => fn(value['layout']));
  void _updated() {
    _stopAt = null;
    revision++;
    drafts.clear();
    proposal = null;
    if (operation?.state != "running") operation = null;
    saveError = null;
    position = position.clamp(0, duration);
    _sending ??= _send();
    _refresh?.cancel();
    _refresh = Timer(const Duration(milliseconds: 550), () {
      token++;
      notifyListeners();
    });
    notifyListeners();
  }

  Future<void> _send() async {
    try {
      while (!_closed && _submitted < revision) {
        final next = revision;
        await api.updateEdit(id, jsonEncode(edit), next);
        _submitted = next;
      }
    } catch (e) {
      saveError = e.toString();
      if (!_closed) notifyListeners();
    } finally {
      _sending = null;
    }
  }

  @override
  Future<void> flushEdits() => flush();

  Future<void> flush() async {
    await _sending;
    if (_submitted < revision) {
      _sending = _send();
      await _sending;
    }
    if (_submitted < revision) throw StateError(saveError ?? 'Save failed');
    await api.saveProject();
    saved = _submitted;
    saveError = null;
    if (!_closed) notifyListeners();
  }

  Future<void> importVisualClip() async {
    if (blocked) return;
    String? raw;
    try {
      raw = await api.importVisualClip(id);
    } catch (e) {
      if (!_closed) {
        error = e.toString();
        notifyListeners();
      }
      return;
    }
    if (raw == null || _closed || blocked) return;
    final Json imported;
    try {
      imported = jsonDecode(raw) as Json;
    } catch (e) {
      error = 'Invalid visual clip data: $e';
      notifyListeners();
      return;
    }
    final projectDuration = (project['duration'] as int?) ?? 0;
    final mediaDuration = imported['mediaDurationMs'];
    if (mediaDuration is! int || mediaDuration <= 0) {
      error = 'Visual clip has invalid media duration.';
      notifyListeners();
      return;
    }
    final sourceStart = ((imported['sourceStartMs'] as int?) ?? 0).clamp(
      0,
      mediaDuration - 1,
    );
    final sourceEnd =
        ((imported['sourceEndMs'] as int?) ?? mediaDuration).clamp(
      sourceStart + 1,
      mediaDuration,
    );
    final desiredDuration = sourceEnd - sourceStart;
    final existing = visualClipsOf(edit);
    final preferredStart = timeline.sourceAt(position);

    var start = nextVisualClipStartMs(
      existing,
      preferredStart,
      desiredDuration,
      projectDuration,
    );
    var clipDuration = desiredDuration;

    if (start < 0) {
      // Full clip doesn't fit in any single free gap; clamp to the free gap at
      // the playhead if non-empty, otherwise the largest remaining free gap.
      final occupied = <(int, int)>[];
      for (final c in existing) {
        final s = (c['timelineStartMs'] as int).clamp(0, projectDuration);
        final end = (c['timelineEndMs'] as int).clamp(0, projectDuration);
        if (end > s) occupied.add((s, end));
      }
      occupied.sort((a, b) {
        final cmp = a.$1.compareTo(b.$1);
        return cmp != 0 ? cmp : a.$2.compareTo(b.$2);
      });
      final gaps = <(int, int)>[];
      var cursor = 0;
      for (final interval in occupied) {
        if (interval.$1 > cursor) gaps.add((cursor, interval.$1));
        cursor = max(cursor, interval.$2);
      }
      if (projectDuration > cursor) gaps.add((cursor, projectDuration));

      (int, int)? chosen;
      for (final gap in gaps) {
        if (preferredStart >= gap.$1 && preferredStart < gap.$2) {
          chosen = (preferredStart, gap.$2);
          break;
        }
      }
      if (chosen == null && gaps.isNotEmpty) {
        chosen = gaps.reduce(
          (best, next) => (next.$2 - next.$1) > (best.$2 - best.$1) ? next : best,
        );
      }
      if (chosen == null || chosen.$2 <= chosen.$1) {
        error = 'No free space left on the visual track.';
        notifyListeners();
        return;
      }
      start = chosen.$1;
      clipDuration = min(desiredDuration, chosen.$2 - chosen.$1);
    }

    final clip = clone(imported);
    clip['sourceStartMs'] = sourceStart;
    clip['sourceEndMs'] = sourceStart + clipDuration;
    clip['timelineStartMs'] = start;
    clip['timelineEndMs'] = start + clipDuration;
    clip['fitMode'] ??= 'fit';
    clip['origin'] ??= 'imported';
    clip['muted'] ??= false;
    clip['volume'] = (clip['volume'] as num?)?.toDouble() ?? 1.0;

    final nextClips = [...existing, clip];
    final validationError = validateVisualClips(nextClips, projectDuration);
    if (validationError != null) {
      error = validationError;
      notifyListeners();
      return;
    }
    sortVisualClips(nextClips);
    error = null;
    selectedVisualClipId = clip['id'] as String;
    selected = 'visualClip';
    change((state) => state['visualClips'] = nextClips);
  }

  void updateVisualClip(String clipId, void Function(Json clip) mutate) {
    if (blocked) return;
    final nextClips = visualClipsOf(edit);
    final index = nextClips.indexWhere((c) => c['id'] == clipId);
    if (index < 0) return;
    mutate(nextClips[index]);
    final validationError = validateVisualClips(
      nextClips,
      (project['duration'] as int?) ?? 0,
    );
    if (validationError != null) {
      error = validationError;
      notifyListeners();
      return;
    }
    sortVisualClips(nextClips);
    error = null;
    change((state) => state['visualClips'] = nextClips);
  }

  void removeVisualClip(String clipId) {
    if (blocked) return;
    final nextClips = visualClipsOf(edit);
    final before = nextClips.length;
    nextClips.removeWhere((c) => c['id'] == clipId);
    if (nextClips.length == before) return;
    if (selectedVisualClipId == clipId) {
      selectedVisualClipId = null;
      if (selected == 'visualClip') selected = 'layout';
    }
    error = null;
    change((state) {
      if (nextClips.isEmpty) {
        state.remove('visualClips');
      } else {
        state['visualClips'] = nextClips;
      }
    });
  }

  void undo(bool redo) {
    if (blocked) return;
    if (redo) {
      history.redo();
    } else {
      history.undo();
    }
    if (selectedVisualClipId != null && selectedVisualClip == null) {
      selectedVisualClipId = null;
      if (selected == 'visualClip') selected = 'layout';
    }
    markIn = markOut = null;
    _updated();
  }

  void cut(String action) {
    if (view.locks.isNotEmpty) {
      error = "Unlock linked tracks before cutting";
      refresh();
      return;
    }
    if (blocked) return;
    final t = timeline;
    final start = markIn ?? 0, end = markOut ?? duration;
    final split = grid.snap(position, duration);
    if (action == 'delete' && markIn == null && markOut == null) return;
    final next = switch (action) {
      'split' => t.split(split),
      'reset' => <List<int>>[
        [0, project['duration']],
      ],
      'trim' => t.slice(start, end),
      _ => t.remove(start, end),
    };
    if (Timeline(next).duration < grid.time(1) - 1 ||
        jsonEncode(next) == jsonEncode(t.ranges)) {
      error = action == 'split'
          ? 'Place the playhead inside a clip.'
          : 'Keep at least one frame.';
      notifyListeners();
      return;
    }
    error = null;
    markIn = markOut = null;
    change((state) => state['ranges'] = next);
    selected = 'layout';
    if (action == 'split') {
      markIn = split;
      final right = t.slice(split, t.duration).first;
      markOut = split + right[1] - right[0];
    }
    final target = action == 'split'
        ? split
        : action == 'trim'
        ? 0
        : start;
    final version = ++_seekVersion;
    position = target.clamp(0, duration);
    notifyListeners();
    _sending?.then((_) {
      if (!_closed && version == _seekVersion) seek(target);
    });
  }

  @override
  void dispose() {
    if (!kIsWeb) EditorLifecycle.setUp(null);
    _closed = true;
    cancelAnalysis();
    cancelSpeechAnalysis();
    _timer.cancel();
    _refresh?.cancel();
    super.dispose();
  }
}
