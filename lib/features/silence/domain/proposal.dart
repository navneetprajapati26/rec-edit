import 'dart:math';

import '../../editor/domain/edit_model.dart';

String uniqueId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

typedef Span = List<int>;

class SilenceRemovalService {
  static Json settings(Json args) {
    final mode = args['mode'] ?? 'balanced';
    final (threshold, minimum, pause) = switch (mode) {
      'conservative' => (-46, 2200, 650),
      'aggressive' => (-36, 800, 300),
      'balanced' => (-40, 1500, 300),
      _ => throw const FormatException('Invalid mode'),
    };
    return {
      'mode': mode,
      'threshold': args['threshold'] ?? threshold,
      'minimum': args['minimum'] ?? minimum,
      'before': args['before'] ?? 200,
      'after': args['after'] ?? 250,
      'pause': args['pause'] ?? pause,
      'adaptive': args['adaptive'] ?? true,
      'window': 20,
    };
  }

  static List<Span> merge(List<Span> spans, int length) {
    final sorted = [...spans]..sort((a, b) => a.first.compareTo(b.first));
    final result = <Span>[];
    for (final r in sorted) {
      if (r.length != 2 ||
          r.first < 0 ||
          r.last > length ||
          r.first >= r.last) {
        throw const FormatException('Invalid edited range');
      }
      if (result.isNotEmpty && r.first <= result.last.last) {
        result.last[1] = max(result.last.last, r.last);
      } else {
        result.add([...r]);
      }
    }
    return result;
  }
}

class EditProposal {
  EditProposal(
    this.projectId,
    this.revision,
    this.base,
    List<Span> cuts,
    this.settings, {
    this.assetId,
    this.sourceOf,
  }) : cuts = SilenceRemovalService.merge(cuts, base.duration) {
    if (this.cuts.isEmpty) throw const FormatException('No removable ranges');
    if (retained.isEmpty) {
      throw const FormatException('Cannot remove the entire recording');
    }
  }
  final String id = uniqueId(), projectId;
  final int revision;

  /// What the project plays now: source ranges, or for clips one stretch of
  /// timeline time.
  final Timeline base;
  final Json settings;
  final List<Span> cuts;

  /// The asset that was analyzed, in a project with clips.
  final String? assetId;

  /// In a project with clips, the source ranges playing in a timeline range.
  final List<Span> Function(int start, int end)? sourceOf;
  bool get forClips => sourceOf != null;
  final excluded = <int>{};
  List<Span> get retained {
    final result = <Span>[];
    var cursor = 0;
    for (final (i, r) in cuts.indexed) {
      if (excluded.contains(i)) continue;
      result.addAll(base.slice(cursor, r.first));
      cursor = r.last;
    }
    result.addAll(base.slice(cursor, base.duration));
    return result;
  }

  List<Span> get includedCuts => [
    for (final (i, r) in cuts.indexed)
      if (!excluded.contains(i)) r,
  ];

  int get after =>
      base.duration -
      cuts.indexed.fold<int>(
        0,
        (total, entry) =>
            total +
            (excluded.contains(entry.$1) ? 0 : entry.$2.last - entry.$2.first),
      );
  void check(String project, int version) {
    if (projectId != project || version != revision) {
      throw const FormatException('Stale proposal. Analyze again.');
    }
  }

  Json get json => {
    'proposalId': id,
    'projectId': projectId,
    'revision': revision,
    'settings': settings,
    'timebase': 'edited milliseconds, exclusive end',
    'beforeMs': base.duration,
    'afterMs': after,
    'removedMs': base.duration - after,
    if (assetId != null) 'assetId': assetId,
    'rangesTimebase': forClips ? 'edited milliseconds' : 'source milliseconds',
    'currentSourceRanges': base.ranges,
    'retainedSourceRanges': retained,
    'cuts': [
      for (final (i, r) in cuts.indexed)
        {
          'index': i,
          'edited': r,
          'source': (sourceOf ?? base.slice)(r.first, r.last),
          'included': !excluded.contains(i),
        },
    ],
  };
}
