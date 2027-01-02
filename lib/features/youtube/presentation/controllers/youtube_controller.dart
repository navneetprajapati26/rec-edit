import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../generated/recorder.g.dart';
import '../../../editor/presentation/controllers/editor_controller.dart'
    show errorText;

final youTubeApiProvider = Provider<YouTubeApi>((ref) => YouTubeApi());

/// The video of a project on YouTube, or null.
final youTubeLinkProvider = FutureProvider.autoDispose
    .family<YouTubeLink?, String>(
      (ref, projectId) => ref.read(youTubeApiProvider).youTubeLink(projectId),
      retry: (_, _) => null,
    );

/// The connected channel, read again each time its page opens.
final youTubeChannelProvider = FutureProvider.autoDispose<YouTubeChannel>(
  (ref) => ref.read(youTubeApiProvider).youTubeChannel(),
  retry: (_, _) => null,
);

/// Whether home shows its YouTube button. It stays, unlike [youTubeProvider], which starts afresh
/// for every dialog.
final youTubeConnectedProvider = NotifierProvider<YouTubeConnected, bool>(
  YouTubeConnected.new,
);

class YouTubeConnected extends Notifier<bool> {
  @override
  bool build() {
    unawaited(Future.microtask(_ask));
    return false;
  }

  Future<void> _ask() async {
    try {
      final account = await ref.read(youTubeApiProvider).youTubeAccount();
      if (ref.mounted) state = account.connected;
    } catch (_) {
      // Settings → YouTube shows what is wrong.
    }
  }

  void set(bool connected) => state = connected;
}

/// Shared by Settings, the YouTube page and the Publish tab. It lives while one of them is shown or
/// something runs.
final youTubeProvider =
    NotifierProvider.autoDispose<YouTubeNotifier, YouTubeState>(
      YouTubeNotifier.new,
    );

enum YouTubeWork { none, loading, signingIn, uploading, thumbnail }

@immutable
class YouTubeState {
  const YouTubeState({
    this.work = YouTubeWork.none,
    this.account,
    this.progress,
    this.result,
    this.thumbnailSent = false,
    this.error,
  });

  final YouTubeWork work;

  /// Null until the first answer.
  final YouTubeAccount? account;
  final YouTubeProgress? progress;
  final YouTubeUpload? result;
  final bool thumbnailSent;
  final String? error;

  bool get busy => work != YouTubeWork.none;

  YouTubeState copyWith({
    YouTubeWork? work,
    YouTubeAccount? account,
    ValueGetter<YouTubeProgress?>? progress,
    YouTubeUpload? result,
    bool? thumbnailSent,
    ValueGetter<String?>? error,
  }) => YouTubeState(
    work: work ?? this.work,
    account: account ?? this.account,
    progress: progress == null ? this.progress : progress(),
    result: result ?? this.result,
    thumbnailSent: thumbnailSent ?? this.thumbnailSent,
    error: error == null ? this.error : error(),
  );
}

class YouTubeNotifier extends Notifier<YouTubeState> {
  late YouTubeApi _api;

  @override
  YouTubeState build() {
    _api = ref.read(youTubeApiProvider);
    unawaited(Future.microtask(load));
    return const YouTubeState();
  }

  Future<void> load() => _account(YouTubeWork.loading, _api.youTubeAccount);
  Future<void> chooseClient() =>
      _account(YouTubeWork.loading, _api.chooseYouTubeClient);
  Future<void> connect() =>
      _account(YouTubeWork.signingIn, _api.connectYouTube);
  Future<void> disconnect() =>
      _account(YouTubeWork.loading, _api.disconnectYouTube);
  Future<void> cancelSignIn() => _ask(_api.cancelYouTubeSignIn);
  Future<void> cancelUpload() => _ask(_api.cancelYouTubeUpload);
  Future<void> open(YouTubePage page) =>
      _ask(() => _api.openYouTubePage(page, state.result?.videoId));

  /// [prepare] saves the edit, so that the newest version is rendered.
  Future<void> upload(
    String projectId,
    YouTubeVideo video,
    ExportOptions options,
    Future<void> Function() prepare,
  ) {
    // Nothing of an earlier one may look like the result of this one.
    if (!state.busy) state = YouTubeState(account: state.account);
    return _run(YouTubeWork.uploading, () async {
      final clock = Timer.periodic(
        const Duration(milliseconds: 300),
        (_) => unawaited(_readProgress()),
      );
      ref.onDispose(clock.cancel);
      try {
        await prepare();
        final result = await _api.uploadToYouTube(projectId, video, options);
        if (!ref.mounted) return;
        state = state.copyWith(result: result);
        ref.invalidate(youTubeLinkProvider(projectId));
        ref.invalidate(youTubeChannelProvider);
      } finally {
        clock.cancel();
        if (ref.mounted) state = state.copyWith(progress: () => null);
      }
    });
  }

  Future<void> sendThumbnail(String projectId, String videoId) =>
      _run(YouTubeWork.thumbnail, () async {
        final sent = await _api.sendYouTubeThumbnail(projectId, videoId);
        if (!ref.mounted) return;
        state = state.copyWith(thumbnailSent: sent);
        ref.invalidate(youTubeLinkProvider(projectId));
      });

  Future<void> _readProgress() async {
    try {
      final next = await _api.youTubeProgress();
      if (ref.mounted && state.work == YouTubeWork.uploading) {
        state = state.copyWith(progress: () => next);
      }
    } catch (_) {
      // Only the bar stands still; the upload reports its own errors.
    }
  }

  Future<void> _account(
    YouTubeWork work,
    Future<YouTubeAccount> Function() action,
  ) => _run(work, () async {
    final account = await action();
    if (ref.mounted) _show(account);
  });

  void _show(YouTubeAccount account) {
    state = state.copyWith(account: account);
    ref.read(youTubeConnectedProvider.notifier).set(account.connected);
  }

  Future<void> _run(YouTubeWork work, Future<void> Function() action) async {
    if (!ref.mounted || state.busy) return;
    state = state.copyWith(work: work, error: () => null);
    // Leaving Settings must not lose a sign-in that waits in the browser.
    final link = ref.keepAlive();
    try {
      await action();
    } catch (error) {
      await _fail(error);
    } finally {
      if (ref.mounted) state = state.copyWith(work: YouTubeWork.none);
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
      error: () => errorText(error, 'YouTube is not available.'),
    );
    // The failure may have ended the connection.
    try {
      final account = await _api.youTubeAccount();
      if (ref.mounted) _show(account);
    } catch (_) {
      // The first error is the one to show.
    }
  }
}
