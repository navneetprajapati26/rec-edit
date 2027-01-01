import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/widgets/brand_logo.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/editor/presentation/widgets/panels.dart';
import 'package:recedit/features/instagram/domain/instagram_rules.dart';
import 'package:recedit/features/instagram/presentation/controllers/instagram_controller.dart';
import 'package:recedit/features/instagram/presentation/widgets/instagram_card.dart';
import 'package:recedit/features/instagram/presentation/widgets/instagram_dialog.dart';
import 'package:recedit/features/instagram/presentation/widgets/instagram_settings.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'youtube_test.dart' show editorWith;

class FakeInstagram extends Fake implements InstagramApi {
  bool hasApp = true, connected = true;
  Object? failure;
  InstagramPost? post;
  Completer<InstagramPost?>? pending;
  Completer<void>? signIn;
  int cancels = 0, signInCancels = 0;
  final opened = <InstagramPage>[];
  final sent = <(String, InstagramReel, ExportOptions)>[];
  var progress = InstagramProgress(
    stage: InstagramStage.rendering,
    fraction: .25,
  );

  @override
  Future<InstagramAccount> instagramAccount() async => InstagramAccount(
    hasApp: hasApp,
    connected: connected,
    username: connected ? 'creator' : null,
  );

  @override
  Future<InstagramAccount> enterInstagramApp() async {
    if (failure case final error?) throw error;
    hasApp = true;
    return instagramAccount();
  }

  @override
  Future<InstagramAccount> connectInstagram() async {
    await signIn?.future;
    connected = signInCancels == 0;
    return instagramAccount();
  }

  @override
  Future<void> cancelInstagramSignIn() async {
    signInCancels++;
    signIn?.complete();
  }

  @override
  Future<InstagramAccount> disconnectInstagram() async {
    connected = false;
    return instagramAccount();
  }

  @override
  Future<InstagramPost?> publishToInstagram(
    String projectId,
    InstagramReel reel,
    ExportOptions options,
  ) async {
    sent.add((projectId, reel, options));
    if (failure case final error?) throw error;
    if (pending case final answer?) return answer.future;
    return post = InstagramPost(
      url: 'https://www.instagram.com/reel/ABCdef123/',
      username: 'creator',
      publishedMs: 1,
    );
  }

  @override
  Future<InstagramProgress> instagramProgress() async => progress;

  @override
  Future<void> cancelInstagramUpload() async {
    cancels++;
    pending?.complete(null);
  }

  @override
  Future<InstagramPost?> instagramPost(String projectId) async => post;

  @override
  Future<void> setInstagramPost(String projectId, String? url) async =>
      post = url == null ? null : InstagramPost(url: url);

  @override
  Future<void> openInstagramPage(InstagramPage page, String? url) async =>
      opened.add(page);
}

void main() {
  late FakeInstagram instagram;
  setUp(() => instagram = FakeInstagram());

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(900, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [instagramApiProvider.overrideWithValue(instagram)],
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<EditorController> dialog(
    WidgetTester tester, {
    int duration = 60000,
    void Function(EditorController)? change,
  }) async {
    final editor = editorWith(duration: duration);
    addTearDown(editor.dispose);
    change?.call(editor);
    await pump(
      tester,
      Builder(
        builder: (context) => InstagramDialog(
          editor,
          openSettings: () => showDialog<void>(
            context: context,
            builder: (_) => const Dialog(
              child: SingleChildScrollView(child: InstagramSettings()),
            ),
          ),
        ),
      ),
    );
    return editor;
  }

  FilledButton button(WidgetTester tester, String label) =>
      tester.widget(find.widgetWithText(FilledButton, label));

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  group('rules', () {
    test('make a caption from the project', () {
      expect(
        instagramCaption(' Title ', 'About', ['flutter', 'screen recording']),
        'Title\n\nAbout\n\n#flutter #screenrecording',
      );
      expect(
        instagramCaption('Title', '', ['हिन्दी', '!']),
        'Title\n\n#हिन्दी',
      );
      expect(
        '#'
            .allMatches(
              instagramCaption('', '', [for (var i = 0; i < 9; i++) 'tag$i']),
            )
            .length,
        suggestedHashtags,
      );
    });

    test('explain what Instagram refuses', () {
      String? check(String caption, [int ms = 60000]) =>
          instagramProblem(caption, durationMs: ms);
      expect(check(''), null);
      expect(check('a' * 2200), null);
      expect(check('a' * 2201), contains('2200'));
      expect(check('#a ' * 30), null);
      expect(check('#a ' * 31), contains('31 hashtags'));
      expect(check('@a ' * 21), contains('21 @-mentions'));
      expect(check('me@example.com ' * 21), null);
      expect(check('', 2999), contains('3 seconds'));
      expect(check('', 3000), null);
      expect(check('', 900001), contains('15 minutes'));
    });

    test('keep the video within the limits', () {
      expect(instagramHeight(1080, 1920, 2160), 1080);
      expect(instagramHeight(1920, 1080, 1440), 1080);
      expect(instagramHeight(1920, 1080, 720), 720);
      expect(instagramHeight(2560, 1080, 1080), 720);
      expect(instagramHeight(4000, 1000, 1080), null);
      expect(instagramMbps(14, 60000), 14);
      expect(instagramMbps(80, 60000), 25);
      for (final ms in [200000, 600000, 900000]) {
        expect((instagramMbps(25, ms) + .192) * ms * 125, lessThan(300000000));
      }
    });
  });

  testWidgets('guides the setup, then connects and disconnects', (
    tester,
  ) async {
    instagram
      ..hasApp = false
      ..connected = false;
    await pump(
      tester,
      const SingleChildScrollView(child: InstagramSettings()),
      size: const Size(320, 800),
    );
    expect(tester.takeException(), null);
    expect(find.text('Instagram is not connected'), findsOneWidget);
    expect(find.byType(BrandLogo), findsOneWidget);
    for (final label in [
      'Open Facebook',
      'Open Meta for Developers',
      'Open my Meta apps',
    ]) {
      await press(tester, find.text(label));
    }
    expect(instagram.opened, [
      InstagramPage.createPage,
      InstagramPage.createApp,
      InstagramPage.apps,
    ]);

    instagram.failure = PlatformException(
      code: 'The App ID has only digits.',
      message: 'MediaFailure',
    );
    await press(tester, find.text('Add Meta app…'));
    expect(find.text('The App ID has only digits.'), findsOneWidget);
    instagram.failure = null;
    await press(tester, find.text('Add Meta app…'));
    await press(tester, find.widgetWithText(FilledButton, 'Connect Instagram'));
    expect(find.text('Instagram is connected'), findsOneWidget);
    expect(find.textContaining('@creator'), findsOneWidget);
    expect(find.text('Open Facebook'), findsNothing);
    await press(tester, find.text('Disconnect'));
    expect(find.text('Connect your account'), findsOneWidget);
  });

  testWidgets('a sign-in can be cancelled', (tester) async {
    instagram
      ..connected = false
      ..signIn = Completer();
    await pump(tester, const SingleChildScrollView(child: InstagramSettings()));
    await tester.tap(find.widgetWithText(FilledButton, 'Connect Instagram'));
    await tester.pump();
    expect(find.text('Waiting for Facebook'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(instagram.signInCancels, 1);
    expect(find.text('Connect your account'), findsOneWidget);
  });

  testWidgets('sends the user to Settings first and follows the connection', (
    tester,
  ) async {
    instagram.connected = false;
    await dialog(tester);
    await tester.tap(find.text('Open Settings'));
    await tester.pumpAndSettle();
    await press(tester, find.widgetWithText(FilledButton, 'Connect Instagram'));
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(button(tester, 'Publish Reel').onPressed, isNotNull);
  });

  testWidgets('publishes the caption and the chosen cover', (tester) async {
    await dialog(tester, change: (e) => e.position = 12000);
    expect(find.textContaining('can see the Reel at once'), findsOneWidget);
    expect(find.textContaining('not upright'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'My caption');
    await press(tester, find.text('First picture'));
    await press(tester, find.textContaining('Picture at').last);
    await tester.tap(find.text('Publish Reel'));
    await tester.pumpAndSettle();
    final (id, reel, options) = instagram.sent.single;
    expect(
      (id, reel.caption, reel.coverMs),
      ('project-1', 'My caption', 12000),
    );
    expect((options.height, options.fps, options.hevc), (1080, 30, false));
    expect(find.text('Published on Instagram'), findsOneWidget);
    expect(
      find.text('https://www.instagram.com/reel/ABCdef123/'),
      findsOneWidget,
    );
    await tester.tap(find.text('Open Instagram'));
    expect(instagram.opened, [InstagramPage.post]);
  });

  testWidgets('does not start what Instagram would refuse', (tester) async {
    await dialog(tester, duration: 2000);
    expect(button(tester, 'Publish Reel').onPressed, null);
    expect(find.textContaining('at least 3 seconds'), findsOneWidget);
  });

  testWidgets('shows the steps, and cannot be cancelled while publishing', (
    tester,
  ) async {
    instagram.pending = Completer();
    await dialog(tester);
    await tester.tap(find.text('Publish Reel'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.textContaining('Step 1 of 3'), findsOneWidget);
    instagram.progress = InstagramProgress(
      stage: InstagramStage.publishing,
      fraction: 0,
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    TextButton cancel() =>
        tester.widget(find.widgetWithText(TextButton, 'Cancel'));
    expect(cancel().onPressed, null);
    instagram.progress = InstagramProgress(
      stage: InstagramStage.processing,
      fraction: 0,
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.textContaining('Step 3 of 3'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(instagram.cancels, 1);
    expect(button(tester, 'Publish Reel').onPressed, isNotNull);
  });

  testWidgets('a failure shows its reason and a lost connection', (
    tester,
  ) async {
    await dialog(tester);
    instagram
      ..failure = PlatformException(
        code: 'Meta ended the connection.',
        message: 'MediaFailure',
      )
      ..connected = false;
    await tester.tap(find.text('Publish Reel'));
    await tester.pumpAndSettle();
    expect(find.text('Meta ended the connection.'), findsOneWidget);
    expect(find.text('Open Settings'), findsOneWidget);
  });

  group('Project panel', () {
    Future<void> panel(
      WidgetTester tester,
      EditorController editor,
      Future<void> Function()? open,
    ) {
      addTearDown(editor.dispose);
      return pump(
        tester,
        SourceBrowser(
          editor,
          (_) {},
          initialTab: 1,
          onInstagram: open,
          instagramCard: open == null
              ? null
              : (publish) => InstagramCard('project-1', publish: publish),
        ),
        size: const Size(400, 1400),
      );
    }

    testWidgets('saves what is being typed before publishing', (tester) async {
      final editor = editorWith();
      var title = '';
      await panel(tester, editor, () async => title = editor.project['name']);
      await tester.enterText(find.byType(TextField).first, 'New title');
      await tester.tap(find.text('Publish to Instagram'));
      await tester.pumpAndSettle();
      expect(title, 'New title');
    });

    testWidgets('has no button where it is not supported', (tester) async {
      await panel(tester, editorWith(), null);
      expect(find.text('Publish to Instagram'), findsNothing);
    });

    testWidgets('needs something to publish', (tester) async {
      await panel(tester, editorWith(duration: 0), () async {});
      expect(button(tester, 'Publish to Instagram').onPressed, null);
    });

    testWidgets('links a Reel, shows it and forgets it', (tester) async {
      var opened = 0;
      await panel(tester, editorWith(), () async => opened++);
      await press(tester, find.text('Already on Instagram? Add its link'));
      await tester.enterText(
        find.byType(TextField).last,
        'https://www.instagram.com/reel/ABCdef123/',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Already on Instagram'), findsOneWidget);
      // Not twice by mistake, but still possible on purpose.
      expect(find.text('Publish to Instagram'), findsNothing);
      await press(tester, find.byTooltip('More'));
      await press(tester, find.text('Publish again…'));
      expect(opened, 1);
      await press(tester, find.byTooltip('More'));
      await press(tester, find.text('Forget it here (the Reel stays)'));
      expect(instagram.post, null);
      expect(find.text('Already on Instagram'), findsNothing);
      expect(find.text('Publish to Instagram'), findsOneWidget);
    });
  });
}
