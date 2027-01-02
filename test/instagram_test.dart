import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/widgets/brand_logo.dart';
import 'package:recedit/features/instagram/domain/instagram_rules.dart';
import 'package:recedit/features/instagram/presentation/controllers/instagram_controller.dart';
import 'package:recedit/features/instagram/presentation/widgets/instagram_card.dart';
import 'package:recedit/features/instagram/presentation/widgets/instagram_settings.dart';
import 'package:recedit/generated/recorder.g.dart';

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

  testWidgets('links a Reel, shows it and forgets it', (tester) async {
    var opened = 0;
    await pump(tester, InstagramCard('project-1', again: () => opened++));
    await press(tester, find.text('Already on Instagram? Add its link'));
    await tester.enterText(
      find.byType(TextField).last,
      'https://www.instagram.com/reel/ABCdef123/',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Already on Instagram'), findsOneWidget);
    await press(tester, find.byTooltip('More'));
    await press(tester, find.text('Publish again…'));
    expect(opened, 1);
    await press(tester, find.byTooltip('More'));
    await press(tester, find.text('Forget it here (the Reel stays)'));
    expect(instagram.post, null);
    expect(find.text('Already on Instagram'), findsNothing);
  });
}
