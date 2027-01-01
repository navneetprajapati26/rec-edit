class CameraDevice {
  CameraDevice({required this.id, required this.name});
  String id;
  String name;
}

class MicrophoneDevice {
  MicrophoneDevice({required this.id, required this.name});
  String id;
  String name;
}

class DisplayDevice {
  DisplayDevice({required this.id, required this.name});
  String id;
  String name;
}

class WindowDevice {
  WindowDevice({required this.id, required this.name});
  String id;
  String name;
}

class DeviceInventory {
  DeviceInventory({
    required this.cameras,
    required this.microphones,
    required this.displays,
    required this.windows,
    required this.screenDiscoveryError,
  });
  List<CameraDevice> cameras;
  List<MicrophoneDevice> microphones;
  List<DisplayDevice> displays;
  List<WindowDevice> windows;
  String? screenDiscoveryError;
}
