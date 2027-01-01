import 'package:flutter_test/flutter_test.dart';
import 'package:recedit/features/setup/presentation/controllers/setup_controller.dart';
import 'package:recedit/generated/recorder.g.dart';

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

  test('Camera-only mode requires only camera and microphone and emits empty sourceId', () {
    final controller = SetupController(FakeDiscovery());
    addTearDown(controller.dispose);
    var notifications = 0;
    controller.addListener(() => notifications++);

    controller.setCaptureMode(CaptureMode.cameraOnly);
    expect(controller.captureMode, CaptureMode.cameraOnly);
    expect(notifications, 1);
    controller.setCaptureMode(CaptureMode.cameraOnly);
    expect(notifications, 1);

    expect(controller.configuration, isNull);
    controller.select('Camera', 'cam-1');
    expect(controller.configuration, isNull);
    controller.select('Microphone', 'mic-1');

    final config = controller.configuration!;
    expect(config.cameraId, 'cam-1');
    expect(config.microphoneId, 'mic-1');
    expect(config.sourceId, '');
    expect(config.kind, SourceKind.display);
    expect(config.captureMode, CaptureMode.cameraOnly);
    expect(config.scriptText, isNull);
  });

  test('scriptText is omitted when blank and preserved when provided in both modes', () {
    final controller = SetupController(FakeDiscovery());
    addTearDown(controller.dispose);

    controller.select('Camera', 'cam-1');
    controller.select('Microphone', 'mic-1');
    controller.select('Display', 'disp-1');

    expect(controller.configuration!.captureMode, CaptureMode.screenCamera);
    expect(controller.configuration!.scriptText, isNull);

    controller.setScriptText('   \n  ');
    expect(controller.configuration!.scriptText, isNull);

    controller.setScriptText('Hello world!\nLine two.');
    expect(controller.configuration!.scriptText, 'Hello world!\nLine two.');
    expect(controller.configuration!.captureMode, CaptureMode.screenCamera);

    controller.setCaptureMode(CaptureMode.cameraOnly);
    final camOnlyConfig = controller.configuration!;
    expect(camOnlyConfig.captureMode, CaptureMode.cameraOnly);
    expect(camOnlyConfig.sourceId, '');
    expect(camOnlyConfig.scriptText, 'Hello world!\nLine two.');
  });
}
