import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/brand_logo.dart';
import '../../../../core/theme/desktop.dart';
import '../controllers/instagram_controller.dart';
import 'instagram_guide.dart';

/// Settings → Instagram: the one-time setup, and the connection for all projects.
class InstagramSettings extends ConsumerWidget {
  const InstagramSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(instagramProvider);
    final instagram = ref.read(instagramProvider.notifier);
    final colors = Theme.of(context).colorScheme;
    final account = state.account;
    VoidCallback? idle(VoidCallback action) => state.busy ? null : action;

    final (title, text, actions) = switch (state) {
      _ when state.work == InstagramWork.signingIn => (
        'Waiting for Facebook',
        'Choose your Page and your Instagram account in the browser and allow '
            'everything that is asked. Then come back here.',
        <Widget>[
          OutlinedButton(
            onPressed: instagram.cancelSignIn,
            child: const Text('Cancel'),
          ),
        ],
      ),
      _ when account == null => ('Instagram', '', <Widget>[]),
      _ when !account.hasApp => (
        'Instagram is not connected',
        'RECedit needs the App ID and App secret of your own Meta app. The '
            'guide below shows how to make it.',
        <Widget>[
          FilledButton(
            onPressed: idle(instagram.enterApp),
            child: const Text('Add Meta app…'),
          ),
        ],
      ),
      _ when !account.connected => (
        'Connect your account',
        'Your Meta app is saved. Now sign in with the Facebook account that '
            'made it.',
        <Widget>[
          FilledButton(
            onPressed: idle(instagram.connect),
            child: const Text('Connect Instagram'),
          ),
          TextButton(
            onPressed: idle(instagram.enterApp),
            child: const Text('Change Meta app…'),
          ),
        ],
      ),
      _ => (
        'Instagram is connected',
        '${account.username == null ? '' : 'Account: @${account.username}. '}'
            'To publish, open a project, choose the Project tab and press '
            'Publish to Instagram.',
        <Widget>[
          OutlinedButton(
            onPressed: idle(instagram.disconnect),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    };

    final guide = InstagramGuide(open: instagram.open);
    const guideTitle = 'How to connect Instagram';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ModernCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BrandTitle(
                Brand.instagram,
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 10),
              if (state.work == InstagramWork.signingIn ||
                  (account == null && state.error == null)) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 12),
              ],
              if (text.isNotEmpty) Text(text),
              if (state.error case final error?) ...[
                const SizedBox(height: 12),
                SelectableText(
                  error,
                  style: TextStyle(color: colors.legible(warn)),
                ),
              ],
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 14),
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        // Once connected, the guide is only needed to look something up.
        if (account?.connected == true)
          ExpansionTile(
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            shape: const Border(),
            title: const Text(guideTitle),
            children: [guide],
          )
        else ...[
          Text(guideTitle, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          guide,
        ],
      ],
    );
  }
}
