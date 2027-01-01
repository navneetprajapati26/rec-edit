import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/dialogs.dart';
import '../../../../generated/recorder.g.dart';
import '../../../editor/presentation/controllers/editor_controller.dart'
    show errorText;
import '../../domain/youtube_rules.dart';
import '../controllers/youtube_controller.dart';
import '../widgets/youtube_time.dart';

/// Home → YouTube: the connected channel, what is scheduled and the newest uploads.
class YouTubeScreen extends ConsumerWidget {
  const YouTubeScreen({
    required this.projects,
    required this.onEdit,
    super.key,
  });

  /// The projects that can be opened.
  final Set<String> projects;
  final ValueChanged<String> onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(youTubeProvider);
    final youTube = ref.read(youTubeProvider.notifier);
    final account = state.account;
    final muted = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );

    // It stays while the connection is checked again. Otherwise an error would read the channel anew,
    // and that could fail again, without end.
    if (account?.connected == true &&
        account!.canRead &&
        state.work != YouTubeWork.signingIn) {
      return _Channel(projects, onEdit);
    }
    return ListView(
      children: [
        ModernCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (state.work == YouTubeWork.signingIn) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 12),
                const Text(
                  'Choose your account in the browser and tick everything '
                  'that RECedit asks for. Then come back here.',
                ),
                const SizedBox(height: 14),
                OutlinedButton(
                  onPressed: youTube.cancelSignIn,
                  child: const Text('Cancel'),
                ),
              ] else if (account == null || state.busy)
                const LinearProgressIndicator()
              else ...[
                Text(
                  account.connected
                      ? 'Allow RECedit to show your channel'
                      : 'YouTube is not connected',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  account.connected
                      ? 'Your connection can only upload. Connect once more, so '
                            'that RECedit may also read your channel and your '
                            'videos.'
                      : 'Connect your channel to see it here.',
                  style: muted,
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: account.hasClient ? youTube.connect : null,
                  child: Text(
                    account.connected ? 'Connect again' : 'Connect YouTube',
                  ),
                ),
              ],
              if (state.error case final text?) ...[
                const SizedBox(height: 12),
                SelectableText(
                  text,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.legible(warn),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Channel extends ConsumerWidget {
  const _Channel(this.projects, this.onEdit);
  final Set<String> projects;
  final ValueChanged<String> onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The failure may have ended the connection.
    ref.listen(youTubeChannelProvider, (_, next) {
      if (next.hasError && !next.isLoading) {
        ref.read(youTubeProvider.notifier).load();
      }
    });
    final answer = ref.watch(youTubeChannelProvider);
    final colors = Theme.of(context).colorScheme;
    void refresh() => ref.invalidate(youTubeChannelProvider);

    if (answer.hasError && !answer.isLoading) {
      return ListView(
        children: [
          ModernCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  errorText(answer.error!, 'YouTube is not available.'),
                  style: TextStyle(color: colors.legible(warn)),
                ),
                const SizedBox(height: 14),
                OutlinedButton(
                  onPressed: refresh,
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        ],
      );
    }
    final channel = answer.value;
    if (channel == null) {
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(),
      );
    }

    final scheduled =
        channel.videos
            .where((video) => video.visibility == YouTubeVisibility.scheduled)
            .toList()
          ..sort((a, b) => (a.publishAtMs ?? 0).compareTo(b.publishAtMs ?? 0));
    final others = channel.videos
        .where((video) => video.visibility != YouTubeVisibility.scheduled)
        .toList();
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 8),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );
    Widget nothing(String text) =>
        Text(text, style: TextStyle(color: colors.onSurfaceVariant));

    return ListView(
      children: [
        _ChannelCard(channel, refresh: answer.isLoading ? null : refresh),
        heading('Scheduled'),
        if (scheduled.isEmpty)
          nothing('No video is waiting to be published.')
        else
          _Videos(scheduled, projects, onEdit),
        heading('Latest uploads'),
        if (others.isEmpty)
          nothing('No videos yet.')
        else
          _Videos(others, projects, onEdit),
        if (channel.videos.length == 50) ...[
          const SizedBox(height: 10),
          nothing('Only the 50 newest uploads are shown.'),
        ],
      ],
    );
  }
}

Future<void> _open(
  BuildContext context,
  WidgetRef ref,
  YouTubePage page,
  String id,
) async {
  try {
    await ref.read(youTubeApiProvider).openYouTubePage(page, id);
  } catch (error) {
    if (context.mounted) message(context, error);
  }
}

class _ChannelCard extends ConsumerWidget {
  const _ChannelCard(this.channel, {required this.refresh});
  final YouTubeChannel channel;
  final VoidCallback? refresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final words = MaterialLocalizations.of(context);
    final url = youTubeChannelUrl(channel.id);
    Widget number(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        Text(
          label,
          style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
        ),
      ],
    );

    return ModernCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  [channel.title, ?channel.handle].join(' · '),
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Refresh',
                onPressed: refresh,
                icon: const Icon(Icons.refresh_rounded, size: 18),
              ),
            ],
          ),
          SelectableText(
            url,
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 36,
            runSpacing: 12,
            children: [
              number('Subscribers', switch (channel.subscribers) {
                final count? => words.formatDecimal(count),
                null => 'Hidden',
              }),
              number('Views', words.formatDecimal(channel.views)),
              number('Public videos', words.formatDecimal(channel.videoCount)),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: () =>
                    _open(context, ref, YouTubePage.channel, channel.id),
                child: const Text('Open channel'),
              ),
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: url));
                  if (context.mounted) message(context, 'Link copied');
                },
                child: const Text('Copy link'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Videos extends ConsumerWidget {
  const _Videos(this.videos, this.projects, this.onEdit);
  final List<YouTubeChannelVideo> videos;
  final Set<String> projects;
  final ValueChanged<String> onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = MaterialLocalizations.of(context);
    String about(YouTubeChannelVideo video) {
      if (video.publishAtMs case final time?) {
        return 'Public from ${youTubeTime(context, time)}';
      }
      return [
        ?youTubeVisibilities[video.visibility]?.split(' · ').first,
        if (video.publishedMs case final time?) youTubeTime(context, time),
        '${words.formatDecimal(video.views)} '
            '${video.views == 1 ? 'view' : 'views'}',
      ].join(' · ');
    }

    return ModernCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            for (final video in videos)
              ListTile(
                dense: true,
                title: Text(
                  video.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: _details(context, ref, video, about(video)),
                trailing: const Icon(Icons.open_in_new_rounded, size: 16),
                onTap: () =>
                    _open(context, ref, YouTubePage.video, video.videoId),
              ),
          ],
        ),
      ),
    );
  }

  Widget _details(
    BuildContext context,
    WidgetRef ref,
    YouTubeChannelVideo video,
    String about,
  ) {
    final project = video.projectIds.where(projects.contains).firstOrNull;
    final time = video.publishAtMs;
    if (project == null && time == null) return Text(about);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(about),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (project != null)
              OutlinedButton(
                onPressed: () => onEdit(project),
                child: const Text('Edit project'),
              ),
            if (time != null)
              OutlinedButton(
                onPressed: () =>
                    changePublishTime(context, ref, video.videoId, time),
                child: const Text('Change time'),
              ),
          ],
        ),
      ],
    );
  }
}
