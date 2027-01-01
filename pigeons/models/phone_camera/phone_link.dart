// Phone as the camera. The laptop shows a code; the phone scans it and connects.

/// reconnecting: the link dropped and the same phone may come back without a new code.
enum PhoneLinkState { idle, waiting, connected, reconnecting, expired, lost }

class PhoneLinkStatus {
  PhoneLinkStatus({
    required this.state,
    this.code,
    this.expiresInMs,
    this.cameraId,
    this.deviceName,
    this.message,
  });
  PhoneLinkState state;
  String? code;
  int? expiresInMs;
  String? cameraId;
  String? deviceName;
  String? message;
}
