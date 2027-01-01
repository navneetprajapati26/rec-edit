import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/brand_logo.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/dialogs.dart';
import '../../../../generated/recorder.g.dart';
import '../../domain/youtube_rules.dart';
import '../controllers/youtube_controller.dart';
import 'youtube_time.dart';

/// In the Project panel: the upload button and the project's video on YouTube, or a way to add its
/// link. A project with a video hides the button, so that it is not uploaded twice by mistake.
class YouTubeLinkCard extends ConsumerWidget {
  const YouTubeLinkCard(this.projectId, {required this.upload, super.key});
  final String projectId;

  /// Null while uploading is not possible.
  final VoidCallback? upload;

  Future<void> _change(
    BuildContext context,
    WidgetRef ref,
    String? videoId,
  ) async {
    try {
      await ref.read(youTubeApiProvider).setYouTubeLink(projectId, videoId);
      if (context.mounted) ref.invalidate(youTubeLinkProvider(projectId));
    } catch (error) {
      if (context.mounted) message(context, error);
    }
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final text = await askName(context, 'Paste the link of the video', '');
    if (text == null || !context.mounted) return;
    final id = youTubeVideoId(text);
    if (id == null) {
      message(context, 'This is not a link to a YouTube video.');
      return;
    }
    await _change(context, ref, id);
    if (!context.mounted) return;
    // Tells whether the video is scheduled. Without this the link still works.
    try {
      await ref.read(youTubeApiProvider).youTubeChannel();
      if (context.mounted) ref.invalidate(youTubeLinkProvider(projectId));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final answer = ref.watch(youTubeLinkProvider(projectId));
    if (!answer.hasValue && !answer.hasError) return const SizedBox.shrink();
    final link = answer.value;
    final publishAt = link?.publishAtMs;
    final waiting =
        publishAt != null && publishAt > DateTime.now().millisecondsSinceEpoch;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (link == null) ...[
          FilledButton.icon(
            onPressed: upload,
            icon: const BrandLogo(Brand.youTube, size: 17, plain: true),
            label: const Text('Upload to YouTube'),
          ),
          const SizedBox(height: 8),
        ],
        _card(context, ref, link, waiting),
      ],
    );
  }

  Widget _card(
    BuildContext context,
    WidgetRef ref,
    YouTubeLink? link,
    bool waiting,
  ) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 11, color: colors.onSurfaceVariant);
    if (link == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: () => _add(context, ref),
          child: const Text(
            'Already on YouTube? Add its link',
            style: TextStyle(fontSize: 12),
          ),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: radius,
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                waiting ? Icons.schedule_rounded : Icons.check_circle_rounded,
                size: 16,
                color: colors.legible(waiting ? warn : success),
              ),
              const SizedBox(width: 6),
              Text(
                waiting ? 'Scheduled on YouTube' : 'Already on YouTube',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(
            youTubeUrl(link.videoId),
            style: const TextStyle(fontSize: 12),
          ),
          if (link.uploadedMs case final uploaded?) ...[
            const SizedBox(height: 4),
            Text(
              [
                'Uploaded ${youTubeTime(context, uploaded)}',
                ?link.channel,
              ].join(' · '),
              style: muted,
            ),
          ],
          if (link.publishAtMs case final time?)
            Text(
              '${waiting ? 'Public from' : 'Was scheduled for'} '
              '${youTubeTime(context, time)}',
              style: waiting ? const TextStyle(fontSize: 12) : muted,
            )
          else if (link.visibility case final visibility?)
            Text(
              'Last known: ${youTubeVisibilities[visibility]}',
              style: muted,
            ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 4,
            children: [
              if (waiting)
                TextButton(
                  onPressed: () => changePublishTime(
                    context,
                    ref,
                    link.videoId,
                    link.publishAtMs!,
                  ),
                  child: const Text('Change time'),
                ),
              TextButton(
                onPressed: () async {
                  try {
                    await ref
                        .read(youTubeApiProvider)
                        .openYouTubePage(YouTubePage.video, link.videoId);
                  } catch (error) {
                    if (context.mounted) message(context, error);
                  }
                },
                child: const Text('Open'),
              ),
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: youTubeUrl(link.videoId)),
                  );
                  if (context.mounted) message(context, 'Link copied');
                },
                child: const Text('Copy link'),
              ),
              PopupMenuButton<VoidCallback>(
                tooltip: 'More',
                icon: const Icon(Icons.more_horiz_rounded, size: 18),
                onSelected: (action) => action(),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: upload,
                    enabled: upload != null,
                    child: const Text('Upload again…'),
                  ),
                  PopupMenuItem(
                    value: () => _change(context, ref, null),
                    child: const Text('Remove link (the video stays)'),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
