import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../generated/recorder.g.dart';
import '../../../editor/presentation/controllers/editor_controller.dart'
    show errorText;
import '../../../instagram/presentation/controllers/instagram_controller.dart';
import '../../../linkedin/presentation/controllers/linkedin_controller.dart';
import '../../../youtube/domain/youtube_rules.dart';
import '../../../youtube/presentation/controllers/youtube_controller.dart';
import '../../domain/publish_texts.dart';

/// The last upload to each platform, from any project. It outlives the editor, so an upload goes on
/// while the user works on something else.
final publishProvider =
    NotifierProvider<PublishNotifier, Map<PublishPlatform, PublishRun>>(
      PublishNotifier.new,
    );

enum PublishStep {
  waiting,
  rendering,
  sending,
  processing,
  publishing,
  done,
  failed,
}

/// What one platform gets.
sealed class PublishJob {
  const PublishJob(this.options);
  final ExportOptions options;
}

class YouTubeJob extends PublishJob {
  const YouTubeJob(this.video, super.options);
  final YouTubeVideo video;
}

class InstagramJob extends PublishJob {
  const InstagramJob(this.reel, super.options);
  final InstagramReel reel;
}

class LinkedInJob extends PublishJob {
  const LinkedInJob(this.draft, super.options);
  final LinkedInDraft draft;
}

@immutable
class PublishRun {
  const PublishRun({
    required this.platform,
    required this.projectId,
    required this.projectName,
    this.step = PublishStep.waiting,
    this.fraction = 0,
    this.cancelling = false,
    this.url,
    this.video,
    this.problem,
    this.seen = false,
  });

  final PublishPlatform platform;
  final String projectId, projectName;
  final PublishStep step;
  final double fraction;
  final bool cancelling;

  /// Null when the platform gave no link.
  final String? url;

  /// What YouTube saved.
  final YouTubeUpload? video;

  /// Why it failed, or what is missing although it is done.
  final String? problem;

  /// The user closed its message.
  final bool seen;

  bool get active => step != PublishStep.done && step != PublishStep.failed;

  /// From `publishing` on the platform decides.
  bool get canCancel => active && !cancelling && step != PublishStep.publishing;

  PublishRun copyWith({
    PublishStep? step,
    double? fraction,
    bool? cancelling,
    String? url,
    YouTubeUpload? video,
    String? problem,
    bool? seen,
  }) => PublishRun(
    platform: platform,
    projectId: projectId,
    projectName: projectName,
    step: step ?? this.step,
    fraction: fraction ?? this.fraction,
    cancelling: cancelling ?? this.cancelling,
    url: url ?? this.url,
    video: video ?? this.video,
    problem: problem ?? this.problem,
    seen: seen ?? this.seen,
  );
}

class PublishNotifier extends Notifier<Map<PublishPlatform, PublishRun>> {
  @override
  Map<PublishPlatform, PublishRun> build() => const {};

  /// Starts every job at once. None waits for another, and a failure stops only its own.
  /// [save] runs once, so that all platforms get the same, newest edit.
  Future<void> start(
    String projectId,
    String projectName,
    List<PublishJob> jobs,
    Future<void> Function() save,
  ) async {
    final free = [
      for (final job in jobs)
        if (state[_platform(job)]?.active != true) job,
    ];
    if (free.isEmpty) return;
    for (final job in free) {
      _put(
        PublishRun(
          platform: _platform(job),
          projectId: projectId,
          projectName: projectName,
        ),
      );
    }
    final saved = save();
    await Future.wait([for (final job in free) _run(projectId, job, saved)]);
  }

  static PublishPlatform _platform(PublishJob job) => switch (job) {
    YouTubeJob() => PublishPlatform.youTube,
    InstagramJob() => PublishPlatform.instagram,
    LinkedInJob() => PublishPlatform.linkedIn,
  };

  Future<void> cancel(PublishPlatform platform) async {
    final run = state[platform];
    if (run == null || !run.canCancel) return;
    _put(run.copyWith(cancelling: true));
    await switch (platform) {
      PublishPlatform.youTube =>
        ref.read(youTubeProvider.notifier).cancelUpload(),
      PublishPlatform.instagram =>
        ref.read(instagramProvider.notifier).cancelUpload(),
      PublishPlatform.linkedIn =>
        ref.read(linkedInProvider.notifier).cancelUpload(),
    };
  }

  /// Closes the message about a finished upload.
  void close(PublishPlatform platform) {
    final run = state[platform];
    if (run != null && !run.active) _put(run.copyWith(seen: true));
  }

  /// Opens the finished upload, or the platform when it gave no link.
  Future<void> open(PublishRun run) => switch (run.platform) {
    PublishPlatform.youTube =>
      ref
          .read(youTubeApiProvider)
          .openYouTubePage(YouTubePage.video, run.video?.videoId),
    PublishPlatform.instagram =>
      ref
          .read(instagramApiProvider)
          .openInstagramPage(InstagramPage.post, run.url),
    PublishPlatform.linkedIn =>
      ref
          .read(linkedInApiProvider)
          .openLinkedInPage(LinkedInPage.post, run.url),
  };

  void _put(PublishRun run) => state = {...state, run.platform: run};

  void _change(
    PublishPlatform platform,
    PublishRun Function(PublishRun) change,
  ) {
    if (!ref.mounted) return;
    if (state[platform] case final run?) _put(change(run));
  }

  void _progress(PublishPlatform platform, PublishStep step, double fraction) =>
      _change(
        platform,
        (run) => run.copyWith(
          step: step,
          fraction: math.min(1, math.max(0, fraction)),
        ),
      );

  /// [done] is null when the upload was cancelled.
  void _finish(
    PublishPlatform platform,
    String? error,
    PublishRun Function(PublishRun)? done,
  ) {
    if (!ref.mounted) return;
    if (error == null && done == null) {
      state = {...state}..remove(platform);
      return;
    }
    _change(
      platform,
      (run) => error != null
          ? run.copyWith(
              step: PublishStep.failed,
              problem: error,
              cancelling: false,
            )
          : done!(run).copyWith(step: PublishStep.done, cancelling: false),
    );
  }

  Future<void> _run(
    String projectId,
    PublishJob job,
    Future<void> saved,
  ) async {
    final platform = _platform(job);
    // Listening also keeps the platform's state alive until the result was read.
    final ProviderSubscription<Object?> link;
    Future<void> ready() => saved;
    switch (job) {
      case YouTubeJob():
        link = ref.listen<YouTubeState>(youTubeProvider, (_, next) {
          if (next.progress case final now?) {
            _progress(platform, switch (now.stage) {
              YouTubeStage.rendering => PublishStep.rendering,
              YouTubeStage.uploading => PublishStep.sending,
              _ => PublishStep.waiting,
            }, now.fraction);
          }
        });
      case InstagramJob():
        link = ref.listen<InstagramState>(instagramProvider, (_, next) {
          if (next.progress case final now?) {
            _progress(platform, switch (now.stage) {
              InstagramStage.rendering => PublishStep.rendering,
              InstagramStage.uploading => PublishStep.sending,
              InstagramStage.processing => PublishStep.processing,
              InstagramStage.publishing => PublishStep.publishing,
              _ => PublishStep.waiting,
            }, now.fraction);
          }
        });
      case LinkedInJob():
        link = ref.listen<LinkedInState>(linkedInProvider, (_, next) {
          if (next.progress case final now?) {
            _progress(platform, switch (now.stage) {
              LinkedInStage.rendering => PublishStep.rendering,
              LinkedInStage.uploading => PublishStep.sending,
              LinkedInStage.processing => PublishStep.processing,
              LinkedInStage.publishing => PublishStep.publishing,
              _ => PublishStep.waiting,
            }, now.fraction);
          }
        });
    }
    try {
      final busy = switch (platform) {
        PublishPlatform.youTube => ref.read(youTubeProvider).busy,
        PublishPlatform.instagram => ref.read(instagramProvider).busy,
        PublishPlatform.linkedIn => ref.read(linkedInProvider).busy,
      };
      if (busy) {
        saved.ignore();
        _finish(
          platform,
          '${platform.label} is busy with something else. Try again in a moment.',
          null,
        );
        return;
      }
      switch (job) {
        case YouTubeJob(:final video, :final options):
          await ref
              .read(youTubeProvider.notifier)
              .upload(projectId, video, options, ready);
          if (!ref.mounted) return;
          final after = ref.read(youTubeProvider);
          final result = after.result;
          _finish(
            platform,
            after.error,
            result == null
                ? null
                : (run) => run.copyWith(
                    url: youTubeUrl(result.videoId),
                    video: result,
                    problem: result.thumbnailProblem,
                  ),
          );
        case InstagramJob(:final reel, :final options):
          await ref
              .read(instagramProvider.notifier)
              .publish(projectId, reel, options, ready);
          if (!ref.mounted) return;
          final after = ref.read(instagramProvider);
          final result = after.result;
          _finish(
            platform,
            after.error,
            result == null ? null : (run) => run.copyWith(url: result.url),
          );
        case LinkedInJob(:final draft, :final options):
          await ref
              .read(linkedInProvider.notifier)
              .publish(projectId, draft, options, ready);
          if (!ref.mounted) return;
          final after = ref.read(linkedInProvider);
          final result = after.result;
          _finish(
            platform,
            after.error,
            result == null
                ? null
                : (run) => run.copyWith(
                    url: result.url,
                    problem: result.thumbnailProblem,
                  ),
          );
      }
    } catch (error) {
      _finish(platform, errorText(error, 'The upload did not work.'), null);
    } finally {
      link.close();
    }
  }
}
