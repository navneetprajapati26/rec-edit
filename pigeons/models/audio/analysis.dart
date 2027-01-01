class AudioSpan {
  AudioSpan({required this.start, required this.end});
  int start;
  int end;
}

class AudioRequest {
  AudioRequest({
    required this.operation,
    required this.projectId,
    required this.spans,
    required this.threshold,
    required this.minimum,
    required this.before,
    required this.after,
    required this.pause,
    required this.adaptive,
    this.assetId,
  });
  String operation;
  String projectId;
  List<AudioSpan> spans;
  double threshold;
  int minimum;
  int before;
  int after;
  int pause;
  bool adaptive;

  /// The asset the spans belong to. Null uses the first audible clip.
  String? assetId;
}

class QuietSection {
  QuietSection({
    required this.start,
    required this.end,
    required this.duration,
    required this.dbfs,
    required this.cutStart,
    required this.cutEnd,
  });
  int start;
  int end;
  int duration;
  double dbfs;
  int cutStart;
  int cutEnd;
}
