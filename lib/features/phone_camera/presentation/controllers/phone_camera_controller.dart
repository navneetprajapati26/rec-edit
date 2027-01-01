import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/platform_selection.dart';
import '../../../../generated/recorder.g.dart';

final phoneCameraApiProvider = Provider<PhoneCameraApi>(
  (ref) => createPhoneCameraApi(),
);

/// Not autoDispose: the phone stays connected while the user changes screens.
final phoneCameraProvider =
    NotifierProvider<PhoneCameraNotifier, PhoneCameraState>(
      PhoneCameraNotifier.new,
    );

/// The part of a native error that is written for the user.
String errorText(Object error) =>
    error is PlatformException ? error.message ?? error.code : '$error';

/// One snapshot of the phone link. It never changes: [PhoneCameraNotifier]
/// replaces it, so read the provider again after an `await` or an action.
@immutable
class PhoneCameraState {
  const PhoneCameraState({
    required this.status,
    this.expires,
    this.error,
    this.starting = false,
  });

  /// Generated, so its fields can be set. Never do that: replace the status.
  final PhoneLinkStatus status;
  final DateTime? expires;
  final String? error;
  final bool starting;

  /// Also true for a short time after the link drops, while the phone may return.
  bool get connected =>
      status.state == PhoneLinkState.connected ||
      status.state == PhoneLinkState.reconnecting;

  /// Nullable fields take a function, so that `error: () => null` (clear it)
  /// differs from leaving `error` out (keep it).
  PhoneCameraState copyWith({
    PhoneLinkStatus? status,
    ValueGetter<DateTime?>? expires,
    ValueGetter<String?>? error,
    bool? starting,
  }) => PhoneCameraState(
    status: status ?? this.status,
    expires: expires == null ? this.expires : expires(),
    error: error == null ? this.error : error(),
    starting: starting ?? this.starting,
  );
}

/// The laptop's side of a phone camera: shows a code and follows the connection.
class PhoneCameraNotifier extends Notifier<PhoneCameraState>
    implements PhoneCameraEvents {
  /// Tests pass `listen: false` to stay away from native events.
  PhoneCameraNotifier({this.listen = true});

  final bool listen;
  late PhoneCameraApi _api;

  @override
  PhoneCameraState build() {
    _api = ref.read(phoneCameraApiProvider);
    // Only attaches; events come later, after build() has returned.
    if (listen) attachPhoneCameraEvents(this);
    return PhoneCameraState(
      status: PhoneLinkStatus(state: PhoneLinkState.idle),
    );
  }

  @override
  void onPhoneLinkChanged(PhoneLinkStatus status) {
    // Native code keeps this object, also after the provider is disposed.
    if (!ref.mounted) return;
    state = state.copyWith(
      status: status,
      // Each code has one deadline; later messages must not extend it.
      expires: () => status.state == PhoneLinkState.waiting
          ? state.expires ??
                DateTime.now().add(
                  Duration(milliseconds: status.expiresInMs ?? 0),
                )
          : null,
    );
  }

  Future<void> pair() async {
    if (!ref.mounted || state.starting) return;
    state = state.copyWith(
      starting: true,
      error: () => null,
      expires: () => null,
    );
    try {
      onPhoneLinkChanged(await _api.startPairing());
    } catch (e) {
      _fail(e);
    } finally {
      if (ref.mounted) state = state.copyWith(starting: false);
    }
  }

  /// Closes the port again when nobody scanned the code.
  Future<void> cancelPairing() async {
    // Without a provider nobody can use the phone, so close the port then too.
    if (!ref.mounted || !state.connected) await disconnect();
  }

  Future<void> disconnect() => _ask(_api.disconnectPhone);
  Future<void> switchCamera() => _ask(_api.switchPhoneCamera);

  Future<void> _ask(Future<void> Function() command) async {
    try {
      await command();
    } catch (e) {
      _fail(e);
    }
  }

  void _fail(Object error) {
    if (ref.mounted) state = state.copyWith(error: () => errorText(error));
  }
}
