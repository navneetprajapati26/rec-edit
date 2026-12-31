part of 'editor_controller.dart';

/// One silence or speech analysis. Jobs run one at a time and stay readable by
/// id after they finish.
class OperationJob {
  OperationJob(this.kind, this.revision, this.remote);
  final id = uniqueId();

  /// 'silence' or 'speech'.
  final String kind;

  /// The revision the job works on.
  int revision;

  /// Started by an MCP client.
  final bool remote;
  double progress = 0;

  /// 'queued', 'running', 'completed', 'failed' or 'cancelled'.
  String state = 'queued';
  Json? result;
  String? error;
  late final Future<void> Function() _run;

  bool get active => state == 'queued' || state == 'running';
  Json get status => {
    'operationId': id,
    'kind': kind,
    'state': state,
    'progress': progress,
    'result': result,
    'error': error,
  };
}

/// Analyses that may wait behind the running one.
const maxQueuedJobs = 20;

/// Finished jobs that stay readable.
const maxFinishedJobs = 50;

/// What an analysis listens to: an asset and where it plays. A project without
/// clips has one recording and no asset id.
class _AudioScope {
  _AudioScope(this.assetId, this.runs, this.spans, this.otherAssets);
  final String? assetId;

  /// Where the sound plays, in a project with clips.
  final List<SourceRun> runs;

  /// The source time to read, sorted and separate.
  final List<Span> spans;

  /// Other assets heard in the same time, which are not analyzed.
  final List<String> otherAssets;

  List<AudioSpan> get requestSpans => [
    for (final r in spans) AudioSpan(start: r.first, end: r.last),
  ];
}

/// A cached segment that knows which asset it was heard in.
class AssetSpeechSegment extends SpeechSegment {
  AssetSpeechSegment({
    required super.start,
    required super.end,
    required super.text,
    super.confidence,
    super.energyPeak,
    this.assetId,
  });
  final String? assetId;
}

int _overlapOf(List<Span> spans, int start, int end) {
  var total = 0;
  for (final r in spans) {
    final int a = max(start, r.first), b = min(end, r.last);
    if (b > a) total += b - a;
  }
  return total;
}

extension AnalysisJobs on EditorController {
  OperationJob? jobById(String id) =>
      _jobs.where((job) => job.id == id).firstOrNull;

  /// Stops a queued or running job. False when it is unknown or already over.
  bool cancelJob(String id) {
    final job = jobById(id);
    if (job == null || !job.active) return false;
    final running = job.state == 'running';
    job.state = 'cancelled';
    if (running) {
      unawaited(
        (job.kind == 'speech' ? api.cancelSpeech(id) : api.cancelAnalysis(id))
            .catchError((_) {}),
      );
    }
    refresh();
    return true;
  }

  /// Stops every waiting and running job, or only those of MCP clients.
  void cancelJobs({bool remoteOnly = false}) {
    // The waiting ones first, so that none of them starts.
    for (final job in _jobs.reversed.toList()) {
      if (!remoteOnly || job.remote) cancelJob(job.id);
    }
  }

  void _checkQueue() {
    if (blocked) throw const FormatException('Editor busy');
    if (_jobs.where((job) => job.state == 'queued').length >= maxQueuedJobs) {
      throw const FormatException(
        '$maxQueuedJobs analyses are already waiting. Try again when some have '
        'finished, or cancel them.',
      );
    }
  }

  void _enqueue(OperationJob job) {
    _jobs.add(job);
    if (job.kind == 'speech') {
      if (speechOperation?.active != true) speechOperation = job;
    } else if (operation?.active != true) {
      operation = job;
    }
    _startNextJob();
    refresh();
  }

  void _startNextJob() {
    final finished = [
      for (final job in _jobs)
        if (!job.active) job,
    ];
    if (finished.length > maxFinishedJobs) {
      finished.take(finished.length - maxFinishedJobs).forEach(_jobs.remove);
    }
    if (_closed || _analyzing) return;
    final job = _jobs.where((job) => job.state == 'queued').firstOrNull;
    if (job == null) return;
    _analyzing = true;
    job.state = 'running';
    if (job.kind == 'speech') {
      speechOperation = job;
    } else {
      operation = job;
    }
    unawaited(_runJob(job));
  }

  Future<void> _runJob(OperationJob job) async {
    final speech = job.kind == 'speech';
    final timer = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      try {
        final progress = speech
            ? await api.speechProgress(job.id)
            : await api.analysisProgress(job.id);
        if (!_closed && job.state == 'running') {
          job.progress = progress;
          refresh();
        }
      } catch (_) {}
    });
    try {
      await job._run();
      if (job.state == 'running') {
        job.progress = 1;
        job.state = 'completed';
      }
    } catch (err) {
      if (job.state == 'running') {
        job.state = 'failed';
        job.error = errorText(
          err,
          speech
              ? 'Cannot analyze speech. Check audio availability and permissions.'
              : 'Cannot analyze audio. Check media availability.',
        );
      }
    } finally {
      timer.cancel();
      _analyzing = false;
      _startNextJob();
      refresh();
    }
  }

  /// The edit that is stored, not the one shown in a preview.
  Json get _committedState => {
    'assets': assets,
    'tracks': edit['tracks'] ?? tracks,
    'clips': edit['clips'] ?? const [],
  };

  (int, int) _analysisRange(Json args) {
    if (!hasAudioTrack) throw const FormatException('No microphone audio');
    final from = (args['start'] as int?) ?? 0;
    final to = (args['end'] as int?) ?? duration;
    if (from < 0 || to > duration || from >= to) {
      throw const FormatException('Invalid analysis range');
    }
    return (from, to);
  }

  /// Finds the sound to analyze between two times on the timeline. In a project
  /// with clips that is one asset: [assetId], else the recorded microphone, else
  /// the first one heard. The request must then name it, with source times.
  _AudioScope _audioScope(int from, int to, {String? assetId}) {
    const nothing = FormatException('No unmuted audio spans in selected range');
    if (!isMultiClipProject) {
      final spans = SilenceRemovalService.merge(
        timeline.slice(from, to),
        (project['duration'] as int?) ?? duration,
      );
      if (spans.isEmpty) throw nothing;
      return _AudioScope(null, const [], spans, const []);
    }
    if (assetId != null && assetById(assetId) == null) {
      throw const FormatException('Unknown asset');
    }
    final state = _committedState;
    final sounds = [
      for (final c in soundClipsOf(
        tracksOf(state),
        clipsOf(state),
        assetsOf(state),
      ))
        if (c['timelineStartMs'] < to && c['timelineEndMs'] > from) c,
    ];
    final chosen = assetId ?? mainSoundAsset(sounds, assets);
    final runs = sourceRunsOf(
      sounds.where((c) => isClipOf(c, chosen)),
      from: from,
      to: to,
    );
    if (runs.isEmpty) {
      throw assetId == null
          ? nothing
          : const FormatException(
              'This asset is not heard in the selected range.',
            );
    }
    return _AudioScope(
      chosen,
      runs,
      SilenceRemovalService.merge([
        for (final r in runs) [r.sourceStart, r.sourceEnd],
      ], runs.map((r) => r.sourceEnd).reduce(max)),
      {
        for (final c in sounds)
          if (!isClipOf(c, chosen)) c['assetId'] as String,
      }.toList(),
    );
  }
}

extension SilenceEditing on EditorController {
  void present(EditProposal? value) {
    proposal = value;
    showSilence = true;
    refresh();
  }

  /// Looks for silence, after any analysis that is already running.
  OperationJob analyze(
    Json args, {
    bool suggest = true,
    bool remote = false,
  }) {
    _checkQueue();
    final (from, to) = _analysisRange(args);
    final config = SilenceRemovalService.settings(args);
    final scope = _audioScope(from, to, assetId: args['assetId'] as String?);
    final job = OperationJob('silence', revision, remote);
    job._run = () => _findSilence(job, scope, config, suggest);
    _enqueue(job);
    return job;
  }

  Future<void> _findSilence(
    OperationJob job,
    _AudioScope scope,
    Json config,
    bool suggest,
  ) async {
    void checkRevision(String when) {
      if (revision != job.revision) {
        throw FormatException('Timeline changed $when. Analyze again.');
      }
    }

    checkRevision('while this analysis was waiting');
    if (blocked) {
      throw const FormatException('Editor busy. Analyze again.');
    }
    present(null);
    final base = isMultiClipProject
        ? Timeline([
            [0, timelineDurationOf(clipsOf(edit))],
          ])
        : Timeline(edit['ranges']);
    final segments = await api.analyzeAudio(
      AudioRequest(
        operation: job.id,
        projectId: id,
        spans: scope.requestSpans,
        threshold: (config['threshold'] as num).toDouble(),
        minimum: config['minimum'],
        before: config['before'],
        after: config['after'],
        pause: config['pause'],
        adaptive: config['adaptive'],
        assetId: scope.assetId,
      ),
    );
    if (_closed || job.state != 'running') return;
    checkRevision('during analysis');
    final cuts = <Span>[];
    final rows = <Json>[];
    void add(QuietSection s, int start, int end, int offset) {
      final cutStart = s.cutStart.clamp(start, end);
      final cutEnd = s.cutEnd.clamp(start, end);
      rows.add({
        'assetId': ?scope.assetId,
        'sourceStart': start,
        'sourceEnd': end,
        'duration': end - start,
        'dbfs': s.dbfs,
        'sourceCutStart': cutStart,
        'sourceCutEnd': cutEnd,
        'edited': [start + offset, end + offset],
        'editedCut': [cutStart + offset, cutEnd + offset],
      });
      // A silence cut short by the edge of its clip can leave a useless sliver.
      final shortest = scope.assetId == null ? 1 : minClipMs;
      if (cutEnd - cutStart >= shortest) {
        cuts.add([cutStart + offset, cutEnd + offset]);
      }
    }

    for (final s in segments) {
      if (scope.assetId == null) {
        final start = base.editedAt(s.start);
        if (start != null) add(s, s.start, s.end, start - s.start);
        continue;
      }
      for (final r in scope.runs) {
        final start = max(s.start, r.sourceStart);
        final end = min(s.end, r.sourceEnd);
        if (end > start) add(s, start, end, r.timelineStart - r.sourceStart);
      }
    }
    rows.sort(
      (a, b) => (a['edited'][0] as int).compareTo(b['edited'][0] as int),
    );
    List<Span> sourceOf(int start, int end) {
      final result = <Span>[];
      for (final r in scope.runs) {
        final offset = r.timelineStart - r.sourceStart;
        final a = max(start - offset, r.sourceStart);
        final b = min(end - offset, r.sourceEnd);
        if (b > a) result.add([a, b]);
      }
      return result;
    }

    if (suggest && cuts.isNotEmpty) {
      proposal = EditProposal(
        id,
        revision,
        base,
        cuts,
        config,
        assetId: scope.assetId,
        sourceOf: scope.assetId == null ? null : sourceOf,
      );
    }
    job.result = {
      'timebase': 'milliseconds',
      'sections': rows,
      'count': rows.length,
      'proposal': proposal?.json,
      'revision': job.revision,
      'projectId': id,
      'settings': config,
      'assetId': ?scope.assetId,
      if (scope.otherAssets.isNotEmpty) 'otherAudibleAssets': scope.otherAssets,
    };
  }

  /// Stops the silence analysis the panel shows.
  void cancelAnalysis() {
    if (operation case final job?) cancelJob(job.id);
  }

  /// The edit after the cuts of [p] that are still selected.
  Json _withCuts(EditProposal p) {
    final next = clone(edit);
    if (!p.forClips) return next..['ranges'] = p.retained;
    if (p.includedCuts.isEmpty) return next;
    runEdit(next, {
      'action': 'remove_ranges',
      'ranges': [
        for (final r in p.includedCuts) {'start': r.first, 'end': r.last},
      ],
    }, 0, const {});
    return next;
  }

  /// Shows the project with the cuts of [candidate], or as it is stored. Nothing
  /// is saved.
  Future<void> preview(EditProposal? candidate) async {
    if (transition || externalBusy) throw const FormatException('Editor busy');
    candidate?.check(id, revision);
    final shown = candidate == null ? null : _withCuts(candidate);
    transition = true;
    refresh();
    try {
      await flush();
      if (_closed) return;
      await api.previewRanges(id, shown == null ? null : jsonEncode(shown));
      _stopAt = null;
      previewEdit = candidate;
      _previewState = shown;
      markIn = markOut = null;
      position = 0;
      token++;
    } finally {
      transition = false;
      refresh();
    }
  }

  Future<void> accept(EditProposal p) async {
    if (transition || externalBusy || proposal != p) {
      throw const FormatException('Proposal unavailable');
    }
    p.check(id, revision);
    if (p.after >= p.base.duration || p.after < 1) {
      throw const FormatException('Select at least one cut');
    }
    final next = _withCuts(p);
    if (previewEdit != null) await preview(null);
    if (_closed || proposal != p || blocked) {
      throw const FormatException('Editor changed');
    }
    p.check(id, revision);
    history.end();
    markIn = markOut = null;
    change(
      (state) => state
        ..clear()
        ..addAll(next),
    );
    _pruneClipSelection();
    operation = null;
    showSilence = false;
    refresh();
  }
}

extension SpeechAnalysis on EditorController {
  /// Writes down speech, after any analysis that is already running.
  OperationJob analyzeSpeech(Json args, {bool remote = false}) {
    _checkQueue();
    final (from, to) = _analysisRange(args);
    final assetId = args['assetId'] as String?;
    final scope = _audioScope(from, to, assetId: assetId);
    final job = OperationJob('speech', revision, remote);
    job._run = () async {
      if (revision == job.revision) {
        return _transcribe(job, scope, from, to, args['locale'] as String?);
      }
      // The timeline changed while this waited: read what plays there now.
      final now = timelineEnd;
      final end = args['end'] == null ? now : min(to, now);
      if (from >= end) {
        throw const FormatException(
          'The timeline changed and this range is gone. Analyze again.',
        );
      }
      job.revision = revision;
      await _transcribe(
        job,
        _audioScope(from, end, assetId: assetId),
        from,
        end,
        args['locale'] as String?,
      );
    };
    _enqueue(job);
    return job;
  }

  Future<void> _transcribe(
    OperationJob job,
    _AudioScope scope,
    int from,
    int to,
    String? locale,
  ) async {
    final speech = await api.analyzeSpeech(
      SpeechRequest(
        operation: job.id,
        projectId: id,
        spans: scope.requestSpans,
        locale: locale,
        assetId: scope.assetId,
      ),
    );
    if (_closed || job.state != 'running') return;
    _rememberSpeech(speech, scope, from, to);
    final spoken = SilenceRemovalService.merge([
      for (final s in speech.segments)
        if (s.end > s.start && s.start >= 0) [s.start, s.end],
    ], speech.segments.fold(0, (last, s) => max(last, s.end)));
    job.result = {
      'timebase': 'milliseconds',
      'available': speech.available,
      'locale': speech.locale,
      'reason': speech.reason,
      'segments': mapSpeech(speech.segments, assetId: scope.assetId),
      'count': speech.segments.length,
      // Pauses are normal, so less speech than sound is not an error.
      'requestedMs': scope.spans.fold<int>(
        0,
        (sum, r) => sum + r.last - r.first,
      ),
      'coveredMs': spoken.fold<int>(
        0,
        (sum, r) => sum + _overlapOf(scope.spans, r.first, r.last),
      ),
      'projectId': id,
      'revision': revision,
      'assetId': ?scope.assetId,
      if (scope.otherAssets.isNotEmpty) 'otherAudibleAssets': scope.otherAssets,
    };
  }

  /// Adds a transcription to [lastTranscript]. It replaces what was known about
  /// the source time it covers and keeps the rest, also of other assets.
  void _rememberSpeech(
    SpeechResult speech,
    _AudioScope scope,
    int from,
    int to,
  ) {
    final previous = cachedTranscript;
    // A failed attempt says nothing about text found before.
    if (!speech.available && previous?['available'] == true) return;
    final key = scope.assetId ?? '';
    final known = <String, List<Span>>{
      ...?(previous?['analyzedSpans'] as Map<String, List<Span>>?),
    };
    bool replaced(Json s) =>
        s['assetId'] == scope.assetId &&
        2 * _overlapOf(scope.spans, s['start'], s['end']) >=
            (s['end'] as int) - (s['start'] as int);
    final segments = <Json>[
      for (final s in previous?['segments'] as List? ?? const [])
        if (!replaced(s as Json)) s,
      for (final s in speech.segments)
        {
          'assetId': scope.assetId,
          'start': s.start,
          'end': s.end,
          'text': s.text,
          'confidence': s.confidence,
          'energyPeak': s.energyPeak,
        },
    ];
    segments.sort((a, b) {
      final byAsset = '${a['assetId'] ?? ''}'.compareTo('${b['assetId'] ?? ''}');
      return byAsset != 0
          ? byAsset
          : (a['start'] as int).compareTo(b['start'] as int);
    });
    if (speech.available) {
      final all = [...?known[key], ...scope.spans];
      known[key] = SilenceRemovalService.merge(
        all,
        all.map((r) => r.last).reduce(max),
      );
    }
    _transcriptProjectId = id;
    lastTranscript = {
      'projectId': id,
      'available': speech.available,
      'locale': speech.locale,
      'reason': speech.reason,
      'segments': segments,
      'analyzedAt': DateTime.now().toIso8601String(),
      'analyzedStartMs': from,
      'analyzedEndMs': to,
      'assetId': scope.assetId,
      // Source time already transcribed, by asset ('' for a plain recording).
      'analyzedSpans': known,
      'partial': !_transcribedAll(scope.assetId, known[key] ?? const []),
    };
  }

  /// Whether [spans] hold everything of the asset that is heard.
  bool _transcribedAll(String? assetId, List<Span> spans) {
    final needed = assetId == null
        ? [
            [0, (project['duration'] as int?) ?? duration],
          ]
        : [
            for (final r in assetRuns(_committedState, assetId))
              [r.sourceStart, r.sourceEnd],
          ];
    return needed.every(
      (r) => _overlapOf(spans, r.first, r.last) == r.last - r.first,
    );
  }

  /// Stops the speech analysis the panel shows.
  void cancelSpeechAnalysis() {
    if (speechOperation case final job?) cancelJob(job.id);
  }

  /// The segments of [cachedTranscript], of all assets or of [assetId]. Pass them
  /// to [mapSpeech], which knows the asset of each.
  List<SpeechSegment> cachedSpeechSegments({String? assetId}) => [
    for (final item in cachedTranscript?['segments'] as List? ?? const [])
      if (item is Map && (assetId == null || item['assetId'] == assetId))
        AssetSpeechSegment(
          start: item['start'] as int,
          end: item['end'] as int,
          text: item['text'] as String,
          confidence: (item['confidence'] as num?)?.toDouble(),
          energyPeak: (item['energyPeak'] as num?)?.toDouble(),
          assetId: item['assetId'] as String?,
        ),
  ];
}

/// Edited time and source time for every kind of project. An asset that is not
/// given is the one an analysis would choose.
extension EditedTime on EditorController {
  /// The timeline as it plays. Clip projects have no source ranges, so theirs is
  /// one stretch of edited time.
  Timeline get editedTimeline => isMultiClipProject
      ? Timeline([
          if (duration > 0) [0, duration],
        ])
      : timeline;

  /// How long the stored edit plays, also while a preview shows another one.
  int get timelineEnd =>
      isMultiClipProject ? timelineDurationOf(clipsOf(edit)) : editDuration(edit);

  /// The edit on screen: the previewed one, else the stored one. Read-only.
  Json get shownEdit => _previewState ?? edit;

  Json get _shownState => {'assets': assets, 'tracks': tracks, 'clips': clips};

  String? get _mainAsset => mainSoundAsset(activeAudioClips, assets);

  /// Where a source time plays first, or null when it is not on the timeline.
  int? editedAtSource(int sourceMs, {String? assetId}) {
    if (!isMultiClipProject) {
      return timeline.ranges.isEmpty ? null : timeline.editedAt(sourceMs);
    }
    final runs = assetRuns(_shownState, assetId ?? _mainAsset);
    return playedRanges(runs, sourceMs, sourceMs + 1).firstOrNull?.first;
  }

  /// The picture shown at [editedMs] and the time in its source, or null in a gap.
  ({String? assetId, int sourceMs})? sourceAtEdited(int editedMs) {
    if (!isMultiClipProject) {
      return timeline.ranges.isEmpty
          ? null
          : (assetId: null, sourceMs: timeline.sourceAt(editedMs));
    }
    return pictureSourceAt(_shownState, editedMs);
  }

  /// [segments] with their edited times. In a project with clips a segment is
  /// listed once for every place it plays, in timeline order, and those that are
  /// not on the timeline come last. Cached segments know their own asset.
  List<Json> mapSpeech(List<SpeechSegment> segments, {String? assetId}) {
    if (!isMultiClipProject) {
      return mapSpeechSegmentsToTimeline(segments, timeline);
    }
    final state = _shownState, fallback = assetId ?? _mainAsset;
    final runs = <String?, List<SourceRun>>{};
    final heard = <Json>[], cut = <Json>[];
    for (final s in segments) {
      final asset = s is AssetSpeechSegment ? s.assetId ?? fallback : fallback;
      final places = joinedRanges(
        playedRanges(
          runs[asset] ??= assetRuns(state, asset),
          s.start,
          s.end,
        ),
      );
      Json row(List<int>? edited) => {
        'assetId': asset,
        'sourceStartMs': s.start,
        'sourceEndMs': s.end,
        'editedStartMs': edited?.first,
        'editedEndMs': edited?.last,
        'inEditedTimeline': edited != null,
        'text': s.text,
        'confidence': s.confidence,
        'energyPeak': s.energyPeak,
      };
      if (places.isEmpty) cut.add(row(null));
      heard.addAll(places.map(row));
    }
    heard.sort(
      (a, b) =>
          (a['editedStartMs'] as int).compareTo(b['editedStartMs'] as int),
    );
    return [...heard, ...cut];
  }

  /// A marker's place on the timeline, or null when its media was removed.
  int? markerMs(Json marker) {
    final int ms = marker['sourceMs'];
    if (!isMultiClipProject) return editedAtSource(ms);
    return ms < duration ? ms : null;
  }
}
