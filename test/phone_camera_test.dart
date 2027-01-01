import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/platform/native_backend.dart';
import 'package:recedit/core/platform/platform_selection.dart';
import 'package:recedit/core/workspace/workspace.dart';
import 'package:recedit/features/phone_camera/presentation/controllers/phone_camera_controller.dart';
import 'package:recedit/features/phone_camera/presentation/screens/webcam_screen.dart';
import 'package:recedit/features/phone_camera/presentation/widgets/pairing_dialog.dart';
import 'package:recedit/features/setup/presentation/screens/setup_screen.dart';
import 'package:recedit/generated/recorder.g.dart';

const code = 'recedit://camera?v=1&s=00&k=00&h=10.0.0.2&p=5000';

class FakeLaptop extends Fake implements PhoneCameraApi {
  int pairings = 0, disconnects = 0, switches = 0;
  Object? failure;

  /// Keeps startPairing waiting until the test completes it.
  Completer<PhoneLinkStatus>? pending;

  @override
  Future<PhoneLinkStatus> startPairing() async {
    pairings++;
    if (pending case final answer?) return answer.future;
    if (failure case final error?) throw error;
    return PhoneLinkStatus(
      state: PhoneLinkState.waiting,
      code: code,
      expiresInMs: 120000,
    );
  }

  @override
  Future<void> disconnectPhone() async => disconnects++;

  @override
  Future<void> switchPhoneCamera() async => switches++;
}

class FakeWebcam extends Fake implements WebcamApi {
  int starts = 0, stops = 0, switches = 0;

  @override
  Future<WebcamStatus> startWebcam() async {
    starts++;
    return WebcamStatus(state: WebcamState.scanning, width: 720, height: 1280);
  }

  @override
  Future<void> stopWebcam() async => stops++;

  @override
  Future<void> switchCamera() async => switches++;
}

class FakeDevices extends Fake implements RecorderHostApi {
  int refreshes = 0;

  @override
  Future<DeviceInventory> refreshDevices() async {
    refreshes++;
    return DeviceInventory(
      cameras: [],
      microphones: [],
      displays: [],
      windows: [],
    );
  }

  @override
  Future<RecorderPermissions> checkPermissions() async => RecorderPermissions(
    camera: PermissionStatus.granted,
    microphone: PermissionStatus.granted,
    screenRecording: PermissionStatus.granted,
  );
}

class FakePreferences extends Fake implements ProjectApi {
  @override
  Future<String> preferences() async => jsonEncode(<String, dynamic>{});

  @override
  Future<String> storage(FolderAction action) async => '{}';

  @override
  Future<List<String>> projects() async => [];
}

void main() {
  late FakeLaptop laptop;
  late ProviderContainer container;
  late PhoneCameraNotifier phone;
  String? result = 'open';

  PhoneCameraState state() => container.read(phoneCameraProvider);

  /// A phone provider that uses [api] and hears no native events.
  /// [devices] also replaces the recorder, for the recording setup page.
  void createPhone(FakeLaptop api, {FakeDevices? devices}) {
    final capabilities = NativePlatformCapabilitiesService();
    container = ProviderContainer.test(
      overrides: [
        if (devices != null)
          platformBundleProvider.overrideWithValue(
            RECeditPlatformBundle(
              capabilitiesService: capabilities,
              capabilities: capabilities.current(),
              recorderApi: devices,
              projectApi: FakePreferences(),
              transportFactory: null,
            ),
          ),
        phoneCameraApiProvider.overrideWithValue(api),
        phoneCameraProvider.overrideWith(
          () => PhoneCameraNotifier(listen: false),
        ),
      ],
    );
    phone = container.read(phoneCameraProvider.notifier);
  }

  /// The button that opens the dialog leaves the page when [opener] is false.
  Future<void> openDialog(
    WidgetTester tester, {
    ValueNotifier<bool>? opener,
  }) async {
    laptop = FakeLaptop();
    createPhone(laptop);
    result = 'open';
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: ValueListenableBuilder(
            valueListenable: opener ?? ValueNotifier(true),
            builder: (_, shown, _) => !shown
                ? const SizedBox()
                : Consumer(
                    builder: (context, ref, _) => TextButton(
                      onPressed: () async =>
                          result = await showPairingDialog(context, ref),
                      child: const Text('Pair'),
                    ),
                  ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Pair'));
    await tester.pumpAndSettle();
  }

  testWidgets('A scanned code closes the dialog and keeps the phone', (
    tester,
  ) async {
    await openDialog(tester);
    expect(find.byType(QrView), findsOneWidget);
    expect(find.textContaining('Code expires in'), findsOneWidget);
    phone.onPhoneLinkChanged(
      PhoneLinkStatus(
        state: PhoneLinkState.connected,
        cameraId: 'phone:1',
        deviceName: 'Pixel',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PairingDialog), findsNothing);
    expect(result, 'phone:1');
    expect(laptop.disconnects, 0);
  });

  testWidgets('The studio says when the phone is away', (tester) async {
    createPhone(FakeLaptop());
    Future<void> show(PhoneLinkState state, {bool recording = true}) async {
      phone.onPhoneLinkChanged(PhoneLinkStatus(state: state));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: PhoneDropPill(recording: recording)),
        ),
      );
      await tester.pump();
    }

    await show(PhoneLinkState.connected);
    expect(find.byType(Text), findsNothing);
    await show(PhoneLinkState.reconnecting);
    expect(state().connected, isTrue);
    expect(find.textContaining('Reconnecting'), findsOneWidget);
    await show(PhoneLinkState.lost);
    expect(state().connected, isFalse);
    expect(find.textContaining('voice is still recorded'), findsOneWidget);
    await show(PhoneLinkState.lost, recording: false);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('The laptop can switch the phone camera while it is connected', (
    tester,
  ) async {
    final laptop = FakeLaptop();
    createPhone(laptop);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: SwitchPhoneCameraButton()),
        ),
      ),
    );
    phone.onPhoneLinkChanged(PhoneLinkStatus(state: PhoneLinkState.connected));
    await tester.pump();
    await tester.tap(find.byType(SwitchPhoneCameraButton));
    expect(laptop.switches, 1);
    phone.onPhoneLinkChanged(
      PhoneLinkStatus(state: PhoneLinkState.reconnecting),
    );
    await tester.pump();
    await tester.tap(find.byType(SwitchPhoneCameraButton));
    expect(laptop.switches, 1);
  });

  testWidgets('Closing the dialog closes the port', (tester) async {
    await openDialog(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(laptop.disconnects, 1);
  });

  testWidgets('The port closes when the widget that asked has gone', (
    tester,
  ) async {
    final opener = ValueNotifier(true);
    addTearDown(opener.dispose);
    await openDialog(tester, opener: opener);
    opener.value = false;
    await tester.pump();
    expect(find.text('Pair'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(laptop.disconnects, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A phone that is already connected closes the dialog once', (
    tester,
  ) async {
    laptop = FakeLaptop()..pending = Completer();
    createPhone(laptop);
    phone.onPhoneLinkChanged(
      PhoneLinkStatus(state: PhoneLinkState.connected, cameraId: 'phone:1'),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () async =>
                  result = await showPairingDialog(context, ref),
              child: const Text('Pair'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Pair'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PairingDialog), findsOneWidget);
    // Two changes follow (the error, then no longer starting): one pop.
    laptop.pending!.completeError(PlatformException(code: 'busy'));
    await tester.pumpAndSettle();
    expect(find.byType(PairingDialog), findsNothing);
    expect(find.text('Pair'), findsOneWidget);
    expect(result, 'phone:1');
    expect(laptop.disconnects, 0);
  });

  test('An event during startPairing keeps its deadline', () async {
    final laptop = FakeLaptop()..pending = Completer();
    createPhone(laptop);
    final pairing = phone.pair();
    await phone.pair();
    expect(laptop.pairings, 1);
    expect(state().starting, isTrue);

    final waiting = PhoneLinkStatus(
      state: PhoneLinkState.waiting,
      code: code,
      expiresInMs: 60000,
    );
    phone.onPhoneLinkChanged(waiting);
    final deadline = state().expires;
    expect(deadline, isNotNull);
    expect(state().starting, isTrue);

    laptop.pending!.complete(
      PhoneLinkStatus(
        state: PhoneLinkState.waiting,
        code: code,
        expiresInMs: 120000,
      ),
    );
    await pairing;
    expect(state().starting, isFalse);
    expect(state().status.expiresInMs, 120000);
    expect(state().expires, deadline);
  });

  test('Cancelling during startPairing closes the port', () async {
    final laptop = FakeLaptop()..pending = Completer();
    createPhone(laptop);
    final pairing = phone.pair();
    await phone.cancelPairing();
    expect(laptop.disconnects, 1);
    laptop.pending!.complete(PhoneLinkStatus(state: PhoneLinkState.idle));
    await pairing;
    expect(state().starting, isFalse);
    expect(state().status.state, PhoneLinkState.idle);
  });

  test('cancelPairing keeps a connected phone', () async {
    final laptop = FakeLaptop();
    createPhone(laptop);
    for (final (link, disconnects) in [
      (PhoneLinkState.connected, 0),
      (PhoneLinkState.reconnecting, 0),
      (PhoneLinkState.waiting, 1),
    ]) {
      phone.onPhoneLinkChanged(PhoneLinkStatus(state: link));
      await phone.cancelPairing();
      expect(laptop.disconnects, disconnects, reason: link.name);
    }
  });

  testWidgets('The setup page reads the devices again when a phone leaves', (
    tester,
  ) async {
    final devices = FakeDevices();
    createPhone(FakeLaptop(), devices: devices);
    container.read(workspaceProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SetupScreen())),
      ),
    );
    await tester.pumpAndSettle();
    final before = devices.refreshes;
    Future<void> show(PhoneLinkState link, {String? name}) async {
      phone.onPhoneLinkChanged(PhoneLinkStatus(state: link, deviceName: name));
      await tester.pumpAndSettle();
    }

    await show(PhoneLinkState.connected, name: 'Pixel');
    expect(find.text('Disconnect Pixel'), findsOneWidget);
    await show(PhoneLinkState.reconnecting, name: 'Pixel');
    expect(devices.refreshes, before);
    await show(PhoneLinkState.lost);
    expect(find.text('Use phone as camera'), findsOneWidget);
    expect(devices.refreshes, before + 1);
    await show(PhoneLinkState.idle);
    expect(devices.refreshes, before + 1);
  }, skip: !NativePlatformCapabilitiesService().current().phoneAsCamera);

  testWidgets('The app provider listens to native events', (tester) async {
    addTearDown(() => PhoneCameraEvents.setUp(null));
    container = ProviderContainer.test(
      overrides: [phoneCameraApiProvider.overrideWithValue(FakeLaptop())],
    );
    Future<void> send(PhoneLinkState link) =>
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'dev.flutter.pigeon.recedit.PhoneCameraEvents.onPhoneLinkChanged',
          PhoneCameraEvents.pigeonChannelCodec.encodeMessage([
            PhoneLinkStatus(state: link),
          ]),
          null,
        );
    expect(state().status.state, PhoneLinkState.idle);
    await send(PhoneLinkState.connected);
    expect(state().connected, isTrue);

    // Native code keeps its listener; a late event must not throw.
    container.dispose();
    await send(PhoneLinkState.lost);
    expect(tester.takeException(), isNull);
  });

  testWidgets('An expired code is hidden and can be replaced', (tester) async {
    await openDialog(tester);
    phone.onPhoneLinkChanged(PhoneLinkStatus(state: PhoneLinkState.expired));
    await tester.pump();
    expect(find.byType(QrView), findsNothing);
    expect(find.text('This code expired.'), findsOneWidget);
    await tester.tap(find.text('New code'));
    await tester.pumpAndSettle();
    expect(laptop.pairings, 2);
    expect(find.byType(QrView), findsOneWidget);

    laptop.failure = PlatformException(code: 'x', message: 'Not on a network.');
    await phone.pair();
    await tester.pump();
    expect(find.text('Not on a network.'), findsOneWidget);
  });

  testWidgets('The phone screen follows the link and stops when left', (
    tester,
  ) async {
    final api = FakeWebcam();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(
              Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => WebcamScreen(api: api)),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Scan the code on your laptop'), findsOneWidget);

    final State<StatefulWidget> screen = tester.state(
      find.byType(WebcamScreen),
    );
    final events = screen as WebcamEvents;
    WebcamStatus next(WebcamState state, {String? message}) => WebcamStatus(
      state: state,
      width: 720,
      height: 1280,
      laptopName: 'My Mac',
      canSwitch: true,
      message: message,
    );
    events.onWebcamChanged(next(WebcamState.sending));
    await tester.pump();
    expect(find.text('Sending to My Mac'), findsOneWidget);
    await tester.tap(find.byTooltip('Switch camera'));
    expect(api.switches, 1);
    await tester.tap(find.text('Stop'));
    expect(api.stops, 1);

    events.onWebcamChanged(next(WebcamState.reconnecting));
    await tester.pump();
    expect(find.text('Reconnecting to My Mac…'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);

    events.onWebcamChanged(next(WebcamState.failed, message: 'Link lost.'));
    await tester.pump();
    expect(find.text('Link lost.'), findsOneWidget);
    await tester.tap(find.text('Scan a code'));
    await tester.pumpAndSettle();
    expect(api.starts, 2);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(api.stops, 2);
  });
}
