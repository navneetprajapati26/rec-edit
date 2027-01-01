enum PermissionKind { camera, microphone, screenRecording }

enum PermissionStatus { notDetermined, denied, restricted, granted, notGranted }

class RecorderPermissions {
  RecorderPermissions({
    required this.camera,
    required this.microphone,
    required this.screenRecording,
  });
  PermissionStatus camera;
  PermissionStatus microphone;
  PermissionStatus screenRecording;
}
