class VoiceInfo {
  VoiceInfo({
    required this.id,
    required this.name,
    required this.language,
    required this.quality,
  });
  String id;
  String name;
  String language;

  /// standard, enhanced or premium.
  String quality;
}

class VoiceRequest {
  VoiceRequest({
    required this.projectId,
    required this.text,
    this.voiceId,
    this.language,
    this.rate,
    this.pitch,
    this.label,
  });
  String projectId;
  String text;
  String? voiceId;
  String? language;

  /// Speed relative to the voice's normal speed, 0.5 to 2.
  double? rate;

  /// 0.5 to 2.
  double? pitch;
  String? label;
}
