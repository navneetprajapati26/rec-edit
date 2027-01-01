import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/platform/native_backend.dart';
import 'package:recedit/core/platform/platform_selection.dart';
import 'package:recedit/core/theme/desktop.dart';
import 'package:recedit/core/workspace/workspace.dart';
import 'package:recedit/features/mcp/application/integration.dart';
import 'package:recedit/features/setup/presentation/controllers/setup_controller.dart';
import 'package:recedit/features/studio/presentation/screens/studio_screen.dart';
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

/// Has one device of each kind, can fail or wait, and remembers the previews.
class FakeRecorder extends FakeDiscovery {
  FakeRecorder() {
    permissions
      ..microphone = PermissionStatus.granted
      ..screenRecording = PermissionStatus.granted;
    inventory
      ..cameras = [CameraDevice(id: 'cam-1', name: 'Camera')]
      ..microphones = [MicrophoneDevice(id: 'mic-1', name: 'Microphone')]
      ..displays = [DisplayDevice(id: 'disp-1', name: 'Display')];
  }
  final previews = <RecordingConfiguration>[];
  Completer<void>? gate;
  Object? failure;

  @override
  Future<DeviceInventory> refreshDevices() async {
    await gate?.future;
    if (failure case final failure?) throw failure;
    return inventory;
  }

  @override
  Future<RecordingStatus> getRecordingStatus() async =>
      RecordingStatus(state: RecorderState.idle, durationMs: 0);

  @override
  Future<int> startPreview(RecordingConfiguration configuration) async {
    previews.add(configuration);
    return 1;
  }
}

class FakePreferences extends Fake implements ProjectApi {
  FakePreferences(this.saved);
  final Map<String, dynamic> saved;

  @override
  Future<String> preferences() async => jsonEncode(saved);

  @override
  Future<String> storage(FolderAction action) async => '{}';

  @override
  Future<List<String>> projects() async => [];
}

class FakeCapabilities extends Fake implements PlatformCapabilitiesService {
  @override
  Future<PlatformCapabilities> detect() async => current();

  @override
  PlatformCapabilities current() =>
      NativePlatformCapabilitiesService().current();
}

/// A container whose [setupProvider] stays alive, as if a screen watched it.
/// Its first load has started, but is not finished.
Future<ProviderContainer> openSetup(
  RecorderHostApi host, {
  Map<String, dynamic> preferences = const {},
}) async {
  final capabilities = FakeCapabilities();
  final container = ProviderContainer.test(
    overrides: [
      platformBundleProvider.overrideWithValue(
        RECeditPlatformBundle(
          capabilitiesService: capabilities,
          capabilities: capabilities.current(),
          recorderApi: host,
          projectApi: FakePreferences(preferences),
          transportFactory: null,
        ),
      ),
    ],
  );
  container.read(workspaceProvider);
  await Future<void>.delayed(Duration.zero);
  container.listen(setupProvider, (_, _) {});
  return container;
}

/// Like [openSetup], after the first load.
Future<ProviderContainer> loadedSetup(
  RecorderHostApi host, {
  Map<String, dynamic> preferences = const {},
}) async {
  final container = await openSetup(host, preferences: preferences);
  await Future<void>.delayed(Duration.zero);
  expect(container.read(setupProvider).busy, isFalse);
  return container;
}

void main() {
  test(
    'Recording setup requires camera, mic and exactly one screen source',
    () async {
      final container = await loadedSetup(FakeDiscovery());
      final controller = container.read(setupProvider.notifier);
      SetupState setup() => container.read(setupProvider);
      controller.select('Camera', 'camera');
      controller.select('Microphone', 'mic');
      expect(setup().configuration, isNull);
      controller.select('Display', 'desktop');
      expect(setup().configuration!.kind, SourceKind.display);
      controller.select('Window', '47');
      expect(setup().configuration!.sourceId, '47');
      expect(setup().selection.containsKey('Display'), isFalse);
      controller.select('Display', 'external');
      expect(setup().configuration!.sourceId, 'external');
      expect(setup().selection.containsKey('Window'), isFalse);
    },
  );

  test(
    'Refresh preserves a device by ID and clears it after disconnect',
    () async {
      final host = FakeDiscovery();
      final container = await loadedSetup(host);
      final controller = container.read(setupProvider.notifier);
      SetupState setup() => container.read(setupProvider);
      await controller.refresh();
      controller.select('Camera', 'usb:1');
      host.inventory.cameras.single.name = 'Renamed camera';
      await controller.refresh();
      expect(setup().selection['Camera'], 'usb:1');
      host.inventory.cameras.clear();
      await controller.refresh();
      expect(setup().selection.containsKey('Camera'), isFalse);
      expect(setup().disconnected, contains('Camera'));
    },
  );

  test('Screen discovery failure preserves independent camera and permission results', () async {
    final host = FakeDiscovery();
    host.inventory.screenDiscoveryError = 'Screen access unavailable';
    final container = await loadedSetup(host);
    final controller = container.read(setupProvider.notifier);
    SetupState setup() => container.read(setupProvider);
    await controller.refresh();
    expect(setup().inventory!.cameras.single.id, 'usb:1');
    expect(setup().permissions!.microphone, PermissionStatus.denied);
    expect(setup().inventory!.screenDiscoveryError, isNotNull);
  });

  test('Camera-only mode requires only camera and microphone and emits empty sourceId', () async {
    final container = await loadedSetup(FakeDiscovery());
    final controller = container.read(setupProvider.notifier);
    SetupState setup() => container.read(setupProvider);
    var notifications = 0;
    container.listen(setupProvider, (_, _) => notifications++);

    controller.setCaptureMode(CaptureMode.cameraOnly);
    expect(setup().captureMode, CaptureMode.cameraOnly);
    expect(notifications, 1);
    controller.setCaptureMode(CaptureMode.cameraOnly);
    expect(notifications, 1);

    expect(setup().configuration, isNull);
    controller.select('Camera', 'cam-1');
    expect(setup().configuration, isNull);
    controller.select('Microphone', 'mic-1');

    final config = setup().configuration!;
    expect(config.cameraId, 'cam-1');
    expect(config.microphoneId, 'mic-1');
    expect(config.sourceId, '');
    expect(config.kind, SourceKind.display);
    expect(config.captureMode, CaptureMode.cameraOnly);
    expect(config.scriptText, isNull);
  });

  test('scriptText is omitted when blank and preserved when provided in both modes', () async {
    final container = await loadedSetup(FakeDiscovery());
    final controller = container.read(setupProvider.notifier);
    SetupState setup() => container.read(setupProvider);

    controller.select('Camera', 'cam-1');
    controller.select('Microphone', 'mic-1');
    controller.select('Display', 'disp-1');

    expect(setup().configuration!.captureMode, CaptureMode.screenCamera);
    expect(setup().configuration!.scriptText, isNull);

    controller.setScriptText('   \n  ');
    expect(setup().configuration!.scriptText, isNull);

    controller.setScriptText('Hello world!\nLine two.');
    expect(setup().configuration!.scriptText, 'Hello world!\nLine two.');
    expect(setup().configuration!.captureMode, CaptureMode.screenCamera);

    controller.setCaptureMode(CaptureMode.cameraOnly);
    final camOnlyConfig = setup().configuration!;
    expect(camOnlyConfig.captureMode, CaptureMode.cameraOnly);
    expect(camOnlyConfig.sourceId, '');
    expect(camOnlyConfig.scriptText, 'Hello world!\nLine two.');
  });

  test('The first load starts by itself and is busy from the start', () async {
    final container = await openSetup(FakeRecorder());
    expect(container.read(setupProvider).busy, isTrue);
    expect(container.read(setupProvider).inventory, isNull);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(setupProvider).busy, isFalse);
    expect(container.read(setupProvider).inventory!.cameras, hasLength(1));
  });

  test('The saved camera and microphone are the starting selection', () async {
    final container = await openSetup(
      FakeRecorder(),
      preferences: {'camera': 'cam-1', 'mic': 'unplugged'},
    );
    expect(container.read(setupProvider).selection, {
      'Camera': 'cam-1',
      'Microphone': 'unplugged',
    });
    await Future<void>.delayed(Duration.zero);
    final setup = container.read(setupProvider);
    expect(setup.selection, {'Camera': 'cam-1'});
    expect(setup.disconnected, {'Microphone'});
  });

  test('A failed refresh empties the device lists and keeps the rest', () async {
    final host = FakeRecorder();
    final container = await loadedSetup(host, preferences: {'camera': 'cam-1'});
    host.failure = StateError('no devices');
    await container.read(setupProvider.notifier).refresh();
    final failed = container.read(setupProvider);
    expect(failed.inventory, isNull);
    expect(failed.error, contains('no devices'));
    expect(failed.busy, isFalse);
    expect(failed.selection, {'Camera': 'cam-1'});
    expect(failed.permissions, host.permissions);

    host.failure = null;
    await container.read(setupProvider.notifier).refresh();
    expect(container.read(setupProvider).error, isNull);
    expect(container.read(setupProvider).inventory, isNotNull);
  });

  test('A choice made during a refresh is kept', () async {
    final host = FakeRecorder();
    final container = await loadedSetup(host);
    host.gate = Completer();
    final refresh = container.read(setupProvider.notifier).refresh();
    container.read(setupProvider.notifier).select('Camera', 'cam-1');
    host.gate!.complete();
    await refresh;
    expect(container.read(setupProvider).selection, {'Camera': 'cam-1'});
  });

  for (final fails in [false, true]) {
    test('Closing during a ${fails ? 'failing ' : ''}refresh is safe', () async {
      final host = FakeRecorder();
      final container = await loadedSetup(host);
      host.gate = Completer();
      if (fails) host.failure = StateError('closed');
      final notifier = container.read(setupProvider.notifier);
      final refresh = notifier.refresh();
      container.dispose();
      host.gate!.complete();
      await refresh;
      await notifier.refresh();
    });
  }

  group('StudioScreen', () {
    Future<void> openStudio(
      WidgetTester tester,
      ProviderContainer container,
    ) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: desktopTheme(),
            home: const StudioScreen(initialCaptureMode: CaptureMode.cameraOnly),
          ),
        ),
      );
    }

    testWidgets('shows its opening mode in the first frame', (tester) async {
      final container = (await tester.runAsync(
        () => loadedSetup(FakeRecorder()),
      ))!;
      expect(
        container.read(setupProvider).captureMode,
        CaptureMode.screenCamera,
      );
      // pumpWidget draws exactly one frame.
      await openStudio(tester, container);
      expect(
        find.text(
          'Choose Camera and Microphone in Media setup for live preview',
        ),
        findsOneWidget,
      );
      expect(container.read(setupProvider).captureMode, CaptureMode.cameraOnly);
    });

    testWidgets('starts the automatic preview once, in its opening mode', (
      tester,
    ) async {
      final host = FakeRecorder();
      final container = (await tester.runAsync(
        () => loadedSetup(
          host,
          preferences: {'camera': 'cam-1', 'mic': 'mic-1'},
        ),
      ))!;
      container.read(setupProvider.notifier).select('Display', 'disp-1');
      await openStudio(tester, container);
      await tester.pump();
      await tester.pump();
      expect(host.previews.single.captureMode, CaptureMode.cameraOnly);
      expect(host.previews.single.sourceId, '');
    });

    testWidgets('gives MCP the setup as it is after each change', (
      tester,
    ) async {
      final host = FakeRecorder();
      final container = (await tester.runAsync(() => loadedSetup(host)))!;
      await openStudio(tester, container);
      final remote = container.read(mcpProvider.notifier).service.recorder!;

      host.inventory.cameras.add(CameraDevice(id: 'cam-2', name: 'New'));
      final cameras = await remote('get_available_cameras', {});
      expect(cameras['devices'], hasLength(2));

      final result = await remote('set_recording_configuration', {
        'Camera': 'cam-2',
        'Microphone': 'mic-1',
      });
      expect(result['captureMode'], 'cameraOnly');
      expect(jsonDecode(jsonEncode(result['devices'])), {
        'Camera': 'cam-2',
        'Microphone': 'mic-1',
      });
      // The client starts the preview itself, so it must not start on its own.
      await tester.pump();
      await tester.pump();
      expect(host.previews, isEmpty);
    });
  });
}
