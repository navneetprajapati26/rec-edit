import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/dialogs.dart';
import '../../../../core/widgets/setup_guide.dart';
import '../../../../generated/recorder.g.dart';

/// The address that must stand in the user's LinkedIn app. `LinkedInConnection.port` on the Mac matches.
const linkedInRedirect = 'http://localhost:47811/';

/// How to connect a profile. `docs/LINKEDIN_SETUP.md` has the same steps.
class LinkedInGuide extends StatelessWidget {
  const LinkedInGuide({required this.open, super.key});
  final void Function(LinkedInPage page) open;

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(const ClipboardData(text: linkedInRedirect));
    if (context.mounted) message(context, 'Address copied');
  }

  @override
  Widget build(BuildContext context) => SetupGuide(
    intro:
        'You do this once, and it is free. Videos go to your own profile. '
        'LinkedIn wants to know which app posts, so you make a small app in '
        'your own account.',
    parts: [
      (
        title: 'Part 1: Have a LinkedIn Page',
        open: () => open(LinkedInPage.createPage),
        button: 'Open LinkedIn',
        steps: const [
          'Skip this part if you already manage a Page. LinkedIn only wants to '
              'know who the app belongs to. Nothing is posted on the Page.',
          'Otherwise press this button, choose Company and type a name, for '
              'example the name of your channel.',
          'Fill in the fields marked as needed and press Create page.',
        ],
      ),
      (
        title: 'Part 2: Make the LinkedIn app',
        open: () => open(LinkedInPage.createApp),
        button: 'Open LinkedIn Developers',
        steps: const [
          'Press this button. Type a name, for example My Video Uploader, '
              'choose your Page and upload any square picture as the logo.',
          'Accept the terms and press Create app.',
          'In Settings of the app, press Verify next to the Page, then '
              'Generate URL. Open that address and approve it.',
          'In Products, request both Share on LinkedIn and Sign In with '
              'LinkedIn using OpenID Connect.',
          'Open Auth and refresh it. Under OAuth 2.0 scopes you must see all '
              'three: openid, profile and w_member_social.',
        ],
      ),
      (
        title: 'Part 3: Allow RECedit’s address',
        open: () => _copy(context),
        button: 'Copy the address',
        steps: const [
          'Press this button. It copies $linkedInRedirect',
          'In your LinkedIn app, open Auth and find Authorized redirect URLs '
              'for your app.',
          'Press the pencil, then Add redirect URL. Paste the address, with '
              'its last slash, and press Update.',
        ],
      ),
      (
        title: 'Part 4: Connect RECedit',
        open: () => open(LinkedInPage.apps),
        button: 'Open my LinkedIn apps',
        steps: const [
          'Press this button, open your app and go to Auth. The Client ID and '
              'Client Secret are there.',
          'Press Add LinkedIn app… at the top of this page and paste both.',
          'Press Connect LinkedIn. Your browser opens. Sign in and press '
              'Allow.',
          'Come back here. The top of this page says “LinkedIn is connected”.',
        ],
      ),
    ],
    problems: const [
      (
        '“Bummer, something went wrong”, then back to localhost',
        'A permission is missing. If Auth shows only w_member_social under '
            'OAuth 2.0 scopes, open Products and press Request access next to '
            'Sign In with LinkedIn using OpenID Connect. Refresh Auth, then '
            'press Connect LinkedIn again.',
      ),
      (
        'LinkedIn says that the redirect_uri does not match',
        'The address in part 3 must be the same letter for letter, with the '
            'last slash. Copy it with the button and press Update.',
      ),
      (
        'LinkedIn does not allow posting, or a scope is not authorized',
        'Open Products in your LinkedIn app and look whether both products of '
            'part 2 were added. Then connect again.',
      ),
      (
        '“LinkedIn does not accept this Client ID and Client Secret”',
        'Press Change LinkedIn app… and paste both again. Show the secret '
            'before you copy it.',
      ),
      (
        '“Another program uses the address”',
        'LinkedIn allows only this one address. Close the other program, or '
            'restart the Mac.',
      ),
      (
        'The connection has ended',
        'LinkedIn ends it after about 60 days. Press Connect LinkedIn. Your '
            'LinkedIn app stays as it is.',
      ),
      (
        'Someone saw my Client Secret',
        'Make a new one on the Auth page of your LinkedIn app. Then press '
            'Disconnect and Change LinkedIn app… here.',
      ),
    ],
    note:
        'Never send the Client Secret to anyone. RECedit keeps it in your '
        'Mac’s Keychain. Videos go straight from this Mac to LinkedIn.',
  );
}
