import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/setup_guide.dart';
import '../../../../generated/recorder.g.dart';

/// How to connect an account. `docs/INSTAGRAM_SETUP.md` has the same steps.
class InstagramGuide extends StatelessWidget {
  const InstagramGuide({required this.open, super.key});
  final void Function(InstagramPage page) open;

  @override
  Widget build(BuildContext context) => SetupGuide(
    intro:
        'You do this once, and it is free. You need an Instagram professional '
        'account (Business or Creator) and a Facebook Page. Meta wants to know '
        'which app publishes, so you make a small app in your own account.',
    parts: [
      (
        title: 'Part 1: Make a Facebook Page',
        open: () => open(InstagramPage.createPage),
        button: 'Open Facebook',
        steps: const [
          'Skip this part if you already have a Page. Otherwise press this '
              'button and sign in to Facebook.',
          'Type a Page name, for example the name of your channel.',
          'Choose a category, for example Video creator, and press Create Page.',
        ],
      ),
      (
        title: 'Part 2: Connect Instagram to the Page',
        open: null,
        button: '',
        steps: const [
          'In the Instagram app on your phone, open your profile and press '
              'Edit profile.',
          'Under Public business information (or Profile information), press '
              'Page, then Connect or create.',
          'Sign in to Facebook and choose your Page.',
          'To check it on a computer, switch to your Page on facebook.com and '
              'open Settings → Linked accounts → Instagram. It must show your '
              'account. Seeing both in Accounts Centre is not enough.',
        ],
      ),
      (
        title: 'Part 3: Make the Meta app',
        open: () => open(InstagramPage.createApp),
        button: 'Open Meta for Developers',
        steps: const [
          'Press this button and sign in with the same Facebook account. The '
              'first time, Meta asks you to register as a developer.',
          'Type a name, for example My Video Uploader, and your email.',
          'Use case: choose Other. App type: choose Business. Business '
              'portfolio: choose that you do not want to connect one yet.',
          'In the dashboard, set up Instagram and choose API setup with '
              'Facebook login. Then add Facebook Login too.',
          'Leave the app in Development mode.',
        ],
      ),
      (
        title: 'Part 4: Connect RECedit',
        open: () => open(InstagramPage.apps),
        button: 'Open my Meta apps',
        steps: const [
          'Press this button, open your app and go to Settings → Basic. The '
              'App ID and App secret are there.',
          'Press Add Meta app… at the top of this page and paste both.',
          'Press Connect Instagram. Your browser opens. If it says “Switching '
              'accounts”, press Continue: you sign in with your own profile, '
              'not as the Page.',
          'If it asks “Continue as…?”, press Edit settings, not Continue. '
              'Continue repeats the old choice.',
          'Pages: choose “Opt in to current Pages only” and tick your Page.',
          'Instagram accounts: choose “Opt in to current Instagram accounts '
              'only” and tick your account.',
          'Leave all permissions on and press Save.',
          'Come back here. The top of this page says “Instagram is connected”.',
        ],
      ),
    ],
    problems: const [
      (
        '“Facebook showed RECedit no Page”',
        'Connect again, press Edit settings in the browser, and tick the Page '
            'and the Instagram account yourself, as in part 4. If you did and '
            'it still says this, press Connect Instagram once more.',
      ),
      (
        '“The Page was found, but not its Instagram account”',
        'Connect Instagram to the Page (part 2), and tick the Instagram '
            'account too in part 4.',
      ),
      (
        'The browser never asks for a Page',
        'Facebook remembers the old answer. On Facebook, with your own '
            'profile, open Settings → Business integrations and remove your '
            'Meta app there. Your Page and Instagram stay. Then connect again.',
      ),
      (
        'I cannot find Page in Edit profile',
        'Your account may still be personal. In Instagram open Settings → '
            'Account type and tools → Switch to professional account.',
      ),
      (
        '“Facebook had already used this sign-in”',
        'Press Connect Instagram again. Every try gets a new code.',
      ),
      (
        'Facebook says that the address is not allowed',
        'Your Meta app must be in Development mode while you connect.',
      ),
      (
        'Facebook does not know the permissions',
        'Do step 4 of part 3 again: the app needs Instagram with Facebook '
            'login.',
      ),
      (
        'Other people cannot see my Reel',
        'Meta may show posts of an app in Development mode only to people who '
            'belong to the app. Switch your app to Live, then publish again.',
      ),
      (
        'Someone saw my App secret',
        'In Settings → Basic of your Meta app, reset it. Then add the new one '
            'here.',
      ),
    ],
    note:
        'Never send the App secret to anyone. RECedit keeps it in your Mac’s '
        'Keychain. Videos go straight from this Mac to Instagram.',
  );
}
