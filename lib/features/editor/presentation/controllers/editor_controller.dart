import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../../../../generated/recorder.g.dart';
import '../../../silence/domain/proposal.dart';
import '../../../studio/presentation/controllers/recording_controller.dart' show StudioCaptureResult;
import '../../domain/commands.dart';
import '../../domain/edit_model.dart';
import '../../domain/speech.dart';
import '../../domain/track_model.dart';
import '../widgets/assets_panel.dart' show AiPlaceholderDraft;
part 'analysis.dart';
part 'workbench.dart';

/// What went wrong, in words the user can read.
String errorText(Object error, String fallback) {
  final message = switch (error) {
    FormatException(:final message) => message,
    final PlatformException e => nativeMessage(e),
    _ => '$error',
  }.trim();
  return message.isEmpty ? fallback : message;
}

/// The Mac app's own errors arrive with their text as the code and only the
/// name of the Swift type as the message.
String nativeMessage(PlatformException error) =>
    error.message == 'MediaFailure' ? error.code : error.message ?? '';

class EditorController extends ChangeNotifier implements EditorLifecycle {
  EditorController(this.api, this.project)
    : history = EditHistory(_seedHistory(project)) {
    _usesClips =
        project['sourcesAdopted'] == true ||
        assets.isNotEmpty ||
        clips.isNotEmpty;
    if (!kIsWeb) EditorLifecycle.setUp(this);
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => _poll());
    _waveform();
  }

  static Json _seedHistory(Json project) {
    if (project['version'] == 2) migrateTracksToV3(project);
    final rawEdit = project['edit'] is Map
        ? clone(Map<String, dynamic>.from(project['edit'] as Map))
        : <String, dynamic>{
            'ranges': <dynamic>[],
            'layout': builtins()[tutorial]!,
            'volume': 1.0,
            'muted': false,
          };
    if ((project['version'] ?? 1) >= 2 ||
        project.containsKey('assets') ||
        project.containsKey('tracks') ||
        project.containsKey('clips') ||
        project.containsKey('groups') ||
        project.containsKey('assetFolders')) {
      rawEdit['assets'] = assetsOf(project);
      rawEdit['tracks'] = tracksOf(project);
      rawEdit['clips'] = clipsOf(project);
      rawEdit['groups'] = groupsOf(project);
      rawEdit['assetFolders'] = assetFoldersOf(project);
    }
    return rawEdit;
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
    'targetLufs': null,
    'toExportFolder': false,
  };

  final Json project;
  final EditHistory history;
  String get id => project['id'];
  Json get edit => history.value;
  Json get layout => edit['layout'];
  EditProposal? proposal, previewEdit;

  /// The changed edit while [previewEdit] is shown. Never saved.
  Json? _previewState;

  /// Waiting, running and finished analyses, oldest first.
  final _jobs = <OperationJob>[];

  /// The native side is working. A cancelled job holds it until that has stopped,
  /// because a new analysis would be refused before then.
  bool _analyzing = false;

  /// The silence and speech analysis the panels show: the running one, else the
  /// newest one.
  OperationJob? operation, speechOperation;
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
    revision++;
    saved = revision;
    lastSavedAt = DateTime.now().toUtc();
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

  /// Source ranges. In a project with clips they only record the first cuts, so
  /// use [editedTimeline] there.
  Timeline get timeline => Timeline(shownEdit['ranges'] ?? const []);

  // Reading these lists is cheap and happens many times per frame. They are
  // read-only: take `copyItems` of one before changing it.
  final _assets = ItemCache(), _tracks = ItemCache(), _clips = ItemCache();
  final _groups = ItemCache(), _folders = ItemCache(), _visuals = ItemCache();
  Object? _stored(String key) =>
      (shownEdit.containsKey(key) ? shownEdit : project)[key];

  List<Json> get assets => _assets.read(_stored('assets'));

  /// Timeline tracks, top to bottom. The first video track is in front.
  List<Json> get tracks => _tracks.read(_stored('tracks'));
  List<Json> get clips => _clips.read(_stored('clips'));
  List<Json> get groups => _groups.read(_stored('groups'));
  List<Json> get assetFolders => _folders.read(_stored('assetFolders'));
  List<Json> get visualClips => _visuals.read(edit['visualClips']);

  // Phase 11: YouTube project metadata & custom thumbnail getters.
  String get projectDescription => (project['description'] as String?) ?? '';
  List<String> get projectTags => project['tags'] is List
      ? [
          for (final t in project['tags'] as List)
            if (t is String && t.trim().isNotEmpty) t.trim(),
        ]
      : <String>[];
  String? get customThumbnailPath =>
      project['customThumbnailPath'] is String &&
              (project['customThumbnailPath'] as String).isNotEmpty
          ? project['customThumbnailPath'] as String
          : null;
  bool get hasCustomThumbnail => customThumbnailPath != null;
  int thumbnailVersion = 0;

  /// The project opened with clips or assets. `edit.ranges` then only records
  /// the original cuts, so deleting everything must not bring them back.
  late final bool _usesClips;
  bool get isEmptyContainer =>
      clips.isEmpty &&
      (_usesClips && assets.isEmpty ||
          ((edit['ranges'] as List?)?.isEmpty ?? true));
  bool get isMultiClipProject =>
      (project['version'] ?? 1) >= 2 &&
      (assets.isNotEmpty || clips.isNotEmpty || isEmptyContainer);
  int get duration {
    if (!isMultiClipProject) {
      return previewEdit == null && isEmptyContainer ? 0 : timeline.duration;
    }
    final current = clips;
    if (!identical(current, _measuredClips)) {
      _measuredClips = current;
      _clipsDuration = timelineDurationOf(current);
    }
    return _clipsDuration;
  }

  List<Json>? _measuredClips;
  int _clipsDuration = 0;

  /// Unified check for whether this project has usable audio in any project.
  bool get hasAudioTrack {
    if (((project['channels'] as num?)?.toInt() ?? 0) > 0) return true;
    final assetMap = <String, Json>{
      for (final a in assets)
        if (a['id'] is String) (a['id'] as String).toLowerCase(): a,
    };
    for (final c in clips) {
      if (c['muted'] == true) continue;
      final a = assetMap[(c['assetId'] as String? ?? '').toLowerCase()];
      if (a == null) continue;
      final channels = (a['channels'] as num?)?.toInt() ?? 0;
      final tracks = a['tracks'] is Map ? a['tracks'] as Map : const {};
      if (channels > 0 || tracks.containsKey('audio')) return true;
    }
    return false;
  }

  /// Clips heard on export whose asset carries audio, in timeline order.
  List<Json> get activeAudioClips => soundClipsOf(tracks, clips, assets);

  /// Effective canvas dimensions from active layout (falls back to project metadata).
  int get canvasWidth =>
      ((layout['width'] as num?) ?? (project['width'] as num?) ?? 1920).round();
  int get canvasHeight =>
      ((layout['height'] as num?) ?? (project['height'] as num?) ?? 1080)
          .round();

  /// Which streams (screen, camera, audio, video) the timeline uses.
  List<String> get activeTrackNames {
    if (isMultiClipProject) {
      final seen = <String>{};
      for (final c in clips) {
        final role = c['sourceRole'] as String?;
        if (role != null) seen.add(role);
      }
      if (hasAudioTrack) seen.add('audio');
      return seen.toList();
    }
    return [
      for (final k in ((project['trackIDs'] as Map?)?.keys ?? const []))
        k.toString(),
    ];
  }

  /// Persistence snapshot for MCP `save_project` and `get_active_project`.
  Json get persistenceState => {
    'savedRevision': saved,
    'currentRevision': revision,
    'dirty': isDirty,
    'lastSavedAt': lastSavedAt?.toIso8601String(),
    if (saveError != null) 'saveError': saveError,
  };

  DateTime? lastSavedAt;
  bool get isDirty => saved < revision;
  late final grid = FrameGrid(project['fps']);
  int _seekVersion = 0;
  void step(int delta) {
    selected = 'layout';
    seek(grid.time(grid.index(position) + delta));
  }

  /// The playhead in ms. During playback only this changes most of the time, so
  /// widgets that just show the position listen here and not to the controller.
  final playhead = ValueNotifier<int>(0);
  int get position => playhead.value;
  set position(int ms) => playhead.value = ms;
  int revision = 0, saved = 0;
  int token = DateTime.now().microsecondsSinceEpoch;
  int? markIn, markOut;
  String selected = 'layout';
  String? selectedVisualClipId;
  final Set<String> selectedClipIds = {};
  String? selectedGroupId;
  String? selectedTrackId;

  /// A track header is being dragged, so Escape belongs to that drag.
  bool draggingTrack = false;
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
  Json? get selectedVisualClip {
    final clipId = selectedVisualClipId;
    if (clipId == null) return null;
    for (final clip in visualClips) {
      if (clip['id'] == clipId) return clip;
    }
    return null;
  }
  List<Json> get selectedClips {
    if (selectedClipIds.isEmpty) return const [];
    return [
      for (final clip in clips)
        if (selectedClipIds.contains(clip['id'])) clip,
    ];
  }
  Json? get selectedClip {
    final list = selectedClips;
    if (list.isEmpty) return null;
    if (list.length == 1) return list.first;
    final firstId = selectedClipIds.first;
    for (final clip in list) {
      if (clip['id'] == firstId) return clip;
    }
    return list.first;
  }
  Json? get selectedGroup {
    final gid = selectedGroupId;
    if (gid != null) {
      for (final g in groups) {
        if (g['id'] == gid) return g;
      }
    }
    final list = selectedClips;
    if (list.isEmpty) return null;
    final shared = list.first['groupId'] as String?;
    if (shared == null) return null;
    if (list.every((c) => c['groupId'] == shared)) {
      for (final g in groups) {
        if (g['id'] == shared) return g;
      }
    }
    return null;
  }
  Json? assetById(String id) => _assets.find(_stored('assets'), id);
  Json? groupById(String id) => _groups.find(_stored('groups'), id);
  Json? clipById(String id) => _clips.find(_stored('clips'), id);
  String get saveLabel => saveError != null
      ? 'Save failed'
      : saved < revision
      ? 'Saving…'
      : 'Saved';

  int _peaksRevision = 0;

  /// In a project with clips the peaks follow the edited timeline, so an edit
  /// makes them old. A plain recording's peaks cover its source and never change.
  bool get waveformOutdated =>
      peaks.isEmpty || isMultiClipProject && _peaksRevision != revision;

  Future<void> _waveform() async {
    try {
      final version = revision;
      peaks = await api.waveform(id);
      _peaksRevision = version;
      if (!_closed) notifyListeners();
    } catch (e) {
      debugPrint('Waveform unavailable: $e');
    }
  }

  /// Reloads waveform peaks from native storage (used by MCP and after clip changes).
  Future<void> refreshWaveform() async {
    // They are read from the saved project.
    if (isMultiClipProject && isDirty) await flush();
    await _waveform();
  }

  Set<Object?> _shownClipIds() {
    if (!isMultiClipProject) return const {};
    final ms = _shownMs;
    return {
      for (final c in clips)
        if (_isAt(c, ms)) c['id'],
    };
  }

  Future<void> _poll() async {
    if (_closed || _polling) return;
    _polling = true;
    try {
      final version = _seekVersion;
      final info = jsonDecode(await api.editorStatus());
      if (_closed || info['position'] == null) return;
      final old = (playing, saved, progress, saveError, error);
      final shown = _shownClipIds();
      if (!scrubbing &&
          version == _seekVersion &&
          (playing || info['playing'] == true)) {
        position = ((info['position'] as num?)?.toInt() ?? 0).clamp(
          0,
          duration,
        );
      }
      playing = info['playing'] == true;
      if (_stopAt != null && position >= _stopAt!) {
        seek(_stopAt!);
      }
      saved = (info['saved'] as num?)?.toInt() ?? saved;
      progress = (info['progress'] as num?)?.toDouble() ?? progress;
      if (exportStatus['state'] == 'saving') {
        exportStatus['progress'] = progress;
      }
      final statusSaveError = info['saveError'] as String? ?? '';
      if (statusSaveError.isNotEmpty) {
        saveError = statusSaveError;
      } else if (saved == revision) {
        saveError = null;
      }
      final statusError = info['error'] as String? ?? '';
      if (statusError.isNotEmpty) error = statusError;
      // The canvas frames and panels follow the clips under the playhead.
      if (old != (playing, saved, progress, saveError, error) ||
          !setEquals(shown, _shownClipIds())) {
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

  void applyClipPreset(Json preset) => applyLayoutPreset(preset);

  /// Sets up tracks and frames from [preset] in one undo step. Clips with their
  /// own frame keep it unless [resetFrames]; a timeline with clips keeps its
  /// canvas size unless [changeCanvas].
  bool applyLayoutPreset(
    Json preset, {
    bool resetFrames = false,
    bool changeCanvas = false,
  }) {
    if (blocked) return false;
    if (!isMultiClipProject) {
      change((state) => replaceLayout(state, preset));
      return true;
    }
    final next = clone(edit);
    next['tracks'] ??= copyItems(tracks);
    applyPresetToEdit(
      next,
      preset,
      resetFrames: resetFrames,
      changeCanvas: changeCanvas,
    );
    final invalid = validateTracks(tracksOf(next), clipsOf(next));
    if (invalid != null) return _refuse(invalid);
    error = null;
    change(
      (state) => state
        ..clear()
        ..addAll(next),
    );
    return true;
  }

  /// The current canvas, tracks and frames as a preset, without media. Its
  /// `screen` and `camera` boxes follow the tracks, for recording with it.
  Json currentPreset() {
    if (tracks.isEmpty) return clone(layout);
    final preset = presetFromEdit(edit);
    final slots = slotsOf(preset);
    for (final role in ['screen', 'camera']) {
      final frame = slots
          .where((s) => s['suggestedRole'] == role)
          .firstOrNull?['frame'];
      if (frame is Map) preset[role] = clone(Map<String, dynamic>.from(frame));
    }
    return preset;
  }

  /// The track the canvas box for `'screen'` or `'camera'` edits while there are
  /// no clips to edit.
  Json? _boxTrack(String key) =>
      tracks.where((t) => t['suggestedRole'] == key).firstOrNull;

  void changeLayout(void Function(Json) fn) {
    if (blocked) return;
    if (!isMultiClipProject) {
      change((value) => fn(value['layout']));
      return;
    }
    final beforePreview = effectivePreviewLayout;
    final draft = clone(beforePreview);
    fn(draft);

    // The draft shows the visible clips' frames, so those must not leak into the
    // project layout when only the canvas changes.
    if (clips.isEmpty) {
      change((state) {
        replaceLayout(state, draft);
        for (final key in ['screen', 'camera']) {
          final id = _boxTrack(key)?['id'];
          if (id == null) continue;
          final track = (state['tracks'] as List).firstWhere(
            (t) => t['id'] == id,
          );
          if (track['locked'] != true && track['kind'] == 'video') {
            track['frame'] = clone(draft[key] as Json);
          }
        }
      });
      return;
    }
    final sizeChanged =
        !_valuesClose(draft['width'], beforePreview['width']) ||
        !_valuesClose(draft['height'], beforePreview['height']);
    final canvasChanged =
        sizeChanged ||
        draft['color'] != beforePreview['color'] ||
        draft['gradient'] != beforePreview['gradient'] ||
        draft['imageID'] != beforePreview['imageID'];
    if (canvasChanged) {
      change(
        (state) => updateCanvas(state, (layout) {
          if (sizeChanged) {
            resizeCanvas(
              layout,
              (draft['width'] as num).toDouble(),
              (draft['height'] as num).toDouble(),
            );
          }
          for (final key in ['color', 'gradient', 'imageID']) {
            if (draft[key] == null) {
              layout.remove(key);
            } else {
              layout[key] = draft[key];
            }
          }
        }),
      );
      return;
    }

    final screenChanged = !_layerStylesMatch(
      Map<String, dynamic>.from(draft['screen'] as Map),
      Map<String, dynamic>.from(beforePreview['screen'] as Map),
      includeVisible: true,
    );
    final cameraChanged = !_layerStylesMatch(
      Map<String, dynamic>.from(draft['camera'] as Map),
      Map<String, dynamic>.from(beforePreview['camera'] as Map),
      includeVisible: true,
    );

    if (screenChanged || cameraChanged) {
      final targetScreen = screenChanged ? activeLayerClipFor('screen') : null;
      final targetCamera = cameraChanged ? activeLayerClipFor('camera') : null;
      final canApplyScreen =
          targetScreen != null && !isFlattenedClip(targetScreen);
      final canApplyCamera =
          targetCamera != null && !isFlattenedClip(targetCamera);

      if (canApplyScreen || canApplyCamera) {
        final nextClips = copyItems(clips);
        var updatedClip = false;
        if (canApplyScreen) {
          final sid = targetScreen['id'] as String;
          final idx = nextClips.indexWhere((c) => c['id'] == sid);
          if (idx >= 0) {
            final style = clone(Map<String, dynamic>.from(draft['screen'] as Map));
            nextClips[idx]['layerOverride'] = style;
            nextClips[idx]['fitMode'] = style['fill'] == true ? 'fill' : 'fit';
            updatedClip = true;
          }
        }
        if (canApplyCamera) {
          final cid = targetCamera['id'] as String;
          final idx = nextClips.indexWhere((c) => c['id'] == cid);
          if (idx >= 0) {
            final style = clone(Map<String, dynamic>.from(draft['camera'] as Map));
            nextClips[idx]['layerOverride'] = style;
            nextClips[idx]['fitMode'] = style['fill'] == true ? 'fill' : 'fit';
            updatedClip = true;
          }
        }
        if (updatedClip) {
          _commit(
            nextAssets: assets,
            nextClips: nextClips,
            nextGroups: groups,
          );
        }
      }
    }
  }

  static bool _valuesClose(dynamic a, dynamic b, {double eps = 0.5}) {
    if (a == null && b == null) return true;
    if (a is num && b is num) return (a.toDouble() - b.toDouble()).abs() <= eps;
    return a == b;
  }

  static bool _layerStylesMatch(
    Json a,
    Json b, {
    double eps = 0.5,
    bool includeVisible = false,
  }) {
    for (final key in [
      'x',
      'y',
      'width',
      'height',
      'radius',
      'border',
      'padding',
      'opacity',
    ]) {
      final av = key == 'opacity' ? (a[key] ?? 1.0) : (a[key] ?? 0.0);
      final bv = key == 'opacity' ? (b[key] ?? 1.0) : (b[key] ?? 0.0);
      if (!_valuesClose(av, bv, eps: eps)) return false;
    }
    for (final key in [
      'borderColor',
      'matte',
      'fill',
      'mirror',
      'locked',
      'shape',
      if (includeVisible) 'visible',
    ]) {
      final av = switch (key) {
        'visible' || 'locked' => (a[key] as bool?) ?? true,
        'fill' || 'mirror' => (a[key] as bool?) ?? false,
        'shape' => (a[key] as String?) ?? 'rounded',
        'borderColor' => (a[key] as String?) ?? 'FFFFFF',
        'matte' => (a[key] as String?) ?? '0D1721',
        _ => a[key],
      };
      final bv = switch (key) {
        'visible' || 'locked' => (b[key] as bool?) ?? true,
        'fill' || 'mirror' => (b[key] as bool?) ?? false,
        'shape' => (b[key] as String?) ?? 'rounded',
        'borderColor' => (b[key] as String?) ?? 'FFFFFF',
        'matte' => (b[key] as String?) ?? '0D1721',
        _ => b[key],
      };
      if (av != bv) return false;
    }
    final ac = a['crop'];
    final bc = b['crop'];
    if (ac == null && bc == null) return true;
    if (ac is List && bc is List && ac.length == 4 && bc.length == 4) {
      for (var i = 0; i < 4; i++) {
        if (!_valuesClose(ac[i], bc[i], eps: min(eps, 0.005))) return false;
      }
      return true;
    }
    return false;
  }

  bool isFlattenedClip(Json clip) {
    final asset = assetById(clip['assetId'] as String? ?? '');
    return asset?['kind'] == 'flattened_legacy';
  }

  /// The frame [clip] is drawn in: its own, else its track's, else the canvas.
  Json effectiveClipLayerStyle(Json clip) =>
      resolveClipFrame(clip, tracks, layout);

  // Parked at the very end, the preview holds the last frame.
  int get _shownMs => min(position, max(0, duration - 1));

  static bool _isAt(Json clip, int ms) =>
      ms >= (clip['timelineStartMs'] as num) &&
      ms < (clip['timelineEndMs'] as num);

  /// Picks the clip currently governing the `'screen'` or `'camera'` canvas frame.
  /// Only a clip under the playhead qualifies, because that is the picture shown.
  /// The selected clip wins, then the one in front.
  Json? activeLayerClipFor(String key) {
    if (!isMultiClipProject) return null;
    bool matches(Json c) =>
        !isAudioClip(c) && (c['sourceRole'] == 'camera') == (key == 'camera');
    final ms = _shownMs;
    for (final c in selectedClips) {
      if (_isAt(c, ms) && matches(c)) return c;
    }
    return pictureClipsAt(tracks, clips, ms).where(matches).lastOrNull;
  }

  /// Moves a parked playhead to the selection when it lies outside it, so the
  /// frame box, inspector and picture all describe the same clip.
  void showSelection() {
    final picked = selectedClips;
    if (playing || blocked || picked.isEmpty) return;
    final ms = _shownMs;
    if (picked.any((c) => _isAt(c, ms))) return;
    final start = picked
        .map((c) => (c['timelineStartMs'] as num).toInt())
        .reduce(min);
    // Playhead positions sit on frames; take the first one inside the clip.
    final frame = grid.index(start);
    seek(grid.time(grid.time(frame) < start ? frame + 1 : frame));
  }

  /// Canvas layout merged with the active clip's per-clip `layerOverride` frames so
  /// the monitor drag box and inspector always match the pixels rendered natively.
  Json get effectivePreviewLayout {
    final merged = clone(layout);
    if (!isMultiClipProject) return merged;
    if (clips.isEmpty) {
      for (final key in ['screen', 'camera']) {
        final track = _boxTrack(key);
        if (track == null) continue;
        final frame = track['frame'] as Json?;
        merged[key] = frame == null ? fullCanvasFrame(layout) : clone(frame);
      }
      return merged;
    }
    final activeScreen = activeLayerClipFor('screen');
    if (activeScreen != null && !isFlattenedClip(activeScreen)) {
      merged['screen'] = effectiveClipLayerStyle(activeScreen);
    }
    final activeCamera = activeLayerClipFor('camera');
    if (activeCamera != null && !isFlattenedClip(activeCamera)) {
      merged['camera'] = effectiveClipLayerStyle(activeCamera);
    }
    return merged;
  }

  /// Layout for the canvas drag boxes. A kind of picture that is not shown at the
  /// playhead gets no box.
  Json get canvasBoxes {
    final boxes = effectivePreviewLayout;
    if (!isMultiClipProject || tracks.isEmpty) return boxes;
    for (final key in ['screen', 'camera']) {
      final clip = activeLayerClipFor(key);
      final track = clip == null ? null : trackOf(clip);
      final usable = clips.isEmpty
          ? _boxTrack(key) != null && _boxTrack(key)!['locked'] != true
          : clip != null && !isFlattenedClip(clip) && track?['locked'] != true;
      if (!usable) boxes[key]['visible'] = false;
    }
    return boxes;
  }

  /// Frames of the video tracks, back to front, for a project without clips.
  /// They show where a preset will put things and are never exported.
  List<Json> get emptyTrackFrames => clips.isNotEmpty
      ? const []
      : [
          for (final t in tracks.reversed)
            if (t['kind'] == 'video' &&
                t['hidden'] != true &&
                t['frame'] is Map &&
                t['frame']['visible'] != false)
              t,
        ];

  /// Detects same-track frame positioning conflicts among [clipIds] before grouping.
  /// Different tracks (such as a screen and a camera) are intentionally allowed distinct positions.
  List<GroupFrameConflict> detectGroupFrameConflicts(Iterable<String> clipIds) {
    final targetSet = clipIds.toSet();
    final byTrack = <String, List<Json>>{};
    for (final c in clips) {
      if (!targetSet.contains(c['id'])) continue;
      if (isAudioClip(c) || isFlattenedClip(c)) continue;
      byTrack.putIfAbsent(c['trackId'] as String, () => []).add(c);
    }
    final conflicts = <GroupFrameConflict>[];
    for (final entry in byTrack.entries) {
      final trackClips = entry.value;
      if (trackClips.length < 2) continue;
      final trackName = trackById(tracks, entry.key)?['name'] as String;
      final options = <GroupFrameOption>[];
      for (final c in trackClips) {
        final style = effectiveClipLayerStyle(c);
        final cid = c['id'] as String;
        final label = (c['label'] as String?)?.trim().isNotEmpty == true
            ? (c['label'] as String).trim()
            : trackName;
        final existingIdx = options.indexWhere(
          (opt) => _layerStylesMatch(opt.style, style),
        );
        if (existingIdx >= 0) {
          options[existingIdx].clipLabels.add(label);
        } else {
          options.add(
            GroupFrameOption(
              sourceClipId: cid,
              clipLabels: [label],
              style: style,
            ),
          );
        }
      }
      if (options.length >= 2) {
        conflicts.add(
          GroupFrameConflict(
            track: entry.key,
            trackName: trackName,
            canvasWidth: ((layout['width'] as num?) ?? 1920).toDouble(),
            canvasHeight: ((layout['height'] as num?) ?? 1080).toDouble(),
            options: options,
          ),
        );
      }
    }
    return conflicts;
  }
  void _syncProjectFromEdit() {
    if (edit.containsKey('assets')) project['assets'] = assetsOf(edit);
    if (edit.containsKey('tracks')) project['tracks'] = tracksOf(edit);
    if (edit.containsKey('clips')) project['clips'] = clipsOf(edit);
    if (edit.containsKey('groups')) project['groups'] = groupsOf(edit);
    if (edit.containsKey('assetFolders')) {
      project['assetFolders'] = assetFoldersOf(edit);
    }
    if ((project['version'] ?? 1) >= 2 &&
        (edit.containsKey('clips') || isEmptyContainer)) {
      project['editedDuration'] = duration;
    }
  }

  void syncV2FromProject() {
    if ((project['version'] ?? 1) < 2 &&
        !project.containsKey('assets') &&
        !project.containsKey('clips') &&
        !project.containsKey('groups') &&
        !project.containsKey('assetFolders')) {
      return;
    }
    final next = clone(history.value);
    next['assets'] = assetsOf(project);
    if (project.containsKey('tracks')) next['tracks'] = tracksOf(project);
    next['clips'] = clipsOf(project);
    next['groups'] = groupsOf(project);
    next['assetFolders'] = assetFoldersOf(project);
    history.value = next;
    _pruneClipSelection();
    if (hasAudioTrack) {
      unawaited(_waveform());
    } else if (peaks.isNotEmpty) {
      peaks = [];
    }
    refresh();
  }

  void _pruneClipSelection() {
    _pruneTrackSelection();
    final validClipIds = {for (final c in clips) c['id'] as String};
    selectedClipIds.removeWhere((cid) => !validClipIds.contains(cid));
    if (selectedGroupId != null && groupById(selectedGroupId!) == null) {
      selectedGroupId = null;
    }
    if (selectedClipIds.isEmpty && selectedGroupId == null) {
      if (selected == 'clip' || selected == 'group') selected = 'layout';
    } else if (selectedGroupId == null && selected == 'group') {
      selected = selectedClipIds.isNotEmpty ? 'clip' : 'layout';
    }
  }

  void _pruneTrackSelection() {
    if (trackById(tracks, selectedTrackId) == null) selectedTrackId = null;
  }

  void _updated() {
    _stopAt = null;
    _pruneTrackSelection();
    _syncProjectFromEdit();
    revision++;
    drafts.clear();
    proposal = null;
    if (operation?.active != true) operation = null;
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

  static const _dragSendInterval = Duration(milliseconds: 200);
  Completer<void>? _sendPause;
  bool _flushing = false;

  void _resumeSending() {
    _sendPause?.complete();
    _sendPause = null;
  }

  Future<void> _send() async {
    try {
      while (!_closed && _submitted < revision) {
        final next = revision;
        await api.updateEdit(id, jsonEncode(edit), next);
        _submitted = next;
        // Each update can rebuild the native timeline. While a clip is being
        // dragged a few per second are enough; the last one is always sent.
        if (history.grouping && !_closed && !_flushing) {
          final pause = _sendPause = Completer<void>();
          final timer = Timer(_dragSendInterval, _resumeSending);
          await pause.future;
          timer.cancel();
        }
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
    _flushing = true;
    _resumeSending();
    try {
      await _sending;
      if (_submitted < revision) {
        _sending = _send();
        await _sending;
      }
    } finally {
      _flushing = false;
    }
    if (_submitted < revision) throw StateError(saveError ?? 'Save failed');
    await savePublishTexts();
    await api.saveProject();
    saved = _submitted;
    lastSavedAt = DateTime.now().toUtc();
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
    final preferredStart = timeline.ranges.isEmpty ? 0 : timeline.sourceAt(position);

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
    _pruneClipSelection();
    markIn = markOut = null;
    _updated();
  }

  // =========================================================================
  // Phase 10: Multi-Clip Selection, Timeline Mutations & Asset Pool Bridge
  // =========================================================================

  /// Drags and context menus pass [show] false so the playhead stays put.
  void selectClip(String clipId, {bool additive = false, bool show = true}) {
    if (clipById(clipId) == null) return;
    if (additive) {
      if (selectedClipIds.contains(clipId)) {
        selectedClipIds.remove(clipId);
      } else {
        selectedClipIds.add(clipId);
      }
    } else {
      selectedClipIds
        ..clear()
        ..add(clipId);
    }
    selectedVisualClipId = null;
    final list = selectedClips;
    if (list.isEmpty) {
      selectedGroupId = null;
      if (selected == 'clip' || selected == 'group') selected = 'layout';
    } else {
      final firstGroup = list.first['groupId'] as String?;
      if (firstGroup != null && list.every((c) => c['groupId'] == firstGroup)) {
        selectedGroupId = firstGroup;
      } else {
        selectedGroupId = null;
      }
      selected = 'clip';
    }
    notifyListeners();
    if (show && !additive) showSelection();
  }

  void selectGroup(String groupId) {
    final group = groupById(groupId);
    if (group == null) return;
    final memberIds = [
      for (final cid in (group['clipIds'] as List? ?? const []))
        if (cid is String && clipById(cid) != null) cid,
    ];
    selectedClipIds
      ..clear()
      ..addAll(memberIds);
    selectedGroupId = groupId;
    selectedVisualClipId = null;
    selected = 'group';
    notifyListeners();
    showSelection();
  }

  void clearClipSelection() {
    if (selectedClipIds.isEmpty && selectedGroupId == null) return;
    selectedClipIds.clear();
    selectedGroupId = null;
    if (selected == 'clip' || selected == 'group') selected = 'layout';
    notifyListeners();
  }

  static bool _sameId(Object? a, Object? b) =>
      a is String && b is String && a.toLowerCase() == b.toLowerCase();

  bool _refuse(String message) {
    error = message;
    notifyListeners();
    return false;
  }

  static String _lockedMessage(Json track) =>
      'Track "${track['name']}" is locked.';

  /// Why [nextClips] cannot replace the current clips, when that would add,
  /// remove or change a clip on a locked track. Group links may change.
  String? lockedTrackError(List<Json> nextClips) {
    String contents(List<Json> list, Object? trackId) {
      final own = [
        for (final c in list)
          if (_sameId(c['trackId'], trackId)) {...c}..remove('groupId'),
      ]..sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
      return jsonEncode(own);
    }

    final current = clips;
    for (final t in tracks) {
      if (t['locked'] == true &&
          contents(current, t['id']) != contents(nextClips, t['id'])) {
        return _lockedMessage(t);
      }
    }
    return null;
  }

  bool _commit({
    required List<Json> nextAssets,
    required List<Json> nextClips,
    required List<Json> nextGroups,
    List<Json>? nextFolders,
    List<Json>? nextTracks,
  }) {
    final resolvedFolders = nextFolders ?? assetFolders;
    final resolvedTracks = nextTracks ?? tracks;
    final validationError = lockedTrackError(nextClips) ?? validateState(
      assets: nextAssets,
      tracks: resolvedTracks,
      clips: nextClips,
      groups: nextGroups,
      assetFolders: resolvedFolders,
    );
    if (validationError != null) {
      error = validationError;
      notifyListeners();
      return false;
    }
    error = null;
    change((state) {
      state['assets'] = nextAssets;
      state['tracks'] = resolvedTracks;
      state['clips'] = nextClips;
      state['groups'] = nextGroups;
      state['assetFolders'] = resolvedFolders;
    });
    _pruneClipSelection();
    return true;
  }

  void _ensureAssetRegisteredLocally(Json asset) {
    final assetId = (asset['id'] as String?)?.toLowerCase();
    if (assetId == null) return;
    final nextAssets = assetsOf(project);
    final idx = nextAssets.indexWhere(
      (a) => (a['id'] as String?)?.toLowerCase() == assetId,
    );
    if (idx >= 0) {
      nextAssets[idx] = clone(asset);
    } else {
      nextAssets.add(clone(asset));
    }
    project['version'] = 3;
    project['assets'] = nextAssets;
    final nextEdit = clone(history.value);
    nextEdit['assets'] = [for (final a in nextAssets) clone(a)];
    nextEdit['tracks'] = tracks;
    nextEdit['clips'] = clips;
    nextEdit['groups'] = groups;
    history.value = nextEdit;

    // Keep undo/redo snapshots consistent with newly created file-backed assets
    // so timeline undo never drops a disk-backed asset reference.
    void appendToSnapshot(Json snap) {
      if (!snap.containsKey('assets')) return;
      final list = assetsOf(snap);
      final pos = list.indexWhere(
        (a) => (a['id'] as String?)?.toLowerCase() == assetId,
      );
      if (pos >= 0) {
        list[pos] = clone(asset);
      } else {
        list.add(clone(asset));
      }
      snap['assets'] = list;
    }

    for (final snap in history.undoStack) {
      appendToSnapshot(snap);
    }
    for (final snap in history.redoStack) {
      appendToSnapshot(snap);
    }
  }

  int _resolveSyncedStart(
    List<Json> existingClips,
    List<String> trackIds,
    int preferredStartMs,
    int clipDurationMs,
  ) {
    var candidate = max(0, preferredStartMs);
    for (var pass = 0; pass < existingClips.length + 2; pass++) {
      var nextCandidate = candidate;
      for (final trackId in trackIds) {
        final resolved = resolveNonOverlappingStart(
          existingClips,
          trackId,
          candidate,
          clipDurationMs,
        );
        if (resolved > nextCandidate) nextCandidate = resolved;
      }
      if (nextCandidate == candidate) return candidate;
      candidate = nextCandidate;
    }
    return candidate;
  }

  Json _makeClip({
    required String id,
    required String assetId,
    required String trackId,
    required String sourceRole,
    required int sourceStartMs,
    required int sourceEndMs,
    required int timelineStartMs,
    required int timelineEndMs,
    String? label,
    String? groupId,
    required bool muted,
    required double volume,
    String fitMode = 'fit',
    Json? layerOverride,
    required bool placeholder,
  }) => {
    'id': id,
    'assetId': assetId,
    'trackId': trackId,
    'sourceRole': sourceRole,
    'sourceStartMs': sourceStartMs,
    'sourceEndMs': sourceEndMs,
    'timelineStartMs': timelineStartMs,
    'timelineEndMs': timelineEndMs,
    'label': label,
    'groupId': groupId,
    'muted': muted,
    'volume': volume,
    'fitMode': fitMode,
    'layerOverride': layerOverride,
    'placeholder': placeholder,
  };

  /// The streams of [asset] that become clips, picture first.
  static List<String> _rolesOf(Json asset) {
    final streams = asset['tracks'] is Map ? asset['tracks'] as Map : const {};
    final hasAudio =
        ((asset['channels'] as num?)?.toInt() ?? 0) > 0 ||
        streams.containsKey('audio');
    return switch (asset['kind']) {
      'screen_camera' => ['screen', 'camera', if (hasAudio) 'audio'],
      'screen_only' => ['screen', if (hasAudio) 'audio'],
      'camera_only' => ['camera', if (hasAudio) 'audio'],
      'audio' => ['audio'],
      _ => ['video'],
    };
  }

  /// Chooses a track for every role, adding missing ones to [nextTracks]:
  /// the requested track, else the selected one, else the role's usual track.
  Map<String, Json> _placeRoles(
    Json asset,
    List<String> roles,
    List<Json> nextTracks,
    List<Json> existingClips,
    Json? requested,
  ) {
    final placed = <String, Json>{};
    bool usualFor(Json track, String role) =>
        track['suggestedRole'] == role ||
        existingClips.any(
          (c) => _sameId(c['trackId'], track['id']) && c['sourceRole'] == role,
        );
    final combined = roles.contains('screen') && roles.contains('camera');
    final selection = trackById(nextTracks, selectedTrackId);
    if (requested != null) {
      final role = requested['kind'] == 'audio'
          ? 'audio'
          : combined && usualFor(requested, 'camera')
          ? 'camera'
          : roles.first;
      if (roles.contains(role)) placed[role] = requested;
    }
    if (selection != null && selection['locked'] != true) {
      for (final role in roles) {
        if (placed.containsKey(role) || placed.containsValue(selection)) {
          continue;
        }
        if ((role == 'audio') != (selection['kind'] == 'audio')) continue;
        // A take with two pictures only uses a selected track meant for one of
        // them; anything else could cover the camera with the screen.
        if (combined && role != 'audio' && !usualFor(selection, role)) continue;
        placed[role] = selection;
      }
    }
    for (final role in roles) {
      if (placed.containsKey(role)) continue;
      final free = [
        for (final t in nextTracks)
          if (!placed.containsValue(t)) t,
      ];
      placed[role] =
          trackForRole(free, existingClips, role) ??
          _addTrackFor(role, asset, nextTracks);
    }
    return placed;
  }

  /// Why [asset] cannot be placed on the track [trackId], or null when it can.
  String? assetTrackError(Json asset, String trackId) {
    final track = trackById(tracks, trackId);
    if (track == null) return 'Track not found.';
    if (track['locked'] == true) return _lockedMessage(track);
    final audio = track['kind'] == 'audio';
    if (isScriptAsset(asset) ||
        !_rolesOf(asset).any((role) => (role == 'audio') == audio)) {
      return 'Track "${track['name']}" does not take this asset.';
    }
    return null;
  }

  Json _addTrackFor(String role, Json asset, List<Json> nextTracks) {
    final kind = role == 'audio' ? 'audio' : 'video';
    final track = makeTrack(
      id: newUuid(),
      kind: kind,
      name: uniqueTrackName(nextTracks, switch (role) {
        'screen' => 'Screen',
        'camera' => 'Camera',
        'audio' => asset['kind'] == 'audio' ? 'Audio' : 'Microphone',
        _ => 'Video',
      }),
      suggestedRole: role,
      frame: role == 'screen' || role == 'camera'
          ? _recordedFrame(role, asset)
          : null,
    );
    final videos = nextTracks.where((t) => t['kind'] == 'video').length;
    nextTracks.insert(
      role == 'screen' ? videos : newTrackIndex(nextTracks, kind),
      track,
    );
    return track;
  }

  /// The frame a recorded picture starts with: the tutorial layout for a screen
  /// and camera take, the full canvas for a camera on its own.
  Json _recordedFrame(String role, Json asset) {
    final source = asset['kind'] == 'screen_camera'
        ? builtins()[tutorial]!
        : clone(layout);
    resizeCanvas(
      source,
      (layout['width'] as num).toDouble(),
      (layout['height'] as num).toDouble(),
    );
    final frame = clone(source[role] as Json)
      ..['visible'] = true
      ..['fill'] = role == 'camera';
    if (asset['kind'] == 'camera_only') {
      frame.addAll({
        'x': 0.0,
        'y': 0.0,
        'width': layout['width'],
        'height': layout['height'],
        'shape': 'rectangle',
        'radius': 0.0,
        'border': 0.0,
        'padding': 0.0,
      });
    }
    return frame;
  }

  bool _coversCanvas(Json? frame) =>
      frame == null ||
      (frame['x'] as num) <= 0 &&
          (frame['y'] as num) <= 0 &&
          (frame['width'] as num) >= (layout['width'] as num) &&
          (frame['height'] as num) >= (layout['height'] as num);

  /// Adds one clip (or an auto-grouped screen/camera/audio cluster) from [asset]
  /// as a single undoable step. Returns the primary clip ID on success.
  /// [trackId] asks for a track; [append] places the take at the end of the
  /// tracks it goes to, or of the timeline when it needs a new track. [track] is an older name for [trackId]; values that are
  /// not a track id are ignored.
  String? addClipFromAsset(
    Json asset, {
    int? startMs,
    String? trackId,
    String? track,
    bool append = false,
  }) {
    if (blocked) return null;
    if (isScriptAsset(asset)) {
      error =
          'Scripts are reference assets and cannot be placed on the timeline.';
      notifyListeners();
      return null;
    }
    final assetId = asset['id'] as String?;
    final mediaDuration = (asset['mediaDurationMs'] as num?)?.toInt() ?? 0;
    if (assetId == null || mediaDuration <= 0) {
      error = 'Asset has invalid identifier or duration.';
      notifyListeners();
      return null;
    }

    final nextTracks = copyItems(tracks);
    final requested = trackById(nextTracks, trackId ?? track);
    if (trackId != null && requested == null) {
      _refuse('Track not found.');
      return null;
    }
    if (requested?['locked'] == true) {
      _refuse(_lockedMessage(requested!));
      return null;
    }
    if (trackId != null) {
      final reason = assetTrackError(asset, trackId);
      if (reason != null) {
        _refuse(reason);
        return null;
      }
    }

    final trackCount = nextTracks.length;
    final nextAssets = copyItems(assets);
    if (!nextAssets.any(
      (a) => (a['id'] as String?)?.toLowerCase() == assetId.toLowerCase(),
    )) {
      nextAssets.add(clone(asset));
    }
    final nextClips = copyItems(clips);
    final nextGroups = copyItems(groups);
    final kind = asset['kind'] as String? ?? 'imported_video';
    final isPlaceholder = kind == 'ai_placeholder';
    final isImage = kind == 'image';
    final initialDuration = isImage ? min(5000, mediaDuration) : mediaDuration;
    final label = asset['label'] as String?;
    final roles = _rolesOf(asset);
    // Music or a voice plays along with other sound instead of after it.
    final placed = kind == 'audio' && requested == null && !append
        ? {
            'audio': freeAudioTrack(
              nextTracks,
              nextClips,
              max(0, startMs ?? position),
              initialDuration,
            ),
          }
        : _placeRoles(asset, roles, nextTracks, nextClips, requested);
    final targetIds = [for (final t in placed.values) t['id'] as String];

    // On a new track the take could otherwise cover what is already there.
    final newTrack = nextTracks.length > trackCount;
    final preferredStart = append
        ? timelineDurationOf([
            for (final c in nextClips)
              if (newTrack || targetIds.any((id) => _sameId(id, c['trackId']))) c,
          ])
        : max(0, startMs ?? position);
    final placedStart = _resolveSyncedStart(
      nextClips,
      targetIds,
      preferredStart,
      initialDuration,
    );
    // Footage laid over existing clips starts silent; on its own it is heard.
    final overOthers = nextClips.any(
      (c) =>
          (c['timelineStartMs'] as int) < placedStart + initialDuration &&
          (c['timelineEndMs'] as int) > placedStart,
    );

    final shouldGroup = roles.length > 1;
    final groupId = shouldGroup ? newUuid() : null;
    final createdClipIds = <String>[];

    for (final role in roles) {
      final clipId = newUuid();
      createdClipIds.add(clipId);
      final target = placed[role]!;
      final carriesAudio = switch (role) {
        'audio' => true,
        'video' =>
          !isImage && !isPlaceholder && (kind == 'flattened_legacy' || !overOthers),
        _ =>
          !roles.contains('audio') &&
              ((asset['channels'] as num?)?.toInt() ?? 0) > 0,
      };
      final trackFrame = target['frame'] as Json?;
      // A camera filling the canvas would hide the screen recorded with it.
      final own =
          role == 'camera' &&
              kind == 'screen_camera' &&
              _coversCanvas(trackFrame)
          ? _recordedFrame(role, asset)
          : null;
      final frame = own ?? trackFrame;
      final fill = frame == null ? role == 'camera' : frame['fill'] == true;
      final takeCameraId = asset['metadata']?['takeCameraId'];
      nextClips.add(
        _makeClip(
          id: clipId,
          assetId:
              role == 'camera' &&
                  kind == 'screen_camera' &&
                  takeCameraId is String &&
                  assetById(takeCameraId) != null
              ? takeCameraId
              : assetId,
          trackId: target['id'] as String,
          sourceRole: role,
          sourceStartMs: 0,
          sourceEndMs: initialDuration,
          timelineStartMs: placedStart,
          timelineEndMs: placedStart + initialDuration,
          label: label,
          groupId: groupId,
          muted: !carriesAudio,
          volume: carriesAudio ? 1.0 : 0.0,
          fitMode: fill ? 'fill' : 'fit',
          layerOverride: own,
          placeholder: isPlaceholder,
        ),
      );
    }

    if (groupId != null) {
      nextGroups.add({
        'id': groupId,
        'name': (label != null && label.isNotEmpty)
            ? label
            : 'Clip ${nextGroups.length + 1}',
        'clipIds': createdClipIds,
        'color': null,
        'createdAt': DateTime.now().millisecondsSinceEpoch / 1000.0,
      });
    }

    project['version'] = 3;
    final ok = _commit(
      nextAssets: nextAssets,
      nextTracks: nextTracks,
      nextClips: nextClips,
      nextGroups: nextGroups,
    );
    if (!ok) return null;

    selectedClipIds
      ..clear()
      ..addAll(createdClipIds);
    selectedGroupId = groupId;
    selectedVisualClipId = null;
    selected = groupId != null ? 'group' : 'clip';
    notifyListeners();
    showSelection();
    return createdClipIds.first;
  }

  /// Moves a clip (or its entire linked group atomically) so no member goes below 0ms.
  /// Only a clip without a group can change track.
  void moveClip(
    String clipId,
    int newTimelineStartMs, {
    String? targetTrackId,
  }) {
    if (blocked) return;
    final nextClips = copyItems(clips);
    final targetIdx = nextClips.indexWhere((c) => c['id'] == clipId);
    if (targetIdx < 0) return;
    final target = nextClips[targetIdx];
    final origStart = target['timelineStartMs'] as int;
    final groupId = target['groupId'] as String?;

    if (groupId != null) {
      final members = [for (final c in nextClips) if (c['groupId'] == groupId) c];
      final minStart = members
          .map((c) => c['timelineStartMs'] as int)
          .reduce(min);
      final delta = max(newTimelineStartMs - origStart, -minStart);
      if (delta == 0) return;
      for (final m in members) {
        m['timelineStartMs'] = (m['timelineStartMs'] as int) + delta;
        m['timelineEndMs'] = (m['timelineEndMs'] as int) + delta;
      }
    } else {
      final clampedStart = max(0, newTimelineStartMs);
      final span = (target['timelineEndMs'] as int) - origStart;
      final trackChanged =
          targetTrackId != null && !_sameId(target['trackId'], targetTrackId);
      if (clampedStart == origStart && !trackChanged) return;
      if (trackChanged) {
        final destination = trackById(tracks, targetTrackId);
        if (destination == null) {
          _refuse('Track not found.');
          return;
        }
        if (isAudioClip(target) != (destination['kind'] == 'audio')) {
          _refuse('Track "${destination['name']}" does not take this clip.');
          return;
        }
        target['trackId'] = destination['id'];
      }
      target['timelineStartMs'] = clampedStart;
      target['timelineEndMs'] = clampedStart + span;
    }

    _commit(nextAssets: assets, nextClips: nextClips, nextGroups: groups);
  }

  /// Puts clips where a drag left them, in one undo step.
  bool placeClips(List<Json> nextClips) =>
      !blocked &&
      _commit(nextAssets: assets, nextClips: nextClips, nextGroups: groups);

  /// Atomically shifts all selected clips (and any linked group-mates) by [deltaMs].
  void moveSelectedClips(int deltaMs) {
    if (blocked || selectedClipIds.isEmpty || deltaMs == 0) return;
    final nextClips = copyItems(clips);
    final movingIds = Set<String>.from(selectedClipIds);
    for (final c in nextClips) {
      if (movingIds.contains(c['id']) && c['groupId'] is String) {
        final gid = c['groupId'] as String;
        for (final other in nextClips) {
          if (other['groupId'] == gid) movingIds.add(other['id'] as String);
        }
      }
    }
    final moving = [
      for (final c in nextClips)
        if (movingIds.contains(c['id'])) c,
    ];
    if (moving.isEmpty) return;
    final minStart = moving
        .map((c) => c['timelineStartMs'] as int)
        .reduce(min);
    final effectiveDelta = max(deltaMs, -minStart);
    if (effectiveDelta == 0) return;
    for (final c in moving) {
      c['timelineStartMs'] = (c['timelineStartMs'] as int) + effectiveDelta;
      c['timelineEndMs'] = (c['timelineEndMs'] as int) + effectiveDelta;
    }
    _commit(nextAssets: assets, nextClips: nextClips, nextGroups: groups);
  }

  /// Trims the start and/or end of a single clip strictly within `[0, asset.mediaDurationMs]`
  /// and adjacent same-track neighbor bounds.
  void trimClip(
    String clipId, {
    int? newTimelineStartMs,
    int? newTimelineEndMs,
  }) {
    if (blocked) return;
    final current = clips;
    final idx = current.indexWhere((c) => c['id'] == clipId);
    if (idx < 0) return;
    final clip = current[idx];
    final asset = assetById(clip['assetId'] as String);
    if (asset == null) return;
    final mediaDuration = asset['mediaDurationMs'] as int;
    var tlStart = clip['timelineStartMs'] as int;
    var tlEnd = clip['timelineEndMs'] as int;
    var srcStart = clip['sourceStartMs'] as int;
    var srcEnd = clip['sourceEndMs'] as int;

    var prevBound = 0;
    int? nextBound;
    for (final other in current) {
      if (other['id'] == clipId ||
          !_sameId(other['trackId'], clip['trackId'])) {
        continue;
      }
      final os = other['timelineStartMs'] as int;
      final oe = other['timelineEndMs'] as int;
      if (oe <= tlStart && oe > prevBound) prevBound = oe;
      if (os >= tlEnd && (nextBound == null || os < nextBound)) nextBound = os;
    }

    final minLen = max(1, min(100, tlEnd - tlStart));
    var changed = false;

    if (newTimelineStartMs != null) {
      final minDelta = max(prevBound - tlStart, -srcStart);
      final maxDelta = (tlEnd - tlStart) - minLen;
      final delta = (newTimelineStartMs - tlStart)
          .clamp(minDelta, max(minDelta, maxDelta))
          .toInt();
      if (delta != 0) {
        tlStart += delta;
        srcStart += delta;
        changed = true;
      }
    }

    if (newTimelineEndMs != null) {
      final minDelta = -((tlEnd - tlStart) - minLen);
      final upperFromTrack = nextBound == null
          ? mediaDuration - srcEnd
          : nextBound - tlEnd;
      final maxDelta = min(upperFromTrack, mediaDuration - srcEnd);
      final delta = (newTimelineEndMs - tlEnd)
          .clamp(min(minDelta, maxDelta), maxDelta)
          .toInt();
      if (delta != 0) {
        tlEnd += delta;
        srcEnd += delta;
        changed = true;
      }
    }

    if (!changed) return;
    final nextClips = copyItems(current);
    nextClips[idx].addAll({
      'timelineStartMs': tlStart,
      'timelineEndMs': tlEnd,
      'sourceStartMs': srcStart,
      'sourceEndMs': srcEnd,
    });
    _commit(nextAssets: assets, nextClips: nextClips, nextGroups: groups);
  }

  /// Splits the target clip (or entire linked group) at the current [position].
  void splitClipAtPlayhead({String? clipId}) {
    if (blocked) return;
    final splitMs = position;
    final nextClips = copyItems(clips);
    final nextGroups = copyItems(groups);

    Json? target;
    if (clipId != null) {
      for (final c in nextClips) {
        if (c['id'] == clipId) {
          target = c;
          break;
        }
      }
    } else {
      for (final c in nextClips) {
        if (selectedClipIds.contains(c['id']) &&
            (c['timelineStartMs'] as int) < splitMs &&
            (c['timelineEndMs'] as int) > splitMs) {
          target = c;
          break;
        }
      }
      target ??= () {
        for (final c in nextClips) {
          if ((c['timelineStartMs'] as int) < splitMs &&
              (c['timelineEndMs'] as int) > splitMs) {
            return c;
          }
        }
        return null;
      }();
    }

    if (target == null) {
      error = 'Place the playhead inside a clip to split.';
      notifyListeners();
      return;
    }

    final targetStart = target['timelineStartMs'] as int;
    final targetEnd = target['timelineEndMs'] as int;
    if (splitMs <= targetStart || splitMs >= targetEnd) {
      error = 'Place the playhead inside the clip to split.';
      notifyListeners();
      return;
    }

    final groupId = target['groupId'] as String?;
    if (groupId != null) {
      final groupIdx = nextGroups.indexWhere((g) => g['id'] == groupId);
      final leftIds = <String>[];
      final rightIds = <String>[];
      final rightGroupId = newUuid();
      final members = [for (final c in nextClips) if (c['groupId'] == groupId) c];

      for (final m in members) {
        final ms = m['timelineStartMs'] as int;
        final me = m['timelineEndMs'] as int;
        final ss = m['sourceStartMs'] as int;
        if (splitMs > ms && splitMs < me) {
          final offset = splitMs - ms;
          final rightClip = clone(m);
          final rightId = newUuid();
          rightClip['id'] = rightId;
          rightClip['timelineStartMs'] = splitMs;
          rightClip['sourceStartMs'] = ss + offset;
          rightClip['groupId'] = rightGroupId;
          m['timelineEndMs'] = splitMs;
          m['sourceEndMs'] = ss + offset;
          leftIds.add(m['id'] as String);
          rightIds.add(rightId);
          nextClips.add(rightClip);
        } else if (me <= splitMs) {
          leftIds.add(m['id'] as String);
        } else {
          m['groupId'] = rightGroupId;
          rightIds.add(m['id'] as String);
        }
      }

      if (groupIdx >= 0) {
        final origGroup = nextGroups[groupIdx];
        if (leftIds.isEmpty) {
          nextGroups.removeAt(groupIdx);
        } else {
          origGroup['clipIds'] = leftIds;
        }
        if (rightIds.isNotEmpty) {
          nextGroups.add({
            'id': rightGroupId,
            'name': '${origGroup['name']} (2)',
            'clipIds': rightIds,
            'color': origGroup['color'],
            'createdAt': DateTime.now().millisecondsSinceEpoch / 1000.0,
          });
        }
      }

      final ok = _commit(
        nextAssets: assets,
        nextClips: nextClips,
        nextGroups: nextGroups,
      );
      if (ok && rightIds.isNotEmpty) {
        selectedClipIds
          ..clear()
          ..addAll(rightIds);
        selectedGroupId = rightGroupId;
        selected = 'group';
        notifyListeners();
      }
      return;
    }

    final offset = splitMs - targetStart;
    final srcStart = target['sourceStartMs'] as int;
    final rightClip = clone(target);
    final rightId = newUuid();
    rightClip['id'] = rightId;
    rightClip['timelineStartMs'] = splitMs;
    rightClip['sourceStartMs'] = srcStart + offset;
    target['timelineEndMs'] = splitMs;
    target['sourceEndMs'] = srcStart + offset;
    nextClips.add(rightClip);

    final ok = _commit(
      nextAssets: assets,
      nextClips: nextClips,
      nextGroups: nextGroups,
    );
    if (ok) {
      selectedClipIds
        ..clear()
        ..add(rightId);
      selectedGroupId = null;
      selected = 'clip';
      notifyListeners();
    }
  }

  /// Duplicates a clip (or entire linked group) immediately after its end.
  void duplicateClip(String clipId) {
    if (blocked) return;
    final nextClips = copyItems(clips);
    final nextGroups = copyItems(groups);
    final idx = nextClips.indexWhere((c) => c['id'] == clipId);
    if (idx < 0) return;
    final target = nextClips[idx];
    final groupId = target['groupId'] as String?;

    if (groupId != null) {
      final members = [for (final c in nextClips) if (c['groupId'] == groupId) c];
      final origMin = members.map((c) => c['timelineStartMs'] as int).reduce(min);
      final origMax = members.map((c) => c['timelineEndMs'] as int).reduce(max);
      final totalSpan = origMax - origMin;
      final memberTracks = {for (final m in members) m['trackId'] as String}.toList();
      final startMs = _resolveSyncedStart(nextClips, memberTracks, origMax, totalSpan);
      final newGroupId = newUuid();
      final newIds = <String>[];
      for (final m in members) {
        final copy = clone(m);
        final newId = newUuid();
        final relStart = (m['timelineStartMs'] as int) - origMin;
        final span = (m['timelineEndMs'] as int) - (m['timelineStartMs'] as int);
        copy['id'] = newId;
        copy['timelineStartMs'] = startMs + relStart;
        copy['timelineEndMs'] = startMs + relStart + span;
        copy['groupId'] = newGroupId;
        newIds.add(newId);
        nextClips.add(copy);
      }
      final origGroup = nextGroups.firstWhere(
        (g) => g['id'] == groupId,
        orElse: () => {'name': 'Group', 'color': null},
      );
      nextGroups.add({
        'id': newGroupId,
        'name': '${origGroup['name']} Copy',
        'clipIds': newIds,
        'color': origGroup['color'],
        'createdAt': DateTime.now().millisecondsSinceEpoch / 1000.0,
      });
      final ok = _commit(
        nextAssets: assets,
        nextClips: nextClips,
        nextGroups: nextGroups,
      );
      if (ok) {
        selectedClipIds
          ..clear()
          ..addAll(newIds);
        selectedGroupId = newGroupId;
        selected = 'group';
        notifyListeners();
        showSelection();
      }
      return;
    }

    final span =
        (target['timelineEndMs'] as int) - (target['timelineStartMs'] as int);
    final startMs = resolveNonOverlappingStart(
      nextClips,
      target['trackId'] as String,
      target['timelineEndMs'] as int,
      span,
    );
    final copy = clone(target);
    final newId = newUuid();
    copy['id'] = newId;
    copy['timelineStartMs'] = startMs;
    copy['timelineEndMs'] = startMs + span;
    copy['groupId'] = null;
    nextClips.add(copy);
    final ok = _commit(
      nextAssets: assets,
      nextClips: nextClips,
      nextGroups: nextGroups,
    );
    if (ok) {
      selectedClipIds
        ..clear()
        ..add(newId);
      selectedGroupId = null;
      selected = 'clip';
      notifyListeners();
      showSelection();
    }
  }

  /// Swaps a clip with its immediate neighbor on the same track (`-1` earlier, `+1` later).
  void reorderClip(String clipId, int direction) {
    if (blocked || direction == 0) return;
    final nextClips = copyItems(clips);
    final targetIdx = nextClips.indexWhere((c) => c['id'] == clipId);
    if (targetIdx < 0) return;
    final trackId = nextClips[targetIdx]['trackId'];
    final sameTrack = [
      for (final c in nextClips)
        if (_sameId(c['trackId'], trackId)) c,
    ]..sort(
        (a, b) => (a['timelineStartMs'] as int).compareTo(
          b['timelineStartMs'] as int,
        ),
      );
    final pos = sameTrack.indexWhere((c) => c['id'] == clipId);
    final neighborPos = direction < 0 ? pos - 1 : pos + 1;
    if (pos < 0 || neighborPos < 0 || neighborPos >= sameTrack.length) return;

    final first = direction < 0 ? sameTrack[neighborPos] : sameTrack[pos];
    final second = direction < 0 ? sameTrack[pos] : sameTrack[neighborPos];
    final baseStart = first['timelineStartMs'] as int;
    final firstDur = (first['timelineEndMs'] as int) - baseStart;
    final secondDur =
        (second['timelineEndMs'] as int) - (second['timelineStartMs'] as int);
    final gap = max(
      0,
      (second['timelineStartMs'] as int) - (first['timelineEndMs'] as int),
    );
    second['timelineStartMs'] = baseStart;
    second['timelineEndMs'] = baseStart + secondDur;
    first['timelineStartMs'] = baseStart + secondDur + gap;
    first['timelineEndMs'] = baseStart + secondDur + gap + firstDur;

    _commit(nextAssets: assets, nextClips: nextClips, nextGroups: groups);
  }

  static bool isClipHidden(Json clip) {
    final override = clip['layerOverride'];
    return override is Map && override['visible'] == false;
  }

  /// Shows or hides [clip] with its own frame, which is dropped again when it
  /// says no more than the track's frame.
  void _setVisible(Json clip, bool visible) {
    final inherited = _inheritedFrame(clip);
    final style = effectiveClipLayerStyle(clip)..['visible'] = visible;
    clip['layerOverride'] =
        _layerStylesMatch(style, inherited, eps: 0, includeVisible: true)
        ? null
        : style;
  }

  Json _inheritedFrame(Json clip) =>
      resolveClipFrame({...clip, 'layerOverride': null}, tracks, layout);

  void setClipVisibility(String clipId, bool visible) {
    if (blocked) return;
    final nextClips = copyItems(clips);
    final idx = nextClips.indexWhere((c) => c['id'] == clipId);
    if (idx < 0) return;
    final clip = nextClips[idx];
    if (isAudioClip(clip)) return;
    _setVisible(clip, visible);
    _commit(nextAssets: assets, nextClips: nextClips, nextGroups: groups);
  }

  /// Toggles visibility for all selected non-audio clips in a single undo step.
  void toggleSelectedClipsVisibility() {
    if (blocked || selectedClipIds.isEmpty) return;
    final nextClips = copyItems(clips);
    final targets = [
      for (final c in nextClips)
        if (selectedClipIds.contains(c['id']) && !isAudioClip(c)) c,
    ];
    if (targets.isEmpty) return;
    final shouldShow = targets.every(isClipHidden);
    for (final clip in targets) {
      _setVisible(clip, shouldShow);
    }
    _commit(nextAssets: assets, nextClips: nextClips, nextGroups: groups);
  }

  void updateClipProps(String clipId, void Function(Json clip) mutate) {
    if (blocked) return;
    final nextClips = copyItems(clips);
    final idx = nextClips.indexWhere((c) => c['id'] == clipId);
    if (idx < 0) return;
    final clip = nextClips[idx];
    final fit = clip['fitMode'];
    mutate(clip);
    if (clip['fitMode'] != fit) syncFrameFill(clip);
    _commit(nextAssets: assets, nextClips: nextClips, nextGroups: groups);
  }

  /// Non-destructively removes a clip (or whole group) from the timeline while
  /// preserving its source asset inside `assets[]`.
  void removeClip(String clipId, {bool deleteWholeGroup = true}) {
    if (blocked) return;
    final nextClips = copyItems(clips);
    final nextGroups = copyItems(groups);
    final targetIdx = nextClips.indexWhere((c) => c['id'] == clipId);
    if (targetIdx < 0) return;
    final groupId = nextClips[targetIdx]['groupId'] as String?;
    final removeIds = <String>{clipId};
    if (deleteWholeGroup && groupId != null) {
      for (final c in nextClips) {
        if (c['groupId'] == groupId) removeIds.add(c['id'] as String);
      }
    }
    nextClips.removeWhere((c) => removeIds.contains(c['id']));
    nextGroups.removeWhere((g) {
      final remaining = [
        for (final cid in (g['clipIds'] as List? ?? const []))
          if (cid is String && !removeIds.contains(cid)) cid,
      ];
      if (remaining.isEmpty) return true;
      g['clipIds'] = remaining;
      return false;
    });
    _commit(nextAssets: assets, nextClips: nextClips, nextGroups: nextGroups);
  }

  void removeSelectedClips() {
    if (blocked || selectedClipIds.isEmpty) return;
    final removeIds = {...selectedClipIds};
    final nextClips = copyItems(clips);
    final nextGroups = copyItems(groups);
    final before = nextClips.length;
    nextClips.removeWhere((c) => removeIds.contains(c['id']));
    if (nextClips.length == before) return;
    nextGroups.removeWhere((g) {
      final remaining = [
        for (final cid in (g['clipIds'] as List? ?? const []))
          if (cid is String && !removeIds.contains(cid)) cid,
      ];
      if (remaining.isEmpty) return true;
      g['clipIds'] = remaining;
      return false;
    });
    _commit(nextAssets: assets, nextClips: nextClips, nextGroups: nextGroups);
  }

  /// Groups 2+ selected (or explicit) clips into a new `ClipGroup` in 1 undo step.
  /// When [resolvedTrackLayouts] maps a track id to a chosen `LayerStyle`,
  /// applies that frame style to every non-flattened member clip on that track
  /// while preserving each clip's own visibility flag.
  String? groupSelectedClips({
    List<String>? clipIds,
    String? name,
    String? color,
    Map<String, Json>? resolvedTrackLayouts,
  }) {
    if (blocked) return null;
    final nextClips = copyItems(clips);
    final nextGroups = copyItems(groups);
    final validClipSet = {for (final c in nextClips) c['id'] as String};
    final targetIds = {
      for (final cid in (clipIds ?? selectedClipIds))
        if (validClipSet.contains(cid)) cid,
    }.toList();
    if (targetIds.length < 2) {
      error = 'Select at least 2 clips to group.';
      notifyListeners();
      return null;
    }

    final targetSet = targetIds.toSet();
    // Detach target clips from any prior groups and prune empty groups.
    nextGroups.removeWhere((g) {
      final remaining = [
        for (final cid in (g['clipIds'] as List? ?? const []))
          if (cid is String && !targetSet.contains(cid)) cid,
      ];
      if (remaining.isEmpty) return true;
      g['clipIds'] = remaining;
      return false;
    });

    final newGroupId = newUuid();
    for (final c in nextClips) {
      if (targetSet.contains(c['id'])) {
        c['groupId'] = newGroupId;
        final chosen = resolvedTrackLayouts?[c['trackId']];
        if (chosen != null && !isFlattenedClip(c)) {
          final copy = clone(chosen);
          copy['visible'] = !isClipHidden(c);
          c['layerOverride'] = copy;
          c['fitMode'] = copy['fill'] == true ? 'fill' : 'fit';
        }
      }
    }
    final trimmedName = name?.trim();
    nextGroups.add({
      'id': newGroupId,
      'name': (trimmedName != null && trimmedName.isNotEmpty)
          ? trimmedName
          : 'Group ${nextGroups.length + 1}',
      'clipIds': targetIds,
      'color': color,
      'createdAt': DateTime.now().millisecondsSinceEpoch / 1000.0,
    });

    final ok = _commit(
      nextAssets: assets,
      nextClips: nextClips,
      nextGroups: nextGroups,
    );
    if (!ok) return null;
    selectedClipIds
      ..clear()
      ..addAll(targetSet);
    selectedGroupId = newGroupId;
    selected = 'group';
    notifyListeners();
    return newGroupId;
  }

  void ungroupClips(String groupId) {
    if (blocked) return;
    final nextClips = copyItems(clips);
    final nextGroups = copyItems(groups);
    final before = nextGroups.length;
    nextGroups.removeWhere((g) => g['id'] == groupId);
    if (nextGroups.length == before) return;
    for (final c in nextClips) {
      if (c['groupId'] == groupId) c['groupId'] = null;
    }
    final ok = _commit(
      nextAssets: assets,
      nextClips: nextClips,
      nextGroups: nextGroups,
    );
    if (ok && selectedGroupId == groupId) {
      selectedGroupId = null;
      selected = selectedClipIds.isNotEmpty ? 'clip' : 'layout';
      notifyListeners();
    }
  }

  void renameGroup(String groupId, String name) {
    if (blocked) return;
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final nextGroups = copyItems(groups);
    final idx = nextGroups.indexWhere((g) => g['id'] == groupId);
    if (idx < 0) return;
    nextGroups[idx]['name'] = trimmed;
    _commit(nextAssets: assets, nextClips: clips, nextGroups: nextGroups);
  }

  void updateGroupColor(String groupId, String? color) {
    if (blocked) return;
    final nextGroups = copyItems(groups);
    final idx = nextGroups.indexWhere((g) => g['id'] == groupId);
    if (idx < 0) return;
    nextGroups[idx]['color'] = (color != null && color.trim().isEmpty)
        ? null
        : color?.trim();
    _commit(nextAssets: assets, nextClips: clips, nextGroups: nextGroups);
  }

  void renameAsset(String assetId, String newLabel) {
    if (blocked) return;
    final trimmed = newLabel.trim();
    if (trimmed.isEmpty) return;
    final nextAssets = copyItems(assets);
    final idx = nextAssets.indexWhere(
      (a) => (a['id'] as String?)?.toLowerCase() == assetId.toLowerCase(),
    );
    if (idx < 0) return;
    nextAssets[idx]['label'] = trimmed;
    _commit(nextAssets: nextAssets, nextClips: clips, nextGroups: groups);
  }

  static String _clampLabelUtf8(String value, int maxBytes) {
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
    return out.isEmpty ? 'Script' : out;
  }

  String? _resolveFolderId(String? folderId) {
    if (folderId == null || folderId.isEmpty) return null;
    final key = folderId.toLowerCase();
    for (final f in assetFolders) {
      final id = f['id'];
      if (id is String && id.toLowerCase() == key) return id;
    }
    return null;
  }

  Json? addScriptAsset(
    String label,
    String scriptText, {
    String? folderId,
  }) {
    if (blocked) return null;
    final trimmedLabel = label.trim();
    if (trimmedLabel.isEmpty) {
      error = 'Script label cannot be empty.';
      notifyListeners();
      return null;
    }
    String? resolvedFolderId;
    if (folderId != null && folderId.isNotEmpty) {
      resolvedFolderId = _resolveFolderId(folderId);
      if (resolvedFolderId == null) {
        error = 'Destination folder not found.';
        notifyListeners();
        return null;
      }
    }
    final asset = <String, dynamic>{
      'id': newUuid(),
      'kind': 'script',
      'label': trimmedLabel,
      'relativeMediaPath': null,
      'mediaDurationMs': 1,
      'width': 0,
      'height': 0,
      'fps': 0.0,
      'audioRate': 0.0,
      'channels': 0,
      'tracks': <String, dynamic>{},
      'createdAt': DateTime.now().millisecondsSinceEpoch / 1000.0,
      'origin': 'recorded',
      'folderId': resolvedFolderId,
      'metadata': <String, dynamic>{'scriptText': scriptText},
    };
    final nextAssets = [...assets, asset];
    final prevVersion = project['version'];
    project['version'] = 3;
    final ok = _commit(
      nextAssets: nextAssets,
      nextClips: clips,
      nextGroups: groups,
    );
    if (!ok) {
      project['version'] = prevVersion;
      return null;
    }
    return clone(asset);
  }

  bool updateScriptAsset(
    String assetId,
    String scriptText, {
    String? label,
  }) {
    if (blocked) return false;
    final nextAssets = copyItems(assets);
    final idx = nextAssets.indexWhere(
      (a) => (a['id'] as String?)?.toLowerCase() == assetId.toLowerCase(),
    );
    if (idx < 0) return false;
    final asset = nextAssets[idx];
    if (!isScriptAsset(asset)) {
      error = 'Asset is not a script reference asset.';
      notifyListeners();
      return false;
    }
    if (label != null) {
      final trimmed = label.trim();
      if (trimmed.isNotEmpty) {
        asset['label'] = trimmed;
      }
    }
    final meta = asset['metadata'] is Map
        ? clone(Map<String, dynamic>.from(asset['metadata'] as Map))
        : <String, dynamic>{};
    meta['scriptText'] = scriptText;
    asset['metadata'] = meta;
    return _commit(
      nextAssets: nextAssets,
      nextClips: clips,
      nextGroups: groups,
    );
  }

  // =========================================================================
  // Phase 11: Asset Folders, Extended Asset Metadata & YouTube Metadata
  // =========================================================================

  Json? createAssetFolder(String name, {String? parentId}) {
    if (blocked) return null;
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      error = 'Folder name cannot be empty.';
      notifyListeners();
      return null;
    }
    if (utf8.encode(trimmed).length > maxFolderNameBytes) {
      error = 'Folder name must be at most $maxFolderNameBytes UTF-8 bytes.';
      notifyListeners();
      return null;
    }
    final nextFolders = copyItems(assetFolders);
    if (nextFolders.length >= maxAssetFolders) {
      error = 'Too many asset folders (maximum $maxAssetFolders).';
      notifyListeners();
      return null;
    }
    String? normalizedParentId;
    if (parentId != null && parentId.isNotEmpty) {
      final parent = nextFolders.where(
        (f) => (f['id'] as String?)?.toLowerCase() == parentId.toLowerCase(),
      );
      if (parent.isEmpty) {
        error = 'Parent folder not found.';
        notifyListeners();
        return null;
      }
      normalizedParentId = parent.first['id'] as String;
    }
    final folder = <String, dynamic>{
      'id': newUuid(),
      'name': trimmed,
      'parentId': normalizedParentId,
      'createdAt': DateTime.now().millisecondsSinceEpoch / 1000.0,
    };
    nextFolders.add(folder);
    final ok = _commit(
      nextAssets: assets,
      nextClips: clips,
      nextGroups: groups,
      nextFolders: nextFolders,
    );
    return ok ? clone(folder) : null;
  }

  bool renameAssetFolder(String folderId, String name) {
    if (blocked) return false;
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      error = 'Folder name cannot be empty.';
      notifyListeners();
      return false;
    }
    if (utf8.encode(trimmed).length > maxFolderNameBytes) {
      error = 'Folder name must be at most $maxFolderNameBytes UTF-8 bytes.';
      notifyListeners();
      return false;
    }
    final nextFolders = copyItems(assetFolders);
    final idx = nextFolders.indexWhere(
      (f) => (f['id'] as String?)?.toLowerCase() == folderId.toLowerCase(),
    );
    if (idx < 0) return false;
    nextFolders[idx]['name'] = trimmed;
    return _commit(
      nextAssets: assets,
      nextClips: clips,
      nextGroups: groups,
      nextFolders: nextFolders,
    );
  }

  bool moveAssetFolder(String folderId, String? newParentId) {
    if (blocked) return false;
    final nextFolders = copyItems(assetFolders);
    final targetKey = folderId.toLowerCase();
    final idx = nextFolders.indexWhere(
      (f) => (f['id'] as String?)?.toLowerCase() == targetKey,
    );
    if (idx < 0) return false;

    String? resolvedParentId;
    if (newParentId != null && newParentId.isNotEmpty) {
      final parentKey = newParentId.toLowerCase();
      if (parentKey == targetKey) {
        error = 'A folder cannot be moved into itself.';
        notifyListeners();
        return false;
      }
      final byId = <String, Json>{
        for (final f in nextFolders)
          if (f['id'] is String) (f['id'] as String).toLowerCase(): f,
      };
      final dest = byId[parentKey];
      if (dest == null) {
        error = 'Destination folder not found.';
        notifyListeners();
        return false;
      }
      // Prevent circular chains: walk ancestors of dest.
      var cursor = dest['parentId'];
      final visited = <String>{parentKey};
      while (cursor is String) {
        final cKey = cursor.toLowerCase();
        if (cKey == targetKey) {
          error = 'Cannot move a folder into one of its descendants.';
          notifyListeners();
          return false;
        }
        if (!visited.add(cKey)) break;
        cursor = byId[cKey]?['parentId'];
      }
      resolvedParentId = dest['id'] as String;
    }

    if (nextFolders[idx]['parentId'] == resolvedParentId) return true;
    nextFolders[idx]['parentId'] = resolvedParentId;
    return _commit(
      nextAssets: assets,
      nextClips: clips,
      nextGroups: groups,
      nextFolders: nextFolders,
    );
  }

  Future<DeleteAssetFolderResult> deleteAssetFolder(
    String folderId, {
    String onNonEmpty = 'move_to_root',
    String? moveContentsTo,
  }) async {
    if (blocked) {
      throw StateError('Editor is busy.');
    }
    final result = deleteAssetFolderFromState(
      folders: assetFolders,
      assets: assets,
      clips: clips,
      folderId: folderId,
      onNonEmpty: onNonEmpty,
      moveContentsTo: moveContentsTo,
    );

    if (result.deletedAssetIds.isEmpty) {
      final ok = _commit(
        nextAssets: result.assets,
        nextClips: clips,
        nextGroups: groups,
        nextFolders: result.folders,
      );
      if (!ok) {
        throw StateError(error ?? 'Failed to delete folder.');
      }
      return result;
    }

    // Delete unreferenced assets inside the deleted subtree from native storage.
    for (final aid in result.deletedAssetIds) {
      await api.deleteAsset(id, aid);
    }

    final deletedAssetKeys = {
      for (final aid in result.deletedAssetIds) aid.toLowerCase(),
    };
    project['assets'] = [for (final a in result.assets) clone(a)];
    project['assetFolders'] = [for (final f in result.folders) clone(f)];

    final nextEdit = clone(history.value);
    nextEdit['assets'] = result.assets;
    nextEdit['assetFolders'] = result.folders;
    nextEdit['tracks'] = tracks;
    nextEdit['clips'] = clips;
    nextEdit['groups'] = groups;
    history.value = nextEdit;

    bool referencesDeletedAsset(Json snap) {
      for (final aid in result.deletedAssetIds) {
        if (clipUsedCount(clipsOf(snap), aid) > 0) return true;
      }
      return false;
    }

    history.undoStack.removeWhere(referencesDeletedAsset);
    history.redoStack.removeWhere(referencesDeletedAsset);
    for (final stack in [history.undoStack, history.redoStack]) {
      for (final snap in stack) {
        if (snap.containsKey('assets')) {
          snap['assets'] = [
            for (final a in assetsOf(snap))
              if (!deletedAssetKeys.contains(
                (a['id'] as String?)?.toLowerCase(),
              ))
                a,
          ];
        }
        if (snap.containsKey('assetFolders')) {
          final deletedFolderKeys = {
            for (final fid in result.deletedFolderIds) fid.toLowerCase(),
          };
          snap['assetFolders'] = [
            for (final f in assetFoldersOf(snap))
              if (!deletedFolderKeys.contains(
                (f['id'] as String?)?.toLowerCase(),
              ))
                f,
          ];
        }
      }
    }

    error = null;
    _updated();
    return result;
  }

  bool moveAssetToFolder(String assetId, String? folderId) {
    if (blocked) return false;
    final nextAssets = copyItems(assets);
    final idx = nextAssets.indexWhere(
      (a) => (a['id'] as String?)?.toLowerCase() == assetId.toLowerCase(),
    );
    if (idx < 0) return false;

    String? resolvedFolderId;
    if (folderId != null && folderId.isNotEmpty) {
      final matches = assetFolders.where(
        (f) => (f['id'] as String?)?.toLowerCase() == folderId.toLowerCase(),
      );
      if (matches.isEmpty) {
        error = 'Destination folder not found.';
        notifyListeners();
        return false;
      }
      resolvedFolderId = matches.first['id'] as String;
    }

    if (nextAssets[idx]['folderId'] == resolvedFolderId) return true;
    nextAssets[idx]['folderId'] = resolvedFolderId;
    return _commit(nextAssets: nextAssets, nextClips: clips, nextGroups: groups);
  }

  bool updateAssetMetadata(
    String assetId, {
    String? label,
    String? folderId,
    bool clearFolderId = false,
    String? prompt,
    String? scriptBeatRef,
    String? transcriptRef,
  }) {
    if (blocked) return false;
    final nextAssets = copyItems(assets);
    final idx = nextAssets.indexWhere(
      (a) => (a['id'] as String?)?.toLowerCase() == assetId.toLowerCase(),
    );
    if (idx < 0) return false;
    final asset = nextAssets[idx];

    if (label != null) {
      final trimmed = label.trim();
      if (trimmed.isNotEmpty) {
        asset['label'] = trimmed;
      }
    }
    if (clearFolderId) {
      asset['folderId'] = null;
    } else if (folderId != null && folderId.isNotEmpty) {
      final matches = assetFolders.where(
        (f) => (f['id'] as String?)?.toLowerCase() == folderId.toLowerCase(),
      );
      if (matches.isEmpty) {
        error = 'Destination folder not found.';
        notifyListeners();
        return false;
      }
      asset['folderId'] = matches.first['id'] as String;
    }

    final meta = asset['metadata'] is Map
        ? clone(Map<String, dynamic>.from(asset['metadata'] as Map))
        : <String, dynamic>{};
    var metaChanged = false;
    if (prompt != null) {
      final t = prompt.trim();
      if (t.isEmpty) {
        meta.remove('prompt');
      } else {
        meta['prompt'] = t;
      }
      metaChanged = true;
    }
    if (scriptBeatRef != null) {
      final t = scriptBeatRef.trim();
      if (t.isEmpty) {
        meta.remove('scriptBeatRef');
      } else {
        meta['scriptBeatRef'] = t;
      }
      metaChanged = true;
    }
    if (transcriptRef != null) {
      final t = transcriptRef.trim();
      if (t.isEmpty) {
        meta.remove('transcriptRef');
      } else {
        meta['transcriptRef'] = t;
      }
      metaChanged = true;
    }
    if (metaChanged) {
      asset['metadata'] = meta.isEmpty ? null : meta;
    }

    return _commit(nextAssets: nextAssets, nextClips: clips, nextGroups: groups);
  }

  Future<void> updateProjectMetadata({
    String? name,
    String? description,
    List<String>? tags,
  }) async {
    final normalizedTags = tags == null ? null : normalizeProjectTags(tags);
    await api.updateProjectMetadata(id, name, description, normalizedTags);
    if (name != null) {
      final trimmed = name.trim();
      if (trimmed.isNotEmpty) project['name'] = trimmed;
    }
    if (description != null) {
      project['description'] = description.length > maxDescriptionChars
          ? description.substring(0, maxDescriptionChars)
          : description;
    }
    if (normalizedTags != null) {
      project['tags'] = normalizedTags;
    }
    revision++;
    saved = revision;
    lastSavedAt = DateTime.now().toUtc();
    refresh();
  }

  Timer? _textsTimer;
  Future<void> _textsSaving = Future.value();
  bool _textsUnsaved = false;

  /// Keeps what each platform gets instead of the title, description and tags, while it is typed.
  /// Saved after a short pause, and by [flush].
  void writePublishTexts(Json? texts) {
    project['publishTexts'] = texts;
    _textsUnsaved = true;
    _textsTimer?.cancel();
    _textsTimer = Timer(const Duration(milliseconds: 600), () async {
      try {
        await savePublishTexts();
      } catch (x) {
        error = errorText(x, 'The texts for publishing were not saved.');
        refresh();
      }
    });
  }

  Future<void> savePublishTexts() async {
    _textsTimer?.cancel();
    // One after the other, so that an older text never ends up last.
    await _textsSaving;
    if (!_textsUnsaved) return;
    _textsUnsaved = false;
    final texts = project['publishTexts'];
    final saving = api.setPublishTexts(
      id,
      texts == null ? null : jsonEncode(texts),
    );
    _textsSaving = saving.catchError((_) {});
    try {
      await saving;
    } catch (_) {
      _textsUnsaved = true;
      rethrow;
    }
    lastSavedAt = DateTime.now().toUtc();
    refresh();
  }

  Future<String?> getCustomThumbnailFilePath() => api.getProjectThumbnailPath(id);

  Future<void> clearCustomThumbnail() async {
    await api.clearProjectThumbnail(id);
    project.remove('customThumbnailPath');
    thumbnailVersion++;
    revision++;
    saved = revision;
    lastSavedAt = DateTime.now().toUtc();
    refresh();
  }

  Future<String?> exportProjectThumbnail() {
    final suggested = (exportConfig['filename'] as String?)?.trim().isNotEmpty ==
            true
        ? (exportConfig['filename'] as String).trim()
        : ((project['name'] as String?)?.trim().isNotEmpty == true
              ? (project['name'] as String).trim()
              : 'thumbnail');
    return api.exportProjectThumbnail(id, suggested);
  }

  Future<Json?> createAiPlaceholderAsset(
    AiPlaceholderDraft draft, {
    bool autoPlace = false,
  }) async {
    if (blocked) return null;
    try {
      final raw = await api.createAiPlaceholder(
        id,
        draft.label,
        draft.durationMs,
        draft.width,
        draft.height,
        draft.prompt,
        draft.scriptBeatRef,
        draft.transcriptRef,
      );
      final asset = jsonDecode(raw) as Json;
      _ensureAssetRegisteredLocally(asset);
      error = null;
      if (autoPlace) {
        addClipFromAsset(asset, startMs: position);
      } else {
        notifyListeners();
      }
      return asset;
    } catch (e) {
      if (!_closed) {
        error = e.toString();
        notifyListeners();
      }
      return null;
    }
  }

  Future<Json?> importMediaAsset({bool autoPlace = false}) async {
    if (blocked) return null;
    try {
      final raw = await api.importAsset(id);
      if (raw == null || _closed) return null;
      final asset = jsonDecode(raw) as Json;
      _ensureAssetRegisteredLocally(asset);
      error = null;
      if (autoPlace) {
        addClipFromAsset(asset, startMs: position);
      } else {
        notifyListeners();
      }
      return asset;
    } catch (e) {
      if (!_closed) {
        error = e.toString();
        notifyListeners();
      }
      return null;
    }
  }

  /// Adds the files the user picks. Empty when they cancel or it fails, with the
  /// reason in [error].
  Future<List<Json>> importMediaAssets() async {
    if (blocked) return const [];
    try {
      final added = [
        for (final raw in await api.importAssets(id)) jsonDecode(raw) as Json,
      ];
      if (_closed) return const [];
      added.forEach(_ensureAssetRegisteredLocally);
      error = null;
      notifyListeners();
      return added;
    } catch (e) {
      if (!_closed) {
        error = errorText(e, 'Import failed.');
        notifyListeners();
      }
      return const [];
    }
  }

  /// Copies a file of the approved import folder into the project.
  Future<Json> importFromFolder(
    String path, {
    String? label,
    String origin = 'imported',
  }) => _addNewAsset(() => api.importFolderFile(id, path, label, origin));

  /// Speaks [text] into a new audio asset, on this device.
  Future<Json> createVoice(
    String text, {
    String? voiceId,
    String? language,
    double? rate,
    double? pitch,
    String? label,
  }) => _addNewAsset(
    () => api.createVoiceAsset(
      VoiceRequest(
        projectId: id,
        text: text,
        voiceId: voiceId,
        language: language,
        rate: rate,
        pitch: pitch,
        label: label,
      ),
    ),
  );

  Future<Json> _addNewAsset(Future<String> Function() create) async {
    if (blocked) throw const FormatException('Editor busy');
    final asset = jsonDecode(await create()) as Json;
    if (_closed) throw const FormatException('Project closed');
    _ensureAssetRegisteredLocally(asset);
    notifyListeners();
    return asset;
  }

  /// An open audio track with nothing between [start] and [start] + [length]:
  /// the selected one, else the first, else a new one. [name] asks for a track
  /// with that name.
  Json freeAudioTrack(
    List<Json> nextTracks,
    List<Json> nextClips,
    int start,
    int length, {
    String? name,
  }) {
    bool isFree(Json track) =>
        track['kind'] == 'audio' &&
        track['locked'] != true &&
        track['muted'] != true &&
        (name == null || track['name'] == name) &&
        !nextClips.any(
          (c) =>
              _sameId(c['trackId'], track['id']) &&
              (c['timelineStartMs'] as int) < start + length &&
              (c['timelineEndMs'] as int) > start,
        );
    final free = nextTracks.where(isFree);
    final selection = free.where((t) => t['id'] == selectedTrackId);
    if (selection.firstOrNull ?? free.firstOrNull case final track?) {
      return track;
    }
    final track = makeTrack(
      id: newUuid(),
      kind: 'audio',
      name: uniqueTrackName(nextTracks, name ?? 'Audio'),
    );
    nextTracks.insert(newTrackIndex(nextTracks, 'audio'), track);
    return track;
  }

  /// Puts the whole sound of [asset] at [startMs] in one undo step and returns
  /// the new clip. It goes to [trackId], or to a free audio track named
  /// [trackName], which is added when there is none, so it never overlaps other
  /// sound on a track. Throws a [FormatException] when it cannot be placed.
  Json placeAudio(
    Json asset, {
    required int startMs,
    double volume = 1,
    String? trackId,
    String? trackName,
  }) {
    if (blocked) throw const FormatException('Editor busy');
    if (!_rolesOf(asset).contains('audio')) {
      throw const FormatException('This asset has no sound of its own.');
    }
    final length = (asset['mediaDurationMs'] as num?)?.toInt() ?? 0;
    if (length <= 0 || startMs < 0) {
      throw const FormatException('Invalid start time or asset duration.');
    }
    if (volume.isNaN || volume < 0 || volume > 1) {
      throw const FormatException('Volume must be between 0 and 1.');
    }
    final nextTracks = copyItems(tracks);
    final Json track;
    if (trackId != null) {
      final reason = assetTrackError(asset, trackId);
      if (reason != null) throw FormatException(reason);
      track = trackById(nextTracks, trackId)!;
      if (track['kind'] != 'audio') {
        throw FormatException(
          'Track "${track['name']}" is not an audio track.',
        );
      }
    } else {
      track = freeAudioTrack(
        nextTracks,
        clips,
        startMs,
        length,
        name: trackName,
      );
    }
    final clip = _makeClip(
      id: newUuid(),
      assetId: asset['id'] as String,
      trackId: track['id'] as String,
      sourceRole: 'audio',
      sourceStartMs: 0,
      sourceEndMs: length,
      timelineStartMs: startMs,
      timelineEndMs: startMs + length,
      label: asset['label'] as String?,
      muted: false,
      volume: volume,
      placeholder: false,
    );
    project['version'] = 3;
    final placed = _commit(
      nextAssets: [
        ...assets,
        if (assetById(asset['id'] as String) == null) clone(asset),
      ],
      nextTracks: nextTracks,
      nextClips: [...copyItems(clips), clip],
      nextGroups: groups,
    );
    if (!placed) throw FormatException(error ?? 'Could not place the sound.');
    selectClip(clip['id'] as String, show: false);
    return clone(clip);
  }

  Future<void> deleteAsset(String assetId) async {
    final used = clipUsedCount(clips, assetId);
    if (used > 0) {
      final msg =
          'Asset is used by $used timeline ${used == 1 ? "clip" : "clips"}. Remove those clips first.';
      error = msg;
      notifyListeners();
      throw StateError(msg);
    }
    await api.deleteAsset(id, assetId);
    final key = assetId.toLowerCase();
    final nextAssets = [
      for (final a in assets)
        if ((a['id'] as String?)?.toLowerCase() != key) a,
    ];
    project['assets'] = [for (final a in nextAssets) clone(a)];
    final nextEdit = clone(history.value);
    nextEdit['assets'] = nextAssets;
    nextEdit['tracks'] = tracks;
    nextEdit['clips'] = clips;
    nextEdit['groups'] = groups;
    history.value = nextEdit;

    bool referencesAsset(Json snap) => clipUsedCount(clipsOf(snap), assetId) > 0;
    history.undoStack.removeWhere(referencesAsset);
    history.redoStack.removeWhere(referencesAsset);
    for (final stack in [history.undoStack, history.redoStack]) {
      for (final snap in stack) {
        if (!snap.containsKey('assets')) continue;
        snap['assets'] = [
          for (final a in assetsOf(snap))
            if ((a['id'] as String?)?.toLowerCase() != key) a,
        ];
      }
    }
    error = null;
    notifyListeners();
  }

  // =========================================================================
  // Tracks. Each command is one undo step and sets [error] when it is refused.
  // =========================================================================

  Json? get selectedTrack => trackById(tracks, selectedTrackId);

  Json? trackOf(Json clip) => trackById(tracks, clip['trackId']);

  List<Json> clipsOnTrack(String id) => [
    for (final c in clips)
      if (_sameId(c['trackId'], id)) c,
  ];

  /// Selection is not part of undo.
  void selectTrack(String? id) {
    selectedTrackId = trackById(tracks, id)?['id'] as String?;
    notifyListeners();
  }

  bool _commitTracks(
    List<Json> nextTracks, {
    List<Json>? nextClips,
    List<Json>? nextGroups,
  }) {
    if (blocked) return false;
    return _commit(
      nextAssets: assets,
      nextClips: nextClips ?? clips,
      nextGroups: nextGroups ?? groups,
      nextTracks: nextTracks,
    );
  }

  /// Adds an empty track at [index] of the final list, or in the usual place.
  String? addTrack(String kind, {String? name, int? index}) {
    if (blocked) return null;
    if (!trackKinds.contains(kind)) {
      _refuse('Invalid track kind: $kind');
      return null;
    }
    final next = copyItems(tracks);
    final trimmed = name?.trim() ?? '';
    final id = newUuid();
    final at = index ?? newTrackIndex(next, kind);
    next.add(
      makeTrack(
        id: id,
        kind: kind,
        name: uniqueTrackName(
          next,
          trimmed.isNotEmpty ? trimmed : (kind == 'audio' ? 'Audio' : 'Video'),
        ),
        suggestedRole: kind,
      ),
    );
    moveTrack(next, id, at);
    return _commitTracks(next) ? id : null;
  }

  bool renameTrack(String id, String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return _refuse('Track name cannot be empty.');
    return _changeTrack(id, (track) => track['name'] = trimmed);
  }

  static const _trackSettings = {
    'color',
    'locked',
    'hidden',
    'muted',
    'solo',
    'syncLock',
    'height',
  };

  /// Changes track settings. Works on a locked track, so it can be unlocked.
  bool updateTrack(String id, Json patch) {
    for (final key in patch.keys) {
      if (!_trackSettings.contains(key)) {
        return _refuse('Track field "$key" cannot be changed here.');
      }
    }
    return _changeTrack(id, (track) => track.addAll(patch));
  }

  bool _changeTrack(String id, void Function(Json track) mutate) {
    final next = copyItems(tracks);
    final track = trackById(next, id);
    if (track == null) return _refuse('Track not found.');
    mutate(track);
    return _commitTracks(next);
  }

  /// Moves a track to [index] of the final list, within the tracks of its kind.
  bool moveTrackTo(String id, int index) {
    final next = copyItems(tracks);
    final track = trackById(next, id);
    if (track == null) return _refuse('Track not found.');
    moveTrack(next, track['id'] as String, index);
    return _commitTracks(next);
  }

  /// Moves a track one place towards the front (-1) or the back (1).
  bool moveTrackBy(String id, int delta) {
    final at = tracks.indexWhere((t) => _sameId(t['id'], id));
    if (at < 0) return _refuse('Track not found.');
    return moveTrackTo(id, max(0, at + delta));
  }

  /// Whether [moveTrackBy] would change anything.
  bool canMoveTrack(String id, int delta) {
    final list = tracks;
    final at = list.indexWhere((t) => _sameId(t['id'], id));
    final to = at + delta;
    return at >= 0 &&
        to >= 0 &&
        to < list.length &&
        list[to]['kind'] == list[at]['kind'];
  }

  /// Deletes a track with its clips. Their media stays in the asset list.
  bool deleteTrack(String id) {
    final next = copyItems(tracks);
    final track = trackById(next, id);
    if (track == null) return _refuse('Track not found.');
    if (track['locked'] == true) return _refuse(_lockedMessage(track));
    final removed = {for (final c in clipsOnTrack(id)) c['id']};
    final nextGroups = <Json>[];
    for (final g in groups) {
      final left = [
        for (final cid in g['clipIds'] as List)
          if (!removed.contains(cid)) cid,
      ];
      if (left.isNotEmpty) nextGroups.add({...g, 'clipIds': left});
    }
    next.remove(track);
    return _commitTracks(
      next,
      nextClips: [
        for (final c in clips)
          if (!removed.contains(c['id'])) c,
      ],
      nextGroups: nextGroups,
    );
  }

  /// Deletes unlocked tracks without clips and returns how many there were.
  int deleteEmptyTracks() {
    final next = copyItems(tracks);
    final before = next.length;
    next.removeWhere(
      (t) => t['locked'] != true && clipsOnTrack(t['id'] as String).isEmpty,
    );
    if (next.length == before || !_commitTracks(next)) return 0;
    return before - next.length;
  }

  /// Copies a track and its clips, ungrouped, directly above the original.
  String? duplicateTrack(String id) {
    final next = copyItems(tracks);
    final track = trackById(next, id);
    if (track == null) {
      _refuse('Track not found.');
      return null;
    }
    final copy = clone(track)
      ..['id'] = newUuid()
      ..['name'] = uniqueTrackName(next, track['name'] as String)
      ..['locked'] = false;
    next.insert(next.indexOf(track), copy);
    final ok = _commitTracks(
      next,
      nextClips: [
        ...clips,
        for (final c in copyItems(clipsOnTrack(id)))
          c
            ..['id'] = newUuid()
            ..['trackId'] = copy['id']
            ..['groupId'] = null,
      ],
    );
    return ok ? copy['id'] as String : null;
  }

  /// Drops a clip's own frame. A hidden clip stays hidden.
  bool useTrackFrame(String clipId) {
    final clip = clipById(clipId);
    if (clip == null) return _refuse('Clip not found.');
    return _useTrackFrames((c) => _sameId(c['id'], clipId));
  }

  bool useTrackFrameForTrack(String trackId) {
    if (trackById(tracks, trackId) == null) return _refuse('Track not found.');
    return _useTrackFrames((c) => _sameId(c['trackId'], trackId));
  }

  bool _useTrackFrames(bool Function(Json clip) test) {
    final nextClips = copyItems(clips);
    for (final c in nextClips.where(test)) {
      if (c['layerOverride'] == null || isFlattenedClip(c)) continue;
      final hidden = isClipHidden(c);
      c['layerOverride'] = null;
      final frame = trackOf(c)?['frame'];
      if (frame != null) c['fitMode'] = frame['fill'] == true ? 'fill' : 'fit';
      if (hidden) _setVisible(c, false);
    }
    return _commitTracks(tracks, nextClips: nextClips);
  }

  /// Makes a clip's frame the frame of its whole track. Other clips with their
  /// own frame keep it.
  bool applyClipFrameToTrackFrame(String clipId) {
    final nextClips = copyItems(clips);
    final clip = nextClips
        .where((c) => _sameId(c['id'], clipId))
        .firstOrNull;
    if (clip == null) return _refuse('Clip not found.');
    if (isAudioClip(clip) || isFlattenedClip(clip)) {
      return _refuse('This clip has no frame.');
    }
    final nextTracks = copyItems(tracks);
    final track = trackById(nextTracks, clip['trackId'])!;
    if (track['locked'] == true) return _refuse(_lockedMessage(track));
    final frame = effectiveClipLayerStyle(clip);
    final hidden = clip['layerOverride'] != null && isClipHidden(clip);
    track['frame'] = clone(frame)..['visible'] = true;
    for (final c in nextClips) {
      if (!_sameId(c['trackId'], track['id'])) continue;
      if (c != clip && c['layerOverride'] != null) continue;
      c['layerOverride'] = c == clip && hidden ? frame : null;
      c['fitMode'] = frame['fill'] == true ? 'fill' : 'fit';
    }
    return _commitTracks(nextTracks, nextClips: nextClips);
  }

  /// Clips on unlocked tracks whose own frame differs from their track's, not
  /// counting visibility: the ones a preset can reset.
  int get clipsWithOwnFrame => clips
      .where(
        (c) =>
            !isAudioClip(c) &&
            !isFlattenedClip(c) &&
            trackOf(c)?['locked'] != true &&
            c['layerOverride'] != null &&
            !_layerStylesMatch(
              effectiveClipLayerStyle(c),
              _inheritedFrame(c),
            ),
      )
      .length;

  Future<void> revealAsset(String assetId) async {
    try {
      await api.revealAsset(id, assetId);
    } catch (e) {
      if (!_closed) {
        error = e.toString();
        notifyListeners();
      }
    }
  }

  Future<Json?> registerRecordedAsset(
    StudioCaptureResult result, {
    String? label,
    bool autoPlace = true,
    String? folderId,
    String? scriptText,
  }) async {
    final resolvedLabel = (label != null && label.trim().isNotEmpty)
        ? label.trim()
        : switch (result.captureMode) {
            CaptureMode.screenCamera => 'Screen + Cam Take',
            CaptureMode.screenOnly => 'Screen Take',
            CaptureMode.cameraOnly => 'Camera Take',
          };
    try {
      final raw = await api.finalizeRecordedAsset(
        id,
        result.assetId,
        resolvedLabel,
        result.captureModeWire,
      );
      final asset = jsonDecode(raw) as Json;
      final takeFolder = asset.remove('takeFolder') as Json?;
      final takeCamera = asset.remove('takeCamera') as Json?;
      if (takeFolder != null && takeCamera != null) {
        void rememberFolder(Json snapshot) {
          final folders = assetFoldersOf(snapshot);
          if (!folders.any((f) => f['id'] == takeFolder['id'])) folders.add(clone(takeFolder));
          snapshot['assetFolders'] = folders;
        }
        for (final snapshot in [project, history.value, ...history.undoStack, ...history.redoStack]) {
          rememberFolder(snapshot);
        }
        _ensureAssetRegisteredLocally(takeCamera);
      }
      final resolvedFolderId = _resolveFolderId(folderId);
      if (resolvedFolderId != null && takeFolder == null) {
        asset['folderId'] = resolvedFolderId;
      }
      error = null;
      _ensureAssetRegisteredLocally(asset);
      final rawScript = scriptText ?? (projectScript['text'] as String?);
      final hasScript = rawScript != null && rawScript.trim().isNotEmpty;
      if (hasScript) {
        const suffix = ' · Script';
        final maxBaseBytes = maxLabelBytes - utf8.encode(suffix).length;
        final scriptLabel =
            '${_clampLabelUtf8(resolvedLabel, maxBaseBytes)}$suffix';
        final scriptAsset = <String, dynamic>{
          'id': newUuid(),
          'kind': 'script',
          'label': scriptLabel,
          'relativeMediaPath': null,
          'mediaDurationMs': 1,
          'width': 0,
          'height': 0,
          'fps': 0.0,
          'audioRate': 0.0,
          'channels': 0,
          'tracks': <String, dynamic>{},
          'createdAt': DateTime.now().millisecondsSinceEpoch / 1000.0,
          'origin': 'recorded',
          'folderId': resolvedFolderId,
          'metadata': <String, dynamic>{'scriptText': rawScript},
        };
        _commit(
          nextAssets: [...assets, scriptAsset],
          nextClips: clips,
          nextGroups: groups,
        );
      } else if (resolvedFolderId != null) {
        _commit(
          nextAssets: assets,
          nextClips: clips,
          nextGroups: groups,
        );
      }
      if (autoPlace) {
        addClipFromAsset(asset, startMs: position);
      } else {
        notifyListeners();
      }
      return asset;
    } catch (e) {
      if (!_closed) {
        error = e.toString();
        notifyListeners();
      }
      return null;
    }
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
    cancelJobs();
    _timer.cancel();
    _refresh?.cancel();
    _textsTimer?.cancel();
    _resumeSending();
    super.dispose();
  }
}

/// One distinct frame positioning candidate among conflicting clips on the same track.
class GroupFrameOption {
  GroupFrameOption({
    required this.sourceClipId,
    required this.clipLabels,
    required this.style,
  });

  final String sourceClipId;
  final List<String> clipLabels;
  final Json style;
}

/// Describes a same-track frame positioning conflict detected while creating a group.
class GroupFrameConflict {
  const GroupFrameConflict({
    required this.track,
    required this.trackName,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.options,
  });

  /// Track id; also the key of the resolved frames.
  final String track;
  final String trackName;
  final double canvasWidth;
  final double canvasHeight;
  final List<GroupFrameOption> options;
}
