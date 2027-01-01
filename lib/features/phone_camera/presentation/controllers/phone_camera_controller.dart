import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../../../core/platform/platform_selection.dart';
import '../../../../generated/recorder.g.dart';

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
