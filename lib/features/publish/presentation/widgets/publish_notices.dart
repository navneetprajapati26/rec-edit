import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/brand_logo.dart';
import '../../../../generated/recorder.g.dart';
import '../../domain/publish_texts.dart';
import '../controllers/publish_controller.dart';

Brand brandOf(PublishPlatform platform) => switch (platform) {
  PublishPlatform.youTube => Brand.youTube,
  PublishPlatform.instagram => Brand.instagram,
  PublishPlatform.linkedIn => Brand.linkedIn,
};

/// Says above every screen that an upload is done, with its link, or why it failed. Each message
/// stays until the user closes it, because the user may be away.
class PublishNotices extends ConsumerWidget {
  const PublishNotices({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runs = [
      for (final run in ref.watch(publishProvider).values)
        if (!run.active && !run.seen) run,
    ];
    return Stack(
      children: [
        child,
        if (runs.isNotEmpty)
          Positioned(
            right: 16,
            bottom: 16,
            left: 16,
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final run in runs)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: _Notice(run, key: ValueKey(run.platform)),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Notice extends ConsumerStatefulWidget {
  const _Notice(this.run, {super.key});
  final PublishRun run;

  @override
  ConsumerState<_Notice> createState() => _NoticeState();
}

class _NoticeState extends ConsumerState<_Notice> {
  /// Above the navigator there is no place for the usual short messages.
  String? said;

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final colors = Theme.of(context).colorScheme;
    final failed = run.step == PublishStep.failed;
    final scheduled = run.video?.visibility == YouTubeVisibility.scheduled;
    final heading = failed
        ? '${run.platform.label}: upload failed'
        : scheduled
        ? 'Scheduled on YouTube'
        : 'Your video is on ${run.platform.label}';
    final notes = [
      if (run.video?.visibility == YouTubeVisibility.onlyMe)
        'Private: only you can see it.',
      if (!failed && run.url == null)
        '${run.platform.label} gave no link. Copy it there and add it in the Publish tab.',
      if (run.problem case final problem?)
        failed ? problem : 'The thumbnail was not set. $problem',
    ];
    return Semantics(
      liveRegion: true,
      container: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Material(
          elevation: 10,
          color: colors.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: cardRadius,
            side: BorderSide(
              color: colors
                  .legible(failed ? warn : success)
                  .withValues(alpha: .6),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    BrandLogo(brandOf(run.platform), size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        heading,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Icon(
                      failed
                          ? Icons.error_outline_rounded
                          : Icons.check_circle_rounded,
                      size: 18,
                      color: colors.legible(failed ? warn : success),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  run.projectName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                if (run.url case final url? when !failed) ...[
                  const SizedBox(height: 4),
                  Text(url, style: const TextStyle(fontSize: 12)),
                ],
                for (final note in [...notes, ?said]) ...[
                  const SizedBox(height: 4),
                  Text(note, style: const TextStyle(fontSize: 12)),
                ],
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 4,
                  children: [
                    if (run.url case final url? when !failed)
                      TextButton(
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: url));
                          if (mounted) setState(() => said = 'Link copied.');
                        },
                        child: const Text('Copy link'),
                      ),
                    TextButton(
                      onPressed: () => ref
                          .read(publishProvider.notifier)
                          .close(run.platform),
                      child: const Text('Close'),
                    ),
                    if (!failed)
                      FilledButton(
                        onPressed: () async {
                          final publish = ref.read(publishProvider.notifier);
                          try {
                            await publish.open(run);
                          } catch (_) {
                            if (mounted) {
                              setState(
                                () => said = 'The browser did not open.',
                              );
                            }
                          }
                        },
                        child: Text('Open ${run.platform.label}'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
