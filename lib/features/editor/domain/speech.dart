import 'dart:math';

import '../../../generated/recorder.g.dart';
import 'edit_model.dart';

/// Maps speech segments from **source** recording milliseconds onto the
/// current **edited** [timeline].
///
/// Segments completely outside all retained ranges get `editedStartMs: null`,
/// `editedEndMs: null`, and `inEditedTimeline: false`. Segments that partially
/// overlap one or more retained ranges are clamped to their retained bounds.
List<Json> mapSpeechSegmentsToTimeline(
  List<SpeechSegment> segments,
  Timeline timeline,
) {
  final mapped = <Json>[];
  for (final segment in segments) {
    int? editedStart;
    int? editedEnd;
    if (segment.end > segment.start && timeline.ranges.isNotEmpty) {
      var cursor = 0;
      for (final r in timeline.ranges) {
        final rStart = r[0];
        final rEnd = r[1];
        final overlapStart = max(segment.start, rStart);
        final overlapEnd = min(segment.end, rEnd);
        if (overlapEnd > overlapStart) {
          final mappedStart = cursor + (overlapStart - rStart);
          final mappedEnd = cursor + (overlapEnd - rStart);
          editedStart = editedStart == null
              ? mappedStart
              : min(editedStart, mappedStart);
          editedEnd = editedEnd == null ? mappedEnd : max(editedEnd, mappedEnd);
        }
        cursor += rEnd - rStart;
      }
    }
    final inEdited = editedStart != null && editedEnd != null;
    mapped.add({
      'sourceStartMs': segment.start,
      'sourceEndMs': segment.end,
      'editedStartMs': editedStart,
      'editedEndMs': editedEnd,
      'inEditedTimeline': inEdited,
      'text': segment.text,
      'confidence': segment.confidence,
      'energyPeak': segment.energyPeak,
    });
  }
  return mapped;
}

/// Timeline ranges with those that continue each other joined, as when a cut
/// inside a sentence was closed.
List<List<int>> joinedRanges(List<List<int>> ranges) {
  final result = <List<int>>[];
  for (final r in ranges) {
    if (result.isNotEmpty && result.last.last == r.first) {
      result.last.last = r.last;
    } else {
      result.add([...r]);
    }
  }
  return result;
}

List<String> _splitScriptBeats(String? scriptText) {
  if (scriptText == null) return const [];
  final beats = <String>[];
  for (final rawLine in scriptText.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final sentences = line.split(RegExp(r'(?<=[.!?])\s+'));
    for (final sentence in sentences) {
      final trimmed = sentence.trim();
      if (trimmed.isNotEmpty) beats.add(trimmed);
    }
  }
  return beats;
}

Set<String> _normalizeTokens(String text) {
  final cleaned = text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
  return {
    for (final token in cleaned.split(RegExp(r'\s+')))
      if (token.isNotEmpty) token,
  };
}

double _diceOverlap(Set<String> a, Set<String> b) {
  if (a.isEmpty || b.isEmpty) return 0;
  var common = 0;
  for (final token in a) {
    if (b.contains(token)) common++;
  }
  if (common == 0) return 0;
  return (2.0 * common) / (a.length + b.length);
}

/// Splits non-empty script lines/sentences into beats and greedily aligns them
/// to spoken [mappedSegments] in sequential order using normalized token
/// overlap (Dice coefficient in `[0, 1]`).
///
/// Attaches `scriptBeatIndex`, `scriptText`, and `matchScore` to each returned
/// segment copy without mutating the input maps.
List<Json> alignScriptToSegments(
  String? scriptText,
  List<Json> mappedSegments,
) {
  final beats = _splitScriptBeats(scriptText);
  final beatTokens = [for (final beat in beats) _normalizeTokens(beat)];
  var cursor = 0;
  const threshold = 0.2;

  return [
    for (final seg in mappedSegments)
      () {
        final copy = Map<String, dynamic>.from(seg);
        final segTokens = _normalizeTokens(seg['text'] as String? ?? '');
        if (beats.isEmpty || segTokens.isEmpty) {
          copy['scriptBeatIndex'] = null;
          copy['scriptText'] = null;
          copy['matchScore'] = 0.0;
          return copy;
        }
        var bestIndex = -1;
        var bestScore = 0.0;
        for (var i = cursor; i < beats.length; i++) {
          final score = _diceOverlap(segTokens, beatTokens[i]);
          if (score > bestScore) {
            bestScore = score;
            bestIndex = i;
          }
        }
        if (bestIndex >= 0 && bestScore >= threshold) {
          cursor = bestIndex;
          copy['scriptBeatIndex'] = bestIndex;
          copy['scriptText'] = beats[bestIndex];
          copy['matchScore'] = double.parse(bestScore.toStringAsFixed(3));
        } else {
          copy['scriptBeatIndex'] = null;
          copy['scriptText'] = null;
          copy['matchScore'] = 0.0;
        }
        return copy;
      }(),
  ];
}

int _beatStart(Json segment) =>
    (segment['editedStartMs'] as int?) ?? (segment['sourceStartMs'] as int);

int _beatEnd(Json segment) =>
    (segment['editedEndMs'] as int?) ?? (segment['sourceEndMs'] as int);

/// Builds structured narration beats from [mappedSegments], optionally aligned
/// to [scriptText], including pause durations, energy peaks, and a
/// `webcamSampleHint` pointing to `get_video_frame` for webcam inspection.
List<Json> buildNarrationBeats(
  List<Json> mappedSegments, {
  String? scriptText,
}) {
  final aligned = scriptText != null && scriptText.trim().isNotEmpty
      ? alignScriptToSegments(scriptText, mappedSegments)
      : mappedSegments;
  final beats = <Json>[];
  for (var i = 0; i < aligned.length; i++) {
    final seg = aligned[i];
    final editedStart = seg['editedStartMs'] as int?;
    final editedEnd = seg['editedEndMs'] as int?;
    final sourceStart = seg['sourceStartMs'] as int;
    final sourceEnd = seg['sourceEndMs'] as int;
    final curStart = _beatStart(seg);
    final curEnd = _beatEnd(seg);
    final durationMs = max(0, curEnd - curStart);
    final pauseBeforeMs = i == 0
        ? max(0, curStart)
        : max(0, curStart - _beatEnd(aligned[i - 1]));
    final pauseAfterMs = i + 1 < aligned.length
        ? max(0, _beatStart(aligned[i + 1]) - curEnd)
        : 0;
    final webcamHint = editedStart != null && editedEnd != null
        ? {
            'tool': 'get_video_frame',
            'source': 'webcam',
            'timelineMode': 'edited',
            'timestampMs': (editedStart + editedEnd) ~/ 2,
          }
        : null;
    beats.add({
      'index': i,
      'sourceStartMs': sourceStart,
      'sourceEndMs': sourceEnd,
      'editedStartMs': editedStart,
      'editedEndMs': editedEnd,
      'durationMs': durationMs,
      'text': seg['text'],
      'confidence': seg['confidence'],
      'energyPeak': seg['energyPeak'],
      'pauseBeforeMs': pauseBeforeMs,
      'pauseAfterMs': pauseAfterMs,
      if (seg['scriptText'] != null) ...{
        'scriptLine': seg['scriptText'],
        'scriptBeatIndex': seg['scriptBeatIndex'],
        'matchScore': seg['matchScore'],
      },
      'webcamSampleHint': webcamHint,
    });
  }
  return beats;
}
