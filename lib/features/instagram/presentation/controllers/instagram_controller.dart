import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../generated/recorder.g.dart';
import '../../../editor/presentation/controllers/editor_controller.dart'
    show errorText;

final instagramApiProvider = Provider<InstagramApi>((ref) => InstagramApi());

/// The Reel of a project, or null.
final instagramPostProvider = FutureProvider.autoDispose
    .family<InstagramPost?, String>(
      (ref, projectId) =>
          ref.read(instagramApiProvider).instagramPost(projectId),
      retry: (_, _) => null,
    );

/// Shared by Settings and the Publish tab. It lives while one of them is shown or something runs.
final instagramProvider =
    NotifierProvider.autoDispose<InstagramNotifier, InstagramState>(
      InstagramNotifier.new,
    );

enum InstagramWork { none, loading, signingIn, publishing }

@immutable
class InstagramState {
  const InstagramState({
    this.work = InstagramWork.none,
    this.account,
    this.progress,
    this.result,
    this.error,
  });

  final InstagramWork work;

  /// Null until the first answer.
  final InstagramAccount? account;
  final InstagramProgress? progress;
  final InstagramPost? result;
  final String? error;

  bool get busy => work != InstagramWork.none;

  InstagramState copyWith({
    InstagramWork? work,
    InstagramAccount? account,
    ValueGetter<InstagramProgress?>? progress,
    InstagramPost? result,
    ValueGetter<String?>? error,
  }) => InstagramState(
    work: work ?? this.work,
    account: account ?? this.account,
    progress: progress == null ? this.progress : progress(),
    result: result ?? this.result,
    error: error == null ? this.error : error(),
  );
}

class InstagramNotifier extends Notifier<InstagramState> {
  late InstagramApi _api;

  @override
  InstagramState build() {
    _api = ref.read(instagramApiProvider);
    unawaited(Future.microtask(load));
    return const InstagramState();
  }

  Future<void> load() => _account(InstagramWork.loading, _api.instagramAccount);
  Future<void> enterApp() =>
      _account(InstagramWork.loading, _api.enterInstagramApp);
  Future<void> connect() =>
      _account(InstagramWork.signingIn, _api.connectInstagram);
  Future<void> disconnect() =>
      _account(InstagramWork.loading, _api.disconnectInstagram);
  Future<void> cancelSignIn() => _ask(_api.cancelInstagramSignIn);
  Future<void> cancelUpload() => _ask(_api.cancelInstagramUpload);
  Future<void> open(InstagramPage page) =>
      _ask(() => _api.openInstagramPage(page, state.result?.url));

  /// [prepare] saves the edit, so that the newest version is rendered.
  Future<void> publish(
    String projectId,
    InstagramReel reel,
    ExportOptions options,
    Future<void> Function() prepare,
  ) {
    // Nothing of an earlier one may look like the result of this one.
    if (!state.busy) state = InstagramState(account: state.account);
    return _run(InstagramWork.publishing, () async {
      final clock = Timer.periodic(
        const Duration(milliseconds: 300),
        (_) => unawaited(_readProgress()),
      );
      ref.onDispose(clock.cancel);
      try {
        await prepare();
        final result = await _api.publishToInstagram(projectId, reel, options);
        if (!ref.mounted) return;
        state = state.copyWith(result: result);
        ref.invalidate(instagramPostProvider(projectId));
      } finally {
        clock.cancel();
        if (ref.mounted) state = state.copyWith(progress: () => null);
      }
    });
  }

  Future<void> _readProgress() async {
    try {
      final next = await _api.instagramProgress();
      if (ref.mounted && state.work == InstagramWork.publishing) {
        state = state.copyWith(progress: () => next);
      }
    } catch (_) {
      // Only the bar stands still; the upload reports its own errors.
    }
  }

  Future<void> _account(
    InstagramWork work,
    Future<InstagramAccount> Function() action,
  ) => _run(work, () async {
    final account = await action();
    if (ref.mounted) state = state.copyWith(account: account);
  });

  Future<void> _run(InstagramWork work, Future<void> Function() action) async {
    if (!ref.mounted || state.busy) return;
    state = state.copyWith(work: work, error: () => null);
    // Leaving Settings must not lose a sign-in that waits in the browser.
    final link = ref.keepAlive();
    try {
      await action();
    } catch (error) {
      await _fail(error);
    } finally {
      if (ref.mounted) state = state.copyWith(work: InstagramWork.none);
      link.close();
    }
  }

  Future<void> _ask(Future<void> Function() command) async {
    try {
      await command();
    } catch (error) {
      await _fail(error);
    }
  }

  Future<void> _fail(Object error) async {
    if (!ref.mounted) return;
    state = state.copyWith(
      error: () => errorText(error, 'Instagram is not available.'),
    );
    // The failure may have ended the connection.
    try {
      final account = await _api.instagramAccount();
      if (ref.mounted) state = state.copyWith(account: account);
    } catch (_) {
      // The first error is the one to show.
    }
  }
}
