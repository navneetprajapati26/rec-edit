import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/setup_guide.dart';
import '../../../../generated/recorder.g.dart';

/// How to get the file from Google and connect a channel. `docs/YOUTUBE_SETUP.md` has the same steps.
class YouTubeGuide extends StatelessWidget {
  const YouTubeGuide({required this.open, super.key});
  final void Function(YouTubePage page) open;

  static const _parts = [
    (
      title: 'Part 1: Get the file from Google',
      page: YouTubePage.createClient,
      button: 'Open Google Cloud',
      steps: [
        'Press this button. Your browser opens the page “Personal mode '
            'onboarding”. Sign in with the Google account of your YouTube '
            'channel. Only this account can connect later.',
        'Select project: keep “Create a new project”. Google makes one named '
            'personal-mode-app.',
        'Application type: choose Desktop app.',
        'Accept the terms and press Continue.',
        'Press Download JSON before you close the window. Google shows the '
            'complete file only once.',
      ],
    ),
    (
      title: 'Part 2: Turn YouTube on',
      page: YouTubePage.enableApi,
      button: 'Open YouTube Data API',
      steps: [
        'Press this button.',
        'The top of the page must show personal-mode-app. If it says “Select '
            'a project” or shows another name, click it and choose '
            'personal-mode-app.',
        'Press Enable and wait until the page changes.',
      ],
    ),
    (
      title: 'Part 3: Connect RECedit',
      page: null,
      button: '',
      steps: [
        'Press Choose file… at the top of this page and pick the JSON file '
            'from your Downloads folder.',
        'Press Connect YouTube. Your browser opens again.',
        'Choose the same Google account. If Google shows boxes to tick, tick '
            'all of them, then continue.',
        'Come back here. The top of this page says “YouTube is connected”.',
        'You can now delete the JSON file. RECedit keeps its content in your '
            'Mac’s Keychain.',
      ],
    ),
  ];

  static const _problems = [
    (
      'Google says that the URL was not found',
      'Open the page with the button in this guide, not with a copied address. '
          'Check that you are signed in to Google.',
    ),
    (
      'I lost the JSON file',
      'On Google’s Clients page, delete the old client. Create a new one of '
          'the type Desktop app and download its file.',
    ),
    (
      '“This file is for a web application”',
      'The wrong type was chosen. Create a new client of the type Desktop app.',
    ),
    (
      'Google shows “client_user_mismatch”',
      'You signed in with another account. Use the one that made the file.',
    ),
    (
      '“YouTube Data API v3 is off”',
      'Do part 2 again with personal-mode-app. Then wait a few minutes.',
    ),
    (
      '“This Google account has no YouTube channel”',
      'Create a channel on youtube.com, then upload again.',
    ),
    (
      'My video is longer than 15 minutes',
      'YouTube wants a verified phone number first: youtube.com/verify.',
    ),
  ];

  @override
  Widget build(BuildContext context) => SetupGuide(
    intro:
        'You do this once. It takes about five minutes and is free. Google '
        'wants to know which app uploads, so you make a small key file in '
        'your own account and give it to RECedit.',
    parts: [
      for (final part in _parts)
        (
          title: part.title,
          open: part.page == null ? null : () => open(part.page!),
          button: part.button,
          steps: part.steps,
        ),
    ],
    problems: _problems,
    note:
        'Keep the JSON file private: do not send it to anyone or put it on '
        'GitHub. Videos go straight from this Mac to YouTube.',
  );
}
