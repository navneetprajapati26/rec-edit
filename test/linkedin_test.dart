import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/widgets/brand_logo.dart';
import 'package:recedit/features/linkedin/domain/linkedin_rules.dart';
import 'package:recedit/features/linkedin/presentation/controllers/linkedin_controller.dart';
import 'package:recedit/features/linkedin/presentation/widgets/linkedin_card.dart';
import 'package:recedit/features/linkedin/presentation/widgets/linkedin_settings.dart';
import 'package:recedit/generated/recorder.g.dart';

const link =
    'https://www.linkedin.com/feed/update/urn:li:ugcPost:7123456789012345678/';

class FakeLinkedIn extends Fake implements LinkedInApi {
  bool hasApp = true, connected = true;
  int? expiresMs;
  Object? failure;
  String? thumbnailProblem;
  LinkedInPost? post;
  Completer<LinkedInPost?>? pending;
  Completer<void>? signIn;
  int cancels = 0, signInCancels = 0;
  final opened = <LinkedInPage>[];
  final sent = <(String, LinkedInDraft, ExportOptions)>[];
  var progress = LinkedInProgress(
    stage: LinkedInStage.rendering,
    fraction: .25,
  );

  @override
  Future<LinkedInAccount> linkedInAccount() async => LinkedInAccount(
    hasApp: hasApp,
    connected: connected,
    name: connected ? 'Jo Doe' : null,
    expiresMs: expiresMs,
  );

  @override
  Future<LinkedInAccount> enterLinkedInApp() async {
    if (failure case final error?) throw error;
    hasApp = true;
    return linkedInAccount();
  }

  @override
  Future<LinkedInAccount> connectLinkedIn() async {
    await signIn?.future;
    connected = signInCancels == 0;
    return linkedInAccount();
  }

  @override
  Future<void> cancelLinkedInSignIn() async {
    signInCancels++;
    signIn?.complete();
  }

  @override
  Future<LinkedInAccount> disconnectLinkedIn() async {
    connected = false;
    return linkedInAccount();
  }

  @override
  Future<LinkedInPost?> postToLinkedIn(
    String projectId,
    LinkedInDraft draft,
    ExportOptions options,
  ) async {
    sent.add((projectId, draft, options));
    if (failure case final error?) throw error;
    if (pending case final answer?) return answer.future;
    return post = LinkedInPost(
      url: link,
      name: 'Jo Doe',
      publishedMs: 1,
      thumbnailProblem: thumbnailProblem,
    );
  }

  @override
  Future<LinkedInProgress> linkedInProgress() async => progress;

  @override
  Future<void> cancelLinkedInUpload() async {
    cancels++;
    pending?.complete(null);
  }

  @override
  Future<LinkedInPost?> linkedInPost(String projectId) async => post;

  @override
  Future<void> setLinkedInPost(String projectId, String? url) async =>
      post = url == null ? null : LinkedInPost(url: url);

  @override
  Future<void> openLinkedInPage(LinkedInPage page, String? url) async =>
      opened.add(page);
}

void main() {
  late FakeLinkedIn linkedIn;
  setUp(() => linkedIn = FakeLinkedIn());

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
        overrides: [linkedInApiProvider.overrideWithValue(linkedIn)],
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
    test('make a text from the project', () {
      expect(
        linkedInText(' Title ', 'About', ['flutter', 'screen recording', '!']),
        'Title\n\nAbout\n\n#flutter #screenrecording',
      );
      expect(
        '#'
            .allMatches(
              linkedInText('', '', [for (var i = 0; i < 9; i++) 'tag$i']),
            )
            .length,
        suggestedHashtags,
      );
    });

    test('explain what LinkedIn refuses', () {
      String? check(String text, [int ms = 60000]) =>
          linkedInProblem(text, durationMs: ms);
      expect(check(''), null);
      expect(check('a' * 3000), null);
      expect(check('a' * 3001), contains('3000'));
      expect(check('', 2999), contains('3 seconds'));
      expect(check('', 3000), null);
      expect(check('', 900001), contains('15 minutes'));
    });

    test('keep the video within the limits', () {
      expect(linkedInHeight(1920, 1080, 2160), 2160);
      expect(linkedInHeight(1080, 1920, 2160), 1080);
      expect(linkedInHeight(1920, 1080, 720), 720);
      expect(linkedInHeight(2400, 1000, 2160), 1440);
      expect(linkedInHeight(2500, 1000, 1080), null);
      expect(linkedInMbps(14, 60000), 14);
      expect(linkedInMbps(80, 60000), 30);
      for (final ms in [200000, 600000, 900000]) {
        expect((linkedInMbps(30, ms) + .192) * ms * 125, lessThan(500000000));
      }
    });
  });

  testWidgets('guides the setup, then connects and disconnects', (
    tester,
  ) async {
    linkedIn
      ..hasApp = false
      ..connected = false;
    await pump(
      tester,
      const SingleChildScrollView(child: LinkedInSettings()),
      size: const Size(320, 800),
    );
    expect(tester.takeException(), null);
    expect(find.text('LinkedIn is not connected'), findsOneWidget);
    expect(find.byType(BrandLogo), findsOneWidget);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'];
        }
        return null;
      },
    );
    for (final label in [
      'Open LinkedIn',
      'Open LinkedIn Developers',
      'Copy the address',
      'Open my LinkedIn apps',
    ]) {
      await press(tester, find.text(label));
    }
    expect(copied, 'http://localhost:47811/');
    expect(linkedIn.opened, [
      LinkedInPage.createPage,
      LinkedInPage.createApp,
      LinkedInPage.apps,
    ]);

    linkedIn.failure = PlatformException(
      code: 'This is not a Client ID.',
      message: 'MediaFailure',
    );
    await press(tester, find.text('Add LinkedIn app…'));
    expect(find.text('This is not a Client ID.'), findsOneWidget);
    linkedIn.failure = null;
    await press(tester, find.text('Add LinkedIn app…'));
    await press(tester, find.widgetWithText(FilledButton, 'Connect LinkedIn'));
    expect(find.text('LinkedIn is connected'), findsOneWidget);
    expect(find.textContaining('Jo Doe'), findsOneWidget);
    expect(find.text('Open LinkedIn'), findsNothing);
    await press(tester, find.text('Disconnect'));
    expect(find.text('Connect your profile'), findsOneWidget);
  });

  testWidgets('a sign-in can be cancelled', (tester) async {
    linkedIn
      ..connected = false
      ..signIn = Completer();
    await pump(tester, const SingleChildScrollView(child: LinkedInSettings()));
    await tester.tap(find.widgetWithText(FilledButton, 'Connect LinkedIn'));
    await tester.pump();
    expect(find.text('Waiting for LinkedIn'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(linkedIn.signInCancels, 1);
    expect(find.text('Connect your profile'), findsOneWidget);
  });

  testWidgets('says when the connection ends and that it has ended', (
    tester,
  ) async {
    linkedIn.expiresMs = DateTime(2027, 3, 3, 12).millisecondsSinceEpoch;
    await pump(tester, const SingleChildScrollView(child: LinkedInSettings()));
    expect(find.textContaining('Until Wed, Mar 3'), findsOneWidget);

    linkedIn.connected = false;
    await tester.pumpWidget(const SizedBox());
    await pump(tester, const SingleChildScrollView(child: LinkedInSettings()));
    expect(find.textContaining('Yours ended on Wed, Mar 3'), findsOneWidget);
    await press(tester, find.widgetWithText(FilledButton, 'Connect LinkedIn'));
    expect(find.text('LinkedIn is connected'), findsOneWidget);
  });

  testWidgets('links a post, shows it and forgets it', (tester) async {
    var opened = 0;
    await pump(tester, LinkedInCard('project-1', again: () => opened++));
    await press(tester, find.text('Already on LinkedIn? Add its link'));
    await tester.enterText(find.byType(TextField).last, link);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Already on LinkedIn'), findsOneWidget);
    await press(tester, find.byTooltip('More'));
    await press(tester, find.text('Post again…'));
    expect(opened, 1);
    await press(tester, find.byTooltip('More'));
    await press(tester, find.text('Forget it here (the post stays)'));
    expect(linkedIn.post, null);
    expect(find.text('Already on LinkedIn'), findsNothing);
  });
}
