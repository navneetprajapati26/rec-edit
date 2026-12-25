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
    if (project['channels'] == 0) {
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
    final spans = SilenceRemovalService.merge(
      t.slice(from, to),
      project['duration'],
    );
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
        op.error = err is FormatException
            ? err.message
            : 'Cannot decode microphone. Check media availability.';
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
