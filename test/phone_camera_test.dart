import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/phone_camera/presentation/controllers/phone_camera_controller.dart';
import 'package:recedit/features/phone_camera/presentation/screens/webcam_screen.dart';
import 'package:recedit/features/phone_camera/presentation/widgets/pairing_dialog.dart';
import 'package:recedit/generated/recorder.g.dart';

const code = 'recedit://camera?v=1&s=00&k=00&h=10.0.0.2&p=5000';

class FakeLaptop extends Fake implements PhoneCameraApi {
  int pairings = 0, disconnects = 0, switches = 0;
  Object? failure;

  @override
  Future<PhoneLinkStatus> startPairing() async {
    pairings++;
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

void main() {
  late FakeLaptop laptop;
  late PhoneCameraController phone;
  String? result = 'open';

  Future<void> openDialog(WidgetTester tester) async {
    laptop = FakeLaptop();
    phone = PhoneCameraController(laptop);
    result = 'open';
    await tester.pumpWidget(
      ProviderScope(
        overrides: [phoneCameraProvider.overrideWith((_) => phone)],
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
    phone = PhoneCameraController(FakeLaptop());
    Future<void> show(PhoneLinkState state, {bool recording = true}) async {
      phone.onPhoneLinkChanged(PhoneLinkStatus(state: state));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [phoneCameraProvider.overrideWith((_) => phone)],
          child: MaterialApp(home: PhoneDropPill(recording: recording)),
        ),
      );
      await tester.pump();
    }

    await show(PhoneLinkState.connected);
    expect(find.byType(Text), findsNothing);
    await show(PhoneLinkState.reconnecting);
    expect(phone.connected, isTrue);
    expect(find.textContaining('Reconnecting'), findsOneWidget);
    await show(PhoneLinkState.lost);
    expect(phone.connected, isFalse);
    expect(find.textContaining('voice is still recorded'), findsOneWidget);
    await show(PhoneLinkState.lost, recording: false);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('The laptop can switch the phone camera while it is connected', (
    tester,
  ) async {
    final laptop = FakeLaptop();
    phone = PhoneCameraController(laptop);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [phoneCameraProvider.overrideWith((_) => phone)],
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
