import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../../core/platform/platform_selection.dart';
import '../../generated/recorder.g.dart';
import '../library/workspace.dart';

final phoneCameraProvider = ChangeNotifierProvider<PhoneCameraController>(
  (ref) => PhoneCameraController(createPhoneCameraApi(), listen: true),
);

/// The part of a native error that is written for the user.
String errorText(Object error) =>
    error is PlatformException ? error.message ?? error.code : '$error';

/// The laptop's side of a phone camera: shows a code and follows the connection.
class PhoneCameraController extends ChangeNotifier
    implements PhoneCameraEvents {
  PhoneCameraController(this.api, {bool listen = false}) {
    if (listen) attachPhoneCameraEvents(this);
  }

  final PhoneCameraApi api;
  PhoneLinkStatus status = PhoneLinkStatus(state: PhoneLinkState.idle);
  DateTime? expires;
  String? error;
  bool starting = false;

  /// Also true for a short time after the link drops, while the phone may return.
  bool get connected =>
      status.state == PhoneLinkState.connected ||
      status.state == PhoneLinkState.reconnecting;

  @override
  void onPhoneLinkChanged(PhoneLinkStatus status) {
    this.status = status;
    if (status.state == PhoneLinkState.waiting) {
      expires ??= DateTime.now().add(
        Duration(milliseconds: status.expiresInMs ?? 0),
      );
    } else {
      expires = null;
    }
    notifyListeners();
  }

  Future<void> pair() async {
    if (starting) return;
    starting = true;
    error = null;
    expires = null;
    notifyListeners();
    try {
      onPhoneLinkChanged(await api.startPairing());
    } catch (e) {
      error = errorText(e);
    } finally {
      starting = false;
      notifyListeners();
    }
  }

  /// Closes the port again when nobody scanned the code.
  Future<void> cancelPairing() async {
    if (!connected) await disconnect();
  }

  Future<void> disconnect() => _ask(api.disconnectPhone);
  Future<void> switchCamera() => _ask(api.switchPhoneCamera);

  Future<void> _ask(Future<void> Function() command) async {
    try {
      await command();
    } catch (e) {
      error = errorText(e);
      notifyListeners();
    }
  }
}

/// Shows the code. Completes with the phone's camera id, or null when it is closed.
Future<String?> showPairingDialog(BuildContext context, WidgetRef ref) async {
  final phone = ref.read(phoneCameraProvider);
  unawaited(phone.pair());
  final id = await showDialog<String>(
    context: context,
    builder: (_) => const PairingDialog(),
  );
  await phone.cancelPairing();
  return id;
}

class PairingDialog extends ConsumerStatefulWidget {
  const PairingDialog({super.key});

  @override
  ConsumerState<PairingDialog> createState() => _PairingDialogState();
}

class _PairingDialogState extends ConsumerState<PairingDialog> {
  late final Timer clock;

  @override
  void initState() {
    super.initState();
    clock = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(phoneCameraProvider, (_, phone) {
      if (phone.connected && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, phone.status.cameraId);
      }
    });
    final phone = ref.watch(phoneCameraProvider);
    final colors = Theme.of(context).colorScheme;
    final code = phone.status.state == PhoneLinkState.waiting
        ? phone.status.code
        : null;
    final left = phone.expires?.difference(DateTime.now()).inSeconds ?? 0;
    final isWeb = ref.read(platformBundleProvider).capabilities.isWeb;
    final expired = phone.status.state == PhoneLinkState.expired;
    final problem =
        phone.error ??
        phone.status.message ??
        (expired ? 'This code expired.' : null);

    return AlertDialog(
      title: const Text('Use phone as camera'),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 300,
                child: code != null
                    ? QrView(code)
                    : Center(
                        child: phone.starting
                            ? const CircularProgressIndicator()
                            : Icon(
                                Icons.qr_code_2_rounded,
                                size: 96,
                                color: colors.outline,
                              ),
                      ),
              ),
              const SizedBox(height: 14),
              const Text(
                '1. Open RECedit on your Android phone.\n'
                '2. Tap Use as webcam and scan this code.',
                style: TextStyle(fontSize: 13, height: 1.5),
              ),
              const SizedBox(height: 10),
              Text(
                'Both devices must be on the same Wi-Fi, or this computer on '
                'the phone’s hotspot. The picture goes straight between them.'
                '${isWeb ? ' After the scan, your browser asks to reach devices '
                          'on your local network. Choose Allow.' : ''}',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              if (problem != null)
                Text(
                  problem,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: colors.legible(warn)),
                )
              else if (code != null)
                Text(
                  'Code expires in ${left ~/ 60}:'
                  '${(left.clamp(0, 600) % 60).toString().padLeft(2, '0')}',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (code == null && !phone.starting)
          TextButton(onPressed: phone.pair, child: const Text('New code')),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

/// Changes between the phone's front and back camera, also while recording.
class SwitchPhoneCameraButton extends ConsumerWidget {
  const SwitchPhoneCameraButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phone = ref.watch(phoneCameraProvider);
    return IconButton.filledTonal(
      tooltip: 'Switch phone camera',
      onPressed: phone.status.state == PhoneLinkState.connected
          ? phone.switchCamera
          : null,
      icon: const Icon(Icons.cameraswitch_outlined, size: 18),
    );
  }
}

/// Tells the user in the studio that the phone's picture stands still.
class PhoneDropPill extends ConsumerWidget {
  const PhoneDropPill({super.key, required this.recording});
  final bool recording;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(phoneCameraProvider.select((p) => p.status.state));
    final label = switch (state) {
      PhoneLinkState.reconnecting => 'Phone disconnected. Reconnecting…',
      PhoneLinkState.lost || PhoneLinkState.idle when recording =>
        'Phone disconnected. Your voice is still recorded.',
      _ => null,
    };
    if (label == null) return const SizedBox.shrink();
    return Semantics(
      liveRegion: true,
      child: StatusPill(
        label: label,
        color: warn,
        icon: Icons.phonelink_off_rounded,
      ),
    );
  }
}

/// Always dark on white, in both themes, so phones can read it.
class QrView extends StatelessWidget {
  QrView(String text, {super.key})
    : image = QrImage(
        QrCode(
          payload: QrPayload.fromString(text),
          // A screen has no dirt or folds to correct. Fewer, larger squares
          // are easier for a soft camera.
          errorCorrectLevel: QrErrorCorrectLevel.low,
        ),
      );

  final QrImage image;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'QR code to connect a phone',
    image: true,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: CustomPaint(painter: _QrPainter(image)),
    ),
  );
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.image);
  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    // Readers need an empty border of four modules.
    final module = size.shortestSide / (image.moduleCount + 8);
    final dark = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var row = 0; row < image.moduleCount; row++) {
      for (var column = 0; column < image.moduleCount; column++) {
        if (!image.isDark(row, column)) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            (column + 4) * module,
            (row + 4) * module,
            module,
            module,
          ),
          dark,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}
