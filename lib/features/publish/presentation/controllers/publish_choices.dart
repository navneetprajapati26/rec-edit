import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../generated/recorder.g.dart';
import '../../../editor/domain/edit_model.dart';
import '../../../editor/presentation/controllers/editor_controller.dart';
import '../../../instagram/domain/instagram_rules.dart';
import '../../../linkedin/domain/linkedin_rules.dart';
import '../../../youtube/domain/youtube_rules.dart';
import '../../domain/publish_texts.dart';
import 'publish_controller.dart';

/// What the user chose in the Publish tab of a project. Kept until the app closes, so that looking at
/// another tab loses nothing.
final publishChoicesProvider =
    NotifierProvider.family<PublishChoicesNotifier, PublishChoices, String>(
      (_) => PublishChoicesNotifier(),
    );

class PublishChoicesNotifier extends Notifier<PublishChoices> {
  @override
  PublishChoices build() {
    final now = DateTime.now();
    return PublishChoices(
      // Tomorrow evening, until the user chooses.
      publishAt: DateTime(now.year, now.month, now.day + 1, 18),
    );
  }

  void change(PublishChoices Function(PublishChoices) next) =>
      state = next(state);

  void tick(PublishPlatform platform, bool on) => state = state.copyWith(
    ticks: {
      for (final other in state.ticks)
        if (other != platform) other,
      if (on) platform,
    },
  );
}

@immutable
class PublishChoices {
  const PublishChoices({
    required this.publishAt,
    this.ticks = const {},
    this.visibility = YouTubeVisibility.onlyMe,
    this.madeForKids = false,
    this.coverMs = 0,
    this.audience = LinkedInAudience.anyone,
  });

  /// Where the video should go. Empty until the user chooses, so that one click never sends it to a
  /// platform that nobody picked.
  final Set<PublishPlatform> ticks;

  /// Nobody else sees the video until the user decides otherwise.
  final YouTubeVisibility visibility;
  final DateTime publishAt;
  final bool madeForKids;
  final int coverMs;
  final LinkedInAudience audience;

  DateTime? get scheduled =>
      visibility == YouTubeVisibility.scheduled ? publishAt : null;

  PublishChoices copyWith({
    Set<PublishPlatform>? ticks,
    YouTubeVisibility? visibility,
    DateTime? publishAt,
    bool? madeForKids,
    int? coverMs,
    LinkedInAudience? audience,
  }) => PublishChoices(
    ticks: ticks ?? this.ticks,
    visibility: visibility ?? this.visibility,
    publishAt: publishAt ?? this.publishAt,
    madeForKids: madeForKids ?? this.madeForKids,
    coverMs: coverMs ?? this.coverMs,
    audience: audience ?? this.audience,
  );
}

/// One platform's upload of the open project: its texts, its movie and what stands in the way.
class PublishPlan {
  PublishPlan(this.platform, this.editor, this.choices)
    : texts = PublishTexts(editor.project);

  final PublishPlatform platform;
  final EditorController editor;
  final PublishChoices choices;
  final PublishTexts texts;

  int get _length => math.max(1, editor.duration);

  /// The whole video with sound, as chosen in the export dialog but within the platform's limits.
  /// Null when the platform does not take its shape.
  late final Json? movie = _movie();

  Json? _movie() {
    final chosen = editor.exportConfig;
    final num width = editor.layout['width'], height = editor.layout['height'];
    final int side = chosen['height'], fps = chosen['fps'];
    final (size, rate, mbps) = switch (platform) {
      PublishPlatform.youTube => (side as int?, fps, chosen['mbps'] as int),
      PublishPlatform.instagram => (
        instagramHeight(width, height, side),
        fps.clamp(24, 60),
        instagramMbps(chosen['mbps'], _length),
      ),
      PublishPlatform.linkedIn => (
        linkedInHeight(width, height, side),
        fps.clamp(10, 60),
        linkedInMbps(chosen['mbps'], _length),
      ),
    };
    if (size == null) return null;
    return {
      ...chosen,
      'codec': 'H.264',
      'selected': false,
      'omitAudio': false,
      'height': size,
      'fps': rate,
      'mbps': mbps,
    };
  }

  /// Why it cannot be uploaded now. Checked before the movie is made, which can take minutes.
  String? get problem {
    if (editor.duration == 0) return 'Add a clip to the timeline first.';
    if (movie == null) {
      return '${platform.label} does not take this shape. Choose another aspect ratio.';
    }
    return switch (platform) {
      PublishPlatform.youTube => youTubeProblem(
        texts.youTubeTitle.trim(),
        texts.youTubeAbout,
        texts.youTubeTags,
        publishAt: choices.scheduled,
      ),
      PublishPlatform.instagram => instagramProblem(
        texts.caption.trim(),
        durationMs: editor.duration,
      ),
      PublishPlatform.linkedIn =>
        texts.linkedInTitle.trim().length > maxLinkedInTitle
            ? 'The title has ${texts.linkedInTitle.trim().length} characters. LinkedIn allows $maxLinkedInTitle.'
            : linkedInProblem(
                texts.linkedInPost.trim(),
                durationMs: editor.duration,
              ),
    };
  }

  /// Within the video, also after it became shorter.
  int get coverMs => choices.coverMs.clamp(0, math.max(0, _length - 100));

  /// Only while there is no [problem].
  PublishJob get job {
    final settings = movie!;
    final options = ExportOptions(
      height: settings['height'],
      fps: settings['fps'],
      hevc: false,
      mbps: settings['mbps'],
      targetLufs: (settings['targetLufs'] as num?)?.toDouble(),
    );
    return switch (platform) {
      PublishPlatform.youTube => YouTubeJob(
        YouTubeVideo(
          title: texts.youTubeTitle.trim(),
          about: texts.youTubeAbout,
          tags: texts.youTubeTags,
          visibility: choices.visibility,
          publishAtMs: choices.scheduled?.millisecondsSinceEpoch,
          madeForKids: choices.madeForKids,
        ),
        options,
      ),
      PublishPlatform.instagram => InstagramJob(
        InstagramReel(caption: texts.caption.trim(), coverMs: coverMs),
        options,
      ),
      PublishPlatform.linkedIn => LinkedInJob(
        LinkedInDraft(
          title: texts.linkedInTitle.trim(),
          text: texts.linkedInPost.trim(),
          audience: choices.audience,
        ),
        options,
      ),
    };
  }
}
