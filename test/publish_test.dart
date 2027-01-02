import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/editor/presentation/widgets/panels.dart';
import 'package:recedit/features/instagram/presentation/controllers/instagram_controller.dart';
import 'package:recedit/features/linkedin/presentation/controllers/linkedin_controller.dart';
import 'package:recedit/features/publish/domain/publish_texts.dart';
import 'package:recedit/features/publish/presentation/controllers/publish_controller.dart';
import 'package:recedit/features/publish/presentation/widgets/publish_notices.dart';
import 'package:recedit/features/publish/presentation/widgets/publish_panel.dart';
import 'package:recedit/features/youtube/presentation/controllers/youtube_controller.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'instagram_test.dart' show FakeInstagram;
import 'linkedin_test.dart' show FakeLinkedIn;
import 'youtube_test.dart' show FakeProjects, FakeYouTube, editorWith;

const check = 'Check before uploading';
const all = PublishPlatform.values;

void main() {
  late FakeYouTube youTube;
  late FakeInstagram instagram;
  late FakeLinkedIn linkedIn;
  late List<PublishPlatform> connect;
  setUp(() {
    youTube = FakeYouTube();
    instagram = FakeInstagram();
    linkedIn = FakeLinkedIn();
    connect = [];
  });

  Future<EditorController> show(
    WidgetTester tester, {
    String name = 'My tutorial',
    int duration = 60000,
    List<PublishPlatform> platforms = all,
    bool thumbnail = false,
    int tab = 2,
    Size size = const Size(420, 2600),
  }) async {
    final editor = editorWith(
      name: name,
      duration: duration,
      thumbnail: thumbnail,
    );
    addTearDown(editor.dispose);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          youTubeApiProvider.overrideWithValue(youTube),
          instagramApiProvider.overrideWithValue(instagram),
          linkedInApiProvider.overrideWithValue(linkedIn),
        ],
        child: MaterialApp(
          builder: (_, child) => PublishNotices(child: child!),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: editor,
              builder: (_, _) => SourceBrowser(
                editor,
                (_) {},
                initialTab: tab,
                publishPanel: platforms.isEmpty
                    ? null
                    : PublishPanel(
                        editor,
                        platforms: platforms,
                        openSettings: connect.add,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return editor;
  }

  ProviderContainer providers(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(SourceBrowser)));

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> tick(WidgetTester tester, PublishPlatform platform) => press(
    tester,
    find.byWidgetPredicate(
      (w) => w is Checkbox && w.semanticLabel == platform.label,
    ),
  );

  Future<void> tickAll(
    WidgetTester tester, [
    List<PublishPlatform> platforms = all,
  ]) async {
    for (final platform in platforms) {
      await tick(tester, platform);
    }
  }

  Future<void> edit(WidgetTester tester, PublishPlatform platform) =>
      press(tester, find.byTooltip('Edit the ${platform.label} details'));

  /// Uploads run on while this returns, so it must not wait for everything to settle.
  Future<void> upload(WidgetTester tester, String names) async {
    await press(tester, find.text(check));
    await tester.tap(find.text('Upload to $names'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
  }

  FilledButton button(WidgetTester tester, String label) =>
      tester.widget(find.widgetWithText(FilledButton, label));

  group('texts', () {
    final project = {
      'name': 'Title',
      'description': 'About',
      'tags': ['one'],
    };

    test('follow the project until one platform has its own', () {
      final texts = PublishTexts(project);
      expect(texts.youTubeTitle, 'Title');
      expect(texts.caption, contains('About'));
      expect(texts.linkedInPost, contains('About'));
      expect(all.any(texts.isOwn), false);

      final saved = texts.changed(PublishPlatform.instagram, {
        'caption': 'Mine',
      });
      final next = PublishTexts({...project, 'publishTexts': saved});
      expect(next.caption, 'Mine');
      expect(next.linkedInPost, texts.linkedInPost);
      expect(next.youTubeAbout, 'About');
      expect(next.changed(PublishPlatform.instagram, null), null);
    });

    test('an emptied text stays empty', () {
      final texts = PublishTexts({
        ...project,
        'publishTexts': {
          'youTube': {'description': '', 'tags': <String>[]},
        },
      });
      expect(texts.youTubeAbout, '');
      expect(texts.youTubeTags, isEmpty);
      expect(texts.youTubeTitle, 'Title');
    });

    test('split tags at commas, once each', () {
      expect(tagsFrom(' a, B ,, b,c d '), ['a', 'B', 'c d']);
    });
  });

  testWidgets('sends each platform its own text, all from one click', (
    tester,
  ) async {
    final editor = await show(tester);
    await tickAll(tester);
    // Settings of an earlier export must not cut the video or its sound.
    editor.exportConfig.addAll({
      'selected': true,
      'omitAudio': true,
      'codec': 'HEVC',
    });
    editor.position = 12000;
    await edit(tester, PublishPlatform.youTube);
    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'For YouTube',
    );
    await tester.enterText(find.widgetWithText(TextField, 'Tags'), 'a, b');
    await press(tester, find.byTooltip('Hide the YouTube details'));
    await edit(tester, PublishPlatform.instagram);
    await tester.enterText(
      find.widgetWithText(TextField, 'Caption'),
      'For Instagram',
    );
    await press(tester, find.text('Use the picture at the playhead'));
    await press(tester, find.byTooltip('Hide the Instagram details'));
    await edit(tester, PublishPlatform.linkedIn);
    await tester.enterText(
      find.widgetWithText(TextField, 'Text of the post'),
      'For LinkedIn',
    );
    await press(tester, find.text('Anyone'));
    await press(tester, find.text('My connections only').last);

    await press(tester, find.text(check));
    // Everything that goes out is on the page before anything is sent.
    for (final text in ['For YouTube', 'For Instagram', 'For LinkedIn']) {
      expect(find.text(text), findsOneWidget);
    }
    expect(find.textContaining('not upright'), findsOneWidget);
    expect(
      find.textContaining('Instagram and LinkedIn show it at once'),
      findsOneWidget,
    );
    expect(youTube.uploads, isEmpty);
    await press(tester, find.text('Upload to YouTube, Instagram and LinkedIn'));

    final (id, video, options) = youTube.uploads.single;
    expect(
      (id, video.title, video.about),
      ('project-1', 'For YouTube', 'What you learn.'),
    );
    expect(video.tags, ['a', 'b']);
    expect(video.visibility, YouTubeVisibility.onlyMe);
    expect(video.madeForKids, false);
    expect(
      [options.hevc, options.rangeJson, options.omitAudio, options.height],
      [false, null, null, 1080],
    );
    final reel = instagram.sent.single.$2;
    expect((reel.caption, reel.coverMs), ('For Instagram', 12000));
    final draft = linkedIn.sent.single.$2;
    expect(
      (draft.title, draft.text, draft.audience),
      ('My tutorial', 'For LinkedIn', LinkedInAudience.connections),
    );
    // Saved with the project, which itself did not change.
    final texts = (editor.api as FakeProjects).texts;
    expect(texts.last, contains('For LinkedIn'));
    expect(editor.project['name'], 'My tutorial');
  });

  testWidgets('runs without a dialog and says when each one is done', (
    tester,
  ) async {
    youTube.pending = Completer();
    instagram.pending = Completer();
    await show(tester);
    await tickAll(tester);
    await upload(tester, 'YouTube, Instagram and LinkedIn');
    expect(find.byType(Dialog), findsNothing);
    // LinkedIn is done while the others go on.
    expect(find.text('Your video is on LinkedIn'), findsOneWidget);
    expect(find.text('Making the video · 25%'), findsNWidgets(2));

    youTube.progress = YouTubeProgress(
      stage: YouTubeStage.uploading,
      fraction: .5,
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.text('Sending · 50%'), findsOneWidget);

    // One failure leaves the other alone.
    instagram.pending!.completeError(
      PlatformException(code: 'Meta said no.', message: 'MediaFailure'),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.text('Instagram: upload failed'), findsOneWidget);
    expect(find.text('Sending · 50%'), findsOneWidget);

    youTube.pending!.complete(
      YouTubeUpload(
        videoId: 'abc',
        visibility: YouTubeVisibility.onlyMe,
        thumbnail: false,
        thumbnailProblem: 'Verify your phone number.',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Your video is on YouTube'), findsOneWidget);
    expect(find.text('https://www.youtube.com/watch?v=abc'), findsOneWidget);
    expect(find.textContaining('Verify your phone number.'), findsOneWidget);
    await press(tester, find.text('Open YouTube'));
    expect(youTube.opened.single, (YouTubePage.video, 'abc'));
    for (var left = 3; left > 0; left--) {
      expect(find.text('Close'), findsNWidgets(left));
      await press(tester, find.text('Close').first);
    }
    expect(find.text('Close'), findsNothing);
  });

  testWidgets('uploads only where the user ticked', (tester) async {
    await show(tester);
    // Nothing is ticked at first, so there is nothing to send.
    expect(button(tester, check).onPressed, null);
    expect(find.text('Tick where the video should go.'), findsOneWidget);
    await tickAll(tester);
    await press(tester, find.text(check));
    // The choice can still change on the last page.
    await tick(tester, PublishPlatform.youTube);
    await tick(tester, PublishPlatform.linkedIn);
    expect(find.text('Not uploaded there.'), findsNWidgets(2));
    expect(find.text('Upload to Instagram'), findsOneWidget);
    await tick(tester, PublishPlatform.instagram);
    expect(button(tester, 'Choose a platform').onPressed, null);
    await tick(tester, PublishPlatform.linkedIn);
    await press(tester, find.text('Upload to LinkedIn'));
    expect(youTube.uploads, isEmpty);
    expect(instagram.sent, isEmpty);
    expect(linkedIn.sent, hasLength(1));
  });

  testWidgets('goes on after the editor closes', (tester) async {
    youTube.pending = Completer();
    await show(tester);
    await tick(tester, PublishPlatform.youTube);
    await upload(tester, 'YouTube');
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const Text('Home')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SourceBrowser), findsNothing);
    youTube.pending!.complete(
      YouTubeUpload(
        videoId: 'abc',
        visibility: YouTubeVisibility.everyone,
        thumbnail: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Your video is on YouTube'), findsOneWidget);
  });

  testWidgets('each upload can be cancelled, but not while publishing', (
    tester,
  ) async {
    youTube.pending = Completer();
    linkedIn.pending = Completer();
    await show(
      tester,
      platforms: const [PublishPlatform.youTube, PublishPlatform.linkedIn],
    );
    await tickAll(tester, const [
      PublishPlatform.youTube,
      PublishPlatform.linkedIn,
    ]);
    await upload(tester, 'YouTube and LinkedIn');
    linkedIn.progress = LinkedInProgress(
      stage: LinkedInStage.publishing,
      fraction: 0,
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    final cancels = find.widgetWithText(TextButton, 'Cancel');
    expect(tester.widget<TextButton>(cancels.last).onPressed, null);
    await tester.tap(cancels.first);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect((youTube.uploadCancels, linkedIn.cancels), (1, 0));
    final runs = providers(tester).read(publishProvider);
    expect(runs.keys, [PublishPlatform.linkedIn]);
    expect(find.textContaining('failed'), findsNothing);
    linkedIn.pending!.complete(null);
    await tester.pumpAndSettle();
  });

  testWidgets('a failure stays on the card, with a lost connection', (
    tester,
  ) async {
    await show(tester);
    youTube
      ..failure = PlatformException(
        code: 'Google ended the connection.',
        message: 'MediaFailure',
      )
      ..connected = false;
    await tick(tester, PublishPlatform.youTube);
    await upload(tester, 'YouTube');
    await tester.pumpAndSettle();
    await press(tester, find.text('Close'));
    expect(find.textContaining('Google ended the connection'), findsOneWidget);
    await press(tester, find.text('Connect YouTube'));
    expect(connect, [PublishPlatform.youTube]);
  });

  testWidgets('shows where the video is and does not choose it again', (
    tester,
  ) async {
    youTube.link = YouTubeLink(videoId: 'abc');
    await show(tester);
    expect(find.text('Already on YouTube'), findsOneWidget);
    // Nothing is chosen for the user, and YouTube cannot be ticked at all.
    expect(find.byType(Checkbox), findsNWidgets(2));
    await press(tester, find.byTooltip('More'));
    await press(tester, find.text('Upload again…'));
    expect(find.textContaining('makes a second one'), findsOneWidget);
    await press(tester, find.text(check));
    expect(find.textContaining('already there'), findsOneWidget);
  });

  testWidgets('YouTube goes out private, at once or at a chosen time', (
    tester,
  ) async {
    await show(tester);
    expect(find.text('Private · only you'), findsNothing);
    await tick(tester, PublishPlatform.youTube);
    // On the card itself, without opening its details.
    await press(tester, find.text('Private · only you'));
    await press(tester, find.text('Public · everyone').last);
    await press(tester, find.text(check));
    expect(find.text('Public · everyone'), findsOneWidget);
    expect(find.textContaining('YouTube shows it at once'), findsOneWidget);
    // And it can still change on the last page.
    await press(tester, find.text('Public · everyone'));
    await press(tester, find.text('Scheduled · public at a chosen time').last);
    expect(find.textContaining('Public from'), findsOneWidget);
    expect(find.textContaining('shows it at once'), findsNothing);
    await press(tester, find.text('Upload to YouTube'));
    final video = youTube.uploads.single.$2;
    final tomorrow = DateUtils.dateOnly(DateTime.now())
        .add(const Duration(days: 1, hours: 18));
    expect(video.visibility, YouTubeVisibility.scheduled);
    expect(video.publishAtMs, tomorrow.millisecondsSinceEpoch);
    expect(find.text('Scheduled on YouTube'), findsWidgets);
  });

  testWidgets('sends what is public at once and made for kids', (tester) async {
    await show(tester);
    await tick(tester, PublishPlatform.youTube);
    await press(tester, find.text('Private · only you'));
    await press(tester, find.text('Public · everyone').last);
    await edit(tester, PublishPlatform.youTube);
    await press(tester, find.byType(CheckboxListTile));
    await upload(tester, 'YouTube');
    await tester.pumpAndSettle();
    final video = youTube.uploads.single.$2;
    expect(
      (video.visibility, video.publishAtMs, video.madeForKids),
      (YouTubeVisibility.everyone, null, true),
    );
  });

  testWidgets('does not send what a platform would refuse', (tester) async {
    await show(tester, name: 'a' * 101);
    await tickAll(tester);
    expect(find.textContaining('101 characters'), findsOneWidget);
    await press(tester, find.text(check));
    expect(
      button(tester, 'Upload to YouTube, Instagram and LinkedIn').onPressed,
      null,
    );
    await press(tester, find.text('Back'));
    await tick(tester, PublishPlatform.youTube);
    await press(tester, find.text(check));
    expect(
      button(tester, 'Upload to Instagram and LinkedIn').onPressed,
      isNotNull,
    );
  });

  testWidgets('needs a clip and a connection', (tester) async {
    await show(tester, duration: 0);
    expect(button(tester, check).onPressed, null);
    await tester.pumpWidget(const SizedBox());
    youTube.connected = instagram.connected = linkedIn.connected = false;
    await show(tester);
    expect(button(tester, check).onPressed, null);
    for (final platform in all) {
      await press(tester, find.text('Connect ${platform.label}'));
    }
    expect(connect, all);
  });

  testWidgets('follows the project again when asked', (tester) async {
    final editor = await show(tester);
    await edit(tester, PublishPlatform.linkedIn);
    final title = find.widgetWithText(TextField, 'Title on the video');
    await tester.enterText(title, 'Other');
    await tester.pump(const Duration(seconds: 1));
    expect(
      (editor.api as FakeProjects).texts.last,
      '{"linkedIn":{"title":"Other"}}',
    );
    await press(tester, find.text("Use the project's text again"));
    expect(tester.widget<TextField>(title).controller!.text, 'My tutorial');
    await tester.pump(const Duration(seconds: 1));
    expect((editor.api as FakeProjects).texts.last, null);
  });

  testWidgets('has the text that is still being typed in the Project tab', (
    tester,
  ) async {
    final editor = await show(tester, tab: 1);
    await tester.enterText(find.byType(TextField).first, 'New title');
    await tester.enterText(find.byType(TextField).last, 'swift');
    await press(tester, find.text('Publish'));
    expect(editor.project['name'], 'New title');
    expect(editor.projectTags, contains('swift'));
    await edit(tester, PublishPlatform.youTube);
    expect(find.text('New title'), findsOneWidget);
  });

  testWidgets('has no tab where publishing is not supported', (tester) async {
    await show(tester, platforms: const []);
    expect(find.text('Publish'), findsNothing);
  });

  testWidgets('offers the thumbnail to YouTube only where there is one', (
    tester,
  ) async {
    await show(tester, thumbnail: true, tab: 1);
    expect(find.text('Use this thumbnail on YouTube'), findsNothing);
  });

  testWidgets('fits the narrowest panel', (tester) async {
    youTube.link = YouTubeLink(videoId: 'abc');
    await show(tester, size: const Size(160, 3600));
    await tickAll(tester, const [
      PublishPlatform.instagram,
      PublishPlatform.linkedIn,
    ]);
    await edit(tester, PublishPlatform.instagram);
    await edit(tester, PublishPlatform.linkedIn);
    await press(tester, find.text(check));
    expect(tester.takeException(), null);
  });
}
