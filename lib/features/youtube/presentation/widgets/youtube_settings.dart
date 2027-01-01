import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/brand_logo.dart';
import '../../../../core/theme/desktop.dart';
import '../controllers/youtube_controller.dart';
import 'youtube_guide.dart';

/// Settings → YouTube: the one-time setup, and the connection for all projects.
class YouTubeSettings extends ConsumerWidget {
  const YouTubeSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(youTubeProvider);
    final youTube = ref.read(youTubeProvider.notifier);
    final colors = Theme.of(context).colorScheme;
    final account = state.account;

    final (title, content, actions) = switch (state) {
      _ when state.work == YouTubeWork.signingIn => (
        'Waiting for Google',
        <Widget>[
          const LinearProgressIndicator(),
          const SizedBox(height: 12),
          const Text(
            'Choose your account in the browser and tick everything that '
            'RECedit asks for. Then come back here.',
          ),
        ],
        <Widget>[
          OutlinedButton(
            onPressed: youTube.cancelSignIn,
            child: const Text('Cancel'),
          ),
        ],
      ),
      _ when account == null => (
        'YouTube',
        <Widget>[if (state.error == null) const LinearProgressIndicator()],
        <Widget>[],
      ),
      _ when !account.hasClient => (
        'YouTube is not connected',
        <Widget>[
          const Text(
            'RECedit needs a small JSON file from your Google account. The '
            'guide below shows how to get it.',
          ),
        ],
        <Widget>[
          FilledButton(
            onPressed: state.busy ? null : youTube.chooseClient,
            child: const Text('Choose file…'),
          ),
        ],
      ),
      _ when !account.connected => (
        'Connect your channel',
        <Widget>[
          const Text(
            'The file from Google is saved. Now sign in with the Google '
            'account that made it. RECedit can then upload videos for you.',
          ),
        ],
        <Widget>[
          FilledButton(
            onPressed: state.busy ? null : youTube.connect,
            child: const Text('Connect YouTube'),
          ),
          TextButton(
            onPressed: state.busy ? null : youTube.chooseClient,
            child: const Text('Choose another file…'),
          ),
        ],
      ),
      _ => (
        'YouTube is connected',
        <Widget>[
          const Text(
            'To upload, open a project, choose the Project tab and press '
            'Upload to YouTube.',
          ),
          if (!account.canEdit) ...[
            const SizedBox(height: 8),
            const Text(
              'This connection cannot do everything yet. Connect once more and '
              'tick every box to see your channel on the home page and to '
              'change the time of scheduled videos.',
            ),
          ],
        ],
        <Widget>[
          if (!account.canEdit)
            FilledButton(
              onPressed: state.busy ? null : youTube.connect,
              child: const Text('Connect again'),
            ),
          OutlinedButton(
            onPressed: state.busy ? null : youTube.disconnect,
            child: const Text('Disconnect'),
          ),
        ],
      ),
    };

    final status = ModernCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BrandTitle(
            Brand.youTube,
            title,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          ),
          const SizedBox(height: 10),
          ...content,
          if (state.error case final text?) ...[
            const SizedBox(height: 12),
            SelectableText(text, style: TextStyle(color: colors.legible(warn))),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
          ],
        ],
      ),
    );

    final guide = YouTubeGuide(open: youTube.open);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        status,
        const SizedBox(height: 18),
        // Once connected, the guide is only needed to look something up.
        if (account?.connected == true)
          ExpansionTile(
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            shape: const Border(),
            title: const Text('How to connect YouTube'),
            children: [guide],
          )
        else ...[
          Text(
            'How to connect YouTube',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          guide,
        ],
      ],
    );
  }
}
