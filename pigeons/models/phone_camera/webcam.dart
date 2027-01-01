enum WebcamState { idle, scanning, connecting, sending, reconnecting, failed }

class WebcamStatus {
  WebcamStatus({
    required this.state,
    this.textureId,
    required this.width,
    required this.height,
    this.laptopName,
    this.message,
    this.canSwitch = false,
  });
  WebcamState state;
  int? textureId;
  int width;
  int height;
  String? laptopName;
  String? message;

  /// The phone has both a front and a back camera.
  bool canSwitch;
}
