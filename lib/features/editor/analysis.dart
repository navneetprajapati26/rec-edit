part of 'editor_controller.dart';

class AnalysisOperation {
  AnalysisOperation(this.revision, this.remote);
  final id = uniqueId();
  final int revision;
  final bool remote;
  double progress = 0;
  String state = 'running';
  Json? result;
  String? error;
  Json get status => {
    'operationId': id,
    'state': state,
    'progress': progress,
    'result': result,
    'error': error,
  };
}

class SpeechOperation {
  SpeechOperation(this.revision, this.remote);
  final id = uniqueId();
  final int revision;
  final bool remote;
  double progress = 0;
  String state = 'running';
  Json? result;
  String? error;
  Json get status => {
    'operationId': id,
    'kind': 'speech',
    'state': state,
    'progress': progress,
    'result': result,
    'error': error,
  };
}

extension SilenceEditing on EditorController {
  void present(EditProposal? value) {
    proposal = value;
    showSilence = true;
    refresh();
  }

  AnalysisOperation analyze(
    Json args, {
    bool suggest = true,
    bool remote = false,
  }) {
    if (blocked || operation?.state == 'running') {
      throw const FormatException('Editor busy');
    }
    if (!hasAudioTrack) {
      throw const FormatException('No microphone audio');
    }
    final from = args['start'] ?? 0, to = args['end'] ?? duration;
    if (from < 0 || to > duration || from >= to) {
      throw const FormatException('Invalid analysis range');
    }
    final config = SilenceRemovalService.settings(args);
    final op = operation = AnalysisOperation(revision, remote);
    final t = timeline;
    // A split by itself does not interrupt the sound. Keep real gaps separate.
    final spans = _resolveAudioSourceSpans(from, to, t);
    if (spans.isEmpty) {
      operation = null;
      throw const FormatException('No unmuted audio spans in selected range');
    }
    final request = AudioRequest(
      operation: op.id,
      projectId: id,
      spans: [for (final r in spans) AudioSpan(start: r.first, end: r.last)],
      threshold: (config['threshold'] as num).toDouble(),
      minimum: config['minimum'],
      before: config['before'],
      after: config['after'],
      pause: config['pause'],
      adaptive: config['adaptive'],
    );
    present(null);
    unawaited(_run(op, request, t, config, suggest));
    return op;
  }

  Future<void> _run(
    AnalysisOperation op,
    AudioRequest request,
    Timeline t,
    Json config,
    bool suggest,
  ) async {
    final timer = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      try {
        final progress = await api.analysisProgress(op.id);
        if (!_closed && op.state == 'running') {
          op.progress = progress;
          refresh();
        }
      } catch (_) {}
    });
    try {
      final segments = await api.analyzeAudio(request);
      if (_closed || op.state != 'running') return;
      if (revision != op.revision) {
        throw const FormatException('Timeline changed during analysis');
      }
      final cuts = <Span>[];
      final rows = <Json>[];
      for (final s in segments) {
        final a = t.editedAt(s.start);
        if (a == null) continue;
        final left = a + s.cutStart - s.start, right = a + s.cutEnd - s.start;
        rows.add({
          'sourceStart': s.start,
          'sourceEnd': s.end,
          'duration': s.duration,
          'dbfs': s.dbfs,
          'sourceCutStart': s.cutStart,
          'sourceCutEnd': s.cutEnd,
          'editedCut': [left, right],
        });
        if (right > left) cuts.add([left, right]);
      }
      if (suggest && cuts.isNotEmpty) {
        proposal = EditProposal(id, revision, t, cuts, config);
      }
      op.result = {
        'timebase': 'milliseconds',
        'sections': rows,
        'count': rows.length,
        'proposal': proposal?.json,
        'revision': op.revision,
        'projectId': id,
        'settings': config,
      };
      op.progress = 1;
      op.state = 'completed';
    } catch (err) {
      if (op.state == 'running') {
        op.state = 'failed';
        if (err is FormatException) {
          op.error = err.message;
        } else if (err is PlatformException &&
            (err.message?.trim().isNotEmpty ?? false)) {
          op.error = err.message!.trim();
        } else {
          op.error = err.toString().isNotEmpty
              ? err.toString()
              : 'Cannot analyze audio. Check media availability.';
        }
      }
    } finally {
      timer.cancel();
      refresh();
    }
  }

  void cancelAnalysis() {
    final op = operation;
    if (op == null || op.state != 'running') return;
    op.state = 'cancelled';
    unawaited(api.cancelAnalysis(op.id).catchError((_) {}));
    refresh();
  }

  Future<void> preview(EditProposal? candidate) async {
    if (transition || externalBusy) throw const FormatException('Editor busy');
    candidate?.check(id, revision);
    transition = true;
    refresh();
    try {
      await flush();
      if (_closed) return;
      await api.previewRanges(
        id,
        candidate == null
            ? null
            : jsonEncode({...edit, 'ranges': candidate.retained}),
      );
      _stopAt = null;
      previewEdit = candidate;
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
    if (previewEdit != null) await preview(null);
    if (_closed || proposal != p || blocked) {
      throw const FormatException('Editor changed');
    }
    p.check(id, revision);
    history.end();
    markIn = markOut = null;
    change((state) => state['ranges'] = p.retained);
    operation = null;
    showSilence = false;
    refresh();
  }
}

extension SpeechAnalysis on EditorController {
  List<Span> _resolveAudioSourceSpans(int from, int to, Timeline t) {
    if (isMultiClipProject &&
        (((project['channels'] as num?)?.toInt() ?? 0) <= 0)) {
      final audioClips = activeAudioClips;
      if (audioClips.isEmpty) return const [];
      final firstAssetId = (audioClips.first['assetId'] as String? ?? '')
          .toLowerCase();
      final rawSpans = <Span>[];
      var maxSourceEnd = 0;
      for (final c in audioClips) {
        if ((c['assetId'] as String? ?? '').toLowerCase() != firstAssetId) {
          continue;
        }
        final ts = c['timelineStartMs'] as int;
        final te = c['timelineEndMs'] as int;
        final ss = c['sourceStartMs'] as int;
        final a = max(from, ts);
        final b = min(to, te);
        if (b > a) {
          final sa = ss + (a - ts);
          final sb = ss + (b - ts);
          rawSpans.add([sa, sb]);
          if (sb > maxSourceEnd) maxSourceEnd = sb;
        }
      }
      if (rawSpans.isEmpty) return const [];
      return SilenceRemovalService.merge(rawSpans, maxSourceEnd);
    }
    return SilenceRemovalService.merge(
      t.slice(from, to),
      (project['duration'] as int?) ?? duration,
    );
  }

  SpeechOperation analyzeSpeech(Json args, {bool remote = false}) {
    if (blocked || speechOperation?.state == 'running') {
      throw const FormatException('Editor busy');
    }
    if (!hasAudioTrack) {
      throw const FormatException('No microphone audio');
    }
    final from = (args['start'] as int?) ?? 0;
    final to = (args['end'] as int?) ?? duration;
    if (from < 0 || to > duration || from >= to) {
      throw const FormatException('Invalid analysis range');
    }
    final op = speechOperation = SpeechOperation(revision, remote);
    final t = timeline;
    final spans = _resolveAudioSourceSpans(from, to, t);
    if (spans.isEmpty) {
      speechOperation = null;
      throw const FormatException('No unmuted audio spans in selected range');
    }
    final request = SpeechRequest(
      operation: op.id,
      projectId: id,
      spans: [for (final r in spans) AudioSpan(start: r.first, end: r.last)],
      locale: args['locale'] as String?,
    );
    final fullDuration = isMultiClipProject
        ? duration
        : ((project['duration'] as int?) ?? duration);
    final coversFullProject =
        spans.length == 1 &&
        spans.first.first == 0 &&
        spans.first.last >= fullDuration;
    final isPartial = !coversFullProject;
    unawaited(_runSpeech(op, request, from, to, isPartial));
    return op;
  }

  Future<void> _runSpeech(
    SpeechOperation op,
    SpeechRequest request,
    int analyzedStartMs,
    int analyzedEndMs,
    bool isPartial,
  ) async {
    final timer = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      try {
        final value = await api.speechProgress(op.id);
        if (!_closed && op.state == 'running') {
          op.progress = value;
          refresh();
        }
      } catch (_) {}
    });
    try {
      final speech = await api.analyzeSpeech(request);
      if (_closed || op.state != 'running') return;
      final rawSegments = [
        for (final s in speech.segments)
          {
            'start': s.start,
            'end': s.end,
            'text': s.text,
            'confidence': s.confidence,
            'energyPeak': s.energyPeak,
          },
      ];
      _transcriptProjectId = id;
      lastTranscript = {
        'projectId': id,
        'available': speech.available,
        'locale': speech.locale,
        'reason': speech.reason,
        'segments': rawSegments,
        'analyzedAt': DateTime.now().toIso8601String(),
        'analyzedStartMs': analyzedStartMs,
        'analyzedEndMs': analyzedEndMs,
        'partial': isPartial,
      };
      final mapped = mapSpeechSegmentsToTimeline(speech.segments, timeline);
      op.result = {
        'timebase': 'milliseconds',
        'available': speech.available,
        'locale': speech.locale,
        'reason': speech.reason,
        'segments': mapped,
        'count': speech.segments.length,
        'projectId': id,
        'revision': op.revision,
      };
      op.progress = 1;
      op.state = 'completed';
    } catch (err) {
      if (op.state == 'running') {
        op.state = 'failed';
        if (err is FormatException) {
          op.error = err.message;
        } else if (err is PlatformException &&
            (err.message?.trim().isNotEmpty ?? false)) {
          op.error = err.message!.trim();
        } else {
          op.error = err.toString().isNotEmpty
              ? err.toString()
              : 'Cannot analyze speech. Check audio availability and permissions.';
        }
      }
    } finally {
      timer.cancel();
      refresh();
    }
  }

  void cancelSpeechAnalysis() {
    final op = speechOperation;
    if (op == null || op.state != 'running') return;
    op.state = 'cancelled';
    unawaited(api.cancelSpeech(op.id).catchError((_) {}));
    refresh();
  }

  List<SpeechSegment> cachedSpeechSegments() {
    final cache = cachedTranscript;
    if (cache == null) return const [];
    final list = cache['segments'] as List? ?? const [];
    return [
      for (final item in list)
        if (item is Map)
          SpeechSegment(
            start: item['start'] as int,
            end: item['end'] as int,
            text: item['text'] as String,
            confidence: (item['confidence'] as num?)?.toDouble(),
            energyPeak: (item['energyPeak'] as num?)?.toDouble(),
          ),
    ];
  }
}
