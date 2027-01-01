class ExportOptions {
  ExportOptions({
    required this.height,
    required this.fps,
    required this.hevc,
    required this.mbps,
    this.rangeJson,
    this.omitAudio,
    this.targetLufs,
    this.toExportFolder,
  });
  int height;
  int fps;
  bool hevc;
  int mbps;
  String? rangeJson;
  bool? omitAudio;

  /// Integrated loudness of the exported sound, for example -14. Null keeps the mix.
  double? targetLufs;

  /// Save in the approved export folder, under a free name, without a save panel.
  bool? toExportFolder;
}
