import '../audio/analysis.dart';

class SpeechRequest {
  SpeechRequest({
    required this.operation,
    required this.projectId,
    required this.spans,
    this.locale,
    this.assetId,
  });
  String operation;
  String projectId;
  List<AudioSpan> spans;
  String? locale;

  /// The asset the spans belong to. Null uses the first audible clip.
  String? assetId;
}

class SpeechSegment {
  SpeechSegment({
    required this.start,
    required this.end,
    required this.text,
    this.confidence,
    this.energyPeak,
  });
  int start;
  int end;
  String text;
  double? confidence;
  double? energyPeak;
}

class SpeechResult {
  SpeechResult({
    required this.available,
    required this.locale,
    required this.segments,
    this.reason,
  });
  bool available;
  String locale;
  List<SpeechSegment> segments;
  String? reason;
}
