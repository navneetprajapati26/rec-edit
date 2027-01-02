import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/brand_logo.dart';
import '../../../../core/theme/desktop.dart';
import '../controllers/linkedin_controller.dart';
import 'linkedin_guide.dart';

/// Settings → LinkedIn: the one-time setup, and the connection for all projects.
class LinkedInSettings extends ConsumerWidget {
  const LinkedInSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(linkedInProvider);
    final linkedIn = ref.read(linkedInProvider.notifier);
    final colors = Theme.of(context).colorScheme;
    final account = state.account;
    VoidCallback? idle(VoidCallback action) => state.busy ? null : action;

    final until = account?.expiresMs == null
        ? null
        : MaterialLocalizations.of(context).formatMediumDate(
            DateTime.fromMillisecondsSinceEpoch(account!.expiresMs!),
          );
    final ended = account?.connected == false && until != null;

    final (title, text, actions) = switch (state) {
      _ when state.work == LinkedInWork.signingIn => (
        'Waiting for LinkedIn',
        'Sign in to LinkedIn in the browser and press Allow. Then come back '
            'here.',
        <Widget>[
          OutlinedButton(
            onPressed: linkedIn.cancelSignIn,
            child: const Text('Cancel'),
          ),
        ],
      ),
      _ when account == null => ('LinkedIn', '', <Widget>[]),
      _ when !account.hasApp => (
        'LinkedIn is not connected',
        'RECedit needs the Client ID and Client Secret of your own LinkedIn '
            'app. The guide below shows how to make it.',
        <Widget>[
          FilledButton(
            onPressed: idle(linkedIn.enterApp),
            child: const Text('Add LinkedIn app…'),
          ),
        ],
      ),
      _ when !account.connected => (
        ended ? 'The connection has ended' : 'Connect your profile',
        ended
            ? 'LinkedIn ends every connection after about 60 days. Yours ended '
                  'on $until. Connect again to go on.'
            : 'Your LinkedIn app is saved. Now sign in with your LinkedIn '
                  'account.',
        <Widget>[
          FilledButton(
            onPressed: idle(linkedIn.connect),
            child: const Text('Connect LinkedIn'),
          ),
          TextButton(
            onPressed: idle(linkedIn.enterApp),
            child: const Text('Change LinkedIn app…'),
          ),
        ],
      ),
      _ => (
        'LinkedIn is connected',
        [
          if (account.name case final name?) 'Profile: $name.',
          if (until != null)
            'Until $until. After that, LinkedIn wants you to connect again.',
          'To post, open a project, choose the Project tab and press Post to '
              'LinkedIn.',
        ].join(' '),
        <Widget>[
          OutlinedButton(
            onPressed: idle(linkedIn.disconnect),
            child: const Text('Disconnect'),
          ),
          TextButton(
            onPressed: idle(linkedIn.connect),
            child: const Text('Connect again'),
          ),
        ],
      ),
    };

    final guide = LinkedInGuide(open: linkedIn.open);
    const guideTitle = 'How to connect LinkedIn';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ModernCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BrandTitle(
                Brand.linkedIn,
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 10),
              if (state.work == LinkedInWork.signingIn ||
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
