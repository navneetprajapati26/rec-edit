import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/brand_logo.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/dialogs.dart';
import '../../../../generated/recorder.g.dart';
import '../../../youtube/presentation/widgets/youtube_time.dart';
import '../controllers/instagram_controller.dart';

/// In the Project panel: the publish button and a way to add a link, or the project's Reel. Then the
/// button is hidden, so that it is not published twice by mistake.
class InstagramCard extends ConsumerWidget {
  const InstagramCard(this.projectId, {required this.publish, super.key});
  final String projectId;

  /// Null while publishing is not possible.
  final VoidCallback? publish;

  Future<void> _change(BuildContext context, WidgetRef ref, String? url) async {
    try {
      await ref.read(instagramApiProvider).setInstagramPost(projectId, url);
      if (context.mounted) ref.invalidate(instagramPostProvider(projectId));
    } catch (error) {
      if (context.mounted) message(context, error);
    }
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final text = await askName(context, 'Paste the link of the Reel', '');
    if (text != null && context.mounted) {
      await _change(context, ref, text.trim());
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final answer = ref.watch(instagramPostProvider(projectId));
    if (!answer.hasValue && !answer.hasError) return const SizedBox.shrink();
    final post = answer.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (post == null) ...[
          FilledButton.icon(
            onPressed: publish,
            icon: const BrandLogo(Brand.instagram, size: 17, plain: true),
            label: const Text('Publish to Instagram'),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => _add(context, ref),
              child: const Text(
                'Already on Instagram? Add its link',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ),
        ] else
          _card(context, ref, post),
      ],
    );
  }

  Widget _card(BuildContext context, WidgetRef ref, InstagramPost post) {
    final colors = Theme.of(context).colorScheme;
    final url = post.url;
    final details = [
      if (post.publishedMs case final time?)
        'Published ${youTubeTime(context, time)}',
      if (post.username case final name?) '@$name',
    ].join(' · ');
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
                Icons.check_circle_rounded,
                size: 16,
                color: colors.legible(success),
              ),
              const SizedBox(width: 6),
              const Text(
                'Already on Instagram',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          if (url != null) ...[
            const SizedBox(height: 6),
            SelectableText(url, style: const TextStyle(fontSize: 12)),
          ],
          if (details.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              details,
              style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 6),
          Wrap(
            spacing: 4,
            children: [
              if (url == null)
                TextButton(
                  onPressed: () => _add(context, ref),
                  child: const Text('Add link'),
                )
              else ...[
                TextButton(
                  onPressed: () async {
                    try {
                      await ref
                          .read(instagramApiProvider)
                          .openInstagramPage(InstagramPage.post, url);
                    } catch (error) {
                      if (context.mounted) message(context, error);
                    }
                  },
                  child: const Text('Open'),
                ),
                TextButton(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: url));
                    if (context.mounted) message(context, 'Link copied');
                  },
                  child: const Text('Copy link'),
                ),
              ],
              PopupMenuButton<VoidCallback>(
                tooltip: 'More',
                icon: const Icon(Icons.more_horiz_rounded, size: 18),
                onSelected: (action) => action(),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: publish,
                    enabled: publish != null,
                    child: const Text('Publish again…'),
                  ),
                  PopupMenuItem(
                    value: () => _change(context, ref, null),
                    child: const Text('Forget it here (the Reel stays)'),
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
