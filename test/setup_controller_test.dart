import 'package:flutter_test/flutter_test.dart';
import 'package:sr_tool/features/setup/setup_controller.dart';
import 'package:sr_tool/generated/recorder.g.dart';

class FakeDiscovery extends RecorderHostApi {
  final permissions = RecorderPermissions(
    camera: PermissionStatus.granted,
    microphone: PermissionStatus.denied,
    screenRecording: PermissionStatus.notGranted,
  );
  final inventory = DeviceInventory(
    cameras: [CameraDevice(id: 'usb:1', name: 'USB camera')],
    microphones: [],
    displays: [],
    windows: [],
  );

  @override
  Future<RecorderPermissions> checkPermissions() async => permissions;

  @override
  Future<DeviceInventory> refreshDevices() async => inventory;
}

void main() {
  test(
    'Recording setup requires camera, mic and exactly one screen source',
    () {
      final controller = SetupController(FakeDiscovery());
      addTearDown(controller.dispose);
      controller.select('Camera', 'camera');
      controller.select('Microphone', 'mic');
      expect(controller.configuration, isNull);
      controller.select('Display', 'desktop');
      expect(controller.configuration!.kind, SourceKind.display);
      controller.select('Window', '47');
      expect(controller.configuration!.sourceId, '47');
      expect(controller.selection.containsKey('Display'), isFalse);
      controller.select('Display', 'external');
      expect(controller.configuration!.sourceId, 'external');
      expect(controller.selection.containsKey('Window'), isFalse);
    },
  );

  test(
    'Refresh preserves a device by ID and clears it after disconnect',
    () async {
      final host = FakeDiscovery();
      final controller = SetupController(host);
      addTearDown(controller.dispose);
      await controller.refresh();
      controller.select('Camera', 'usb:1');
      host.inventory.cameras.single.name = 'Renamed camera';
      await controller.refresh();
      expect(controller.selection['Camera'], 'usb:1');
      host.inventory.cameras.clear();
      await controller.refresh();
      expect(controller.selection.containsKey('Camera'), isFalse);
      expect(controller.disconnected, contains('Camera'));
    },
  );

  test('Screen discovery failure preserves independent camera and permission results', () async {
    final host = FakeDiscovery();
    host.inventory.screenDiscoveryError = 'Screen access unavailable';
    final controller = SetupController(host);
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.inventory!.cameras.single.id, 'usb:1');
    expect(controller.permissions!.microphone, PermissionStatus.denied);
    expect(controller.inventory!.screenDiscoveryError, isNotNull);
  });
}
