import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../generated/recorder.g.dart';
import '../../../editor/presentation/controllers/editor_controller.dart'
    show errorText;

final linkedInApiProvider = Provider<LinkedInApi>((ref) => LinkedInApi());

/// The post of a project, or null.
final linkedInPostProvider = FutureProvider.autoDispose
    .family<LinkedInPost?, String>(
      (ref, projectId) => ref.read(linkedInApiProvider).linkedInPost(projectId),
      retry: (_, _) => null,
    );

/// Shared by Settings and the Publish tab. It lives while one of them is shown or something runs.
final linkedInProvider =
    NotifierProvider.autoDispose<LinkedInNotifier, LinkedInState>(
      LinkedInNotifier.new,
    );

enum LinkedInWork { none, loading, signingIn, publishing }

@immutable
class LinkedInState {
  const LinkedInState({
    this.work = LinkedInWork.none,
    this.account,
    this.progress,
    this.result,
    this.error,
  });

  final LinkedInWork work;

  /// Null until the first answer.
  final LinkedInAccount? account;
  final LinkedInProgress? progress;
  final LinkedInPost? result;
  final String? error;

  bool get busy => work != LinkedInWork.none;

  LinkedInState copyWith({
    LinkedInWork? work,
    LinkedInAccount? account,
    ValueGetter<LinkedInProgress?>? progress,
    LinkedInPost? result,
    ValueGetter<String?>? error,
  }) => LinkedInState(
    work: work ?? this.work,
    account: account ?? this.account,
    progress: progress == null ? this.progress : progress(),
    result: result ?? this.result,
    error: error == null ? this.error : error(),
  );
}

class LinkedInNotifier extends Notifier<LinkedInState> {
  late LinkedInApi _api;

  @override
  LinkedInState build() {
    _api = ref.read(linkedInApiProvider);
    unawaited(Future.microtask(load));
    return const LinkedInState();
  }

  Future<void> load() => _account(LinkedInWork.loading, _api.linkedInAccount);
  Future<void> enterApp() =>
      _account(LinkedInWork.loading, _api.enterLinkedInApp);
  Future<void> connect() =>
      _account(LinkedInWork.signingIn, _api.connectLinkedIn);
  Future<void> disconnect() =>
      _account(LinkedInWork.loading, _api.disconnectLinkedIn);
  Future<void> cancelSignIn() => _ask(_api.cancelLinkedInSignIn);
  Future<void> cancelUpload() => _ask(_api.cancelLinkedInUpload);
  Future<void> open(LinkedInPage page) =>
      _ask(() => _api.openLinkedInPage(page, state.result?.url));

  /// [prepare] saves the edit, so that the newest version is rendered.
  Future<void> publish(
    String projectId,
    LinkedInDraft draft,
    ExportOptions options,
    Future<void> Function() prepare,
  ) {
    // Nothing of an earlier one may look like the result of this one.
    if (!state.busy) state = LinkedInState(account: state.account);
    return _run(LinkedInWork.publishing, () async {
      final clock = Timer.periodic(
        const Duration(milliseconds: 300),
        (_) => unawaited(_readProgress()),
      );
      ref.onDispose(clock.cancel);
      try {
        await prepare();
        final result = await _api.postToLinkedIn(projectId, draft, options);
        if (!ref.mounted) return;
        state = state.copyWith(result: result);
        ref.invalidate(linkedInPostProvider(projectId));
      } finally {
        clock.cancel();
        if (ref.mounted) state = state.copyWith(progress: () => null);
      }
    });
  }

  Future<void> _readProgress() async {
    try {
      final next = await _api.linkedInProgress();
      if (ref.mounted && state.work == LinkedInWork.publishing) {
        state = state.copyWith(progress: () => next);
      }
    } catch (_) {
      // Only the bar stands still; the upload reports its own errors.
    }
  }

  Future<void> _account(
    LinkedInWork work,
    Future<LinkedInAccount> Function() action,
  ) => _run(work, () async {
    final account = await action();
    if (ref.mounted) state = state.copyWith(account: account);
  });

  Future<void> _run(LinkedInWork work, Future<void> Function() action) async {
    if (!ref.mounted || state.busy) return;
    state = state.copyWith(work: work, error: () => null);
    // Leaving Settings must not lose a sign-in that waits in the browser.
    final link = ref.keepAlive();
    try {
      await action();
    } catch (error) {
      await _fail(error);
    } finally {
      if (ref.mounted) state = state.copyWith(work: LinkedInWork.none);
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
      error: () => errorText(error, 'LinkedIn is not available.'),
    );
    // The failure may have ended the connection.
    try {
      final account = await _api.linkedInAccount();
      if (ref.mounted) state = state.copyWith(account: account);
    } catch (_) {
      // The first error is the one to show.
    }
  }
}
