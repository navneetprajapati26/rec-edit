import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/youtube/domain/youtube_rules.dart';
import 'package:recedit/features/youtube/presentation/controllers/youtube_controller.dart';
import 'package:recedit/features/youtube/presentation/screens/youtube_screen.dart';
import 'package:recedit/features/youtube/presentation/widgets/youtube_link_card.dart';
import 'package:recedit/features/youtube/presentation/widgets/youtube_settings.dart';
import 'package:recedit/features/youtube/presentation/widgets/youtube_thumbnail_dialog.dart';
import 'package:recedit/generated/recorder.g.dart';

class FakeYouTube extends Fake implements YouTubeApi {
  bool hasClient = true, connected = true, canRead = true, canEdit = true;
  int channelReads = 0;
  Duration accountDelay = Duration.zero;
  final times = <(String, int)>[];
  YouTubeChannel? channel;
  int signInCancels = 0, uploadCancels = 0;
  Object? failure;
  YouTubeLink? link;
  String? thumbnailProblem;
  final thumbnails = <(String, String)>[];
  Completer<YouTubeUpload?>? pending;
  Completer<void>? signIn;
  final opened = <(YouTubePage, String?)>[];
  final uploads = <(String, YouTubeVideo, ExportOptions)>[];
  YouTubeProgress progress = YouTubeProgress(
    stage: YouTubeStage.rendering,
    fraction: .25,
  );

  @override
  Future<void> setYouTubePublishTime(String videoId, int publishAtMs) async =>
      times.add((videoId, publishAtMs));

  @override
  Future<YouTubeAccount> youTubeAccount() async {
    if (accountDelay > Duration.zero) await Future<void>.delayed(accountDelay);
    return YouTubeAccount(
      hasClient: hasClient,
      connected: connected,
      canRead: connected && canRead,
      canEdit: connected && canEdit,
    );
  }

  @override
  Future<YouTubeChannel> youTubeChannel() async {
    channelReads++;
    if (failure case final error?) throw error;
    return channel!;
  }

  @override
  Future<YouTubeAccount> chooseYouTubeClient() async {
    if (failure case final error?) throw error;
    hasClient = true;
    return youTubeAccount();
  }

  @override
  Future<YouTubeAccount> connectYouTube() async {
    await signIn?.future;
    canEdit = canRead = connected = signInCancels == 0;
    return youTubeAccount();
  }

  @override
  Future<void> cancelYouTubeSignIn() async {
    signInCancels++;
    signIn?.complete();
  }

  @override
  Future<YouTubeAccount> disconnectYouTube() async {
    connected = false;
    return youTubeAccount();
  }

  @override
  Future<YouTubeUpload?> uploadToYouTube(
    String projectId,
    YouTubeVideo video,
    ExportOptions options,
  ) async {
    uploads.add((projectId, video, options));
    if (failure case final error?) throw error;
    if (pending case final answer?) return answer.future;
    return YouTubeUpload(
      videoId: 'abc',
      channel: 'My channel',
      visibility: video.visibility,
      publishAtMs: video.publishAtMs,
      thumbnail: thumbnailProblem == null,
      thumbnailProblem: thumbnailProblem,
    );
  }

  @override
  Future<YouTubeLink?> youTubeLink(String projectId) async => link;

  @override
  Future<void> setYouTubeLink(String projectId, String? videoId) async =>
      link = videoId == null ? null : YouTubeLink(videoId: videoId);

  @override
  Future<bool> sendYouTubeThumbnail(String projectId, String videoId) async {
    if (failure case final error?) throw error;
    thumbnails.add((projectId, videoId));
    return true;
  }

  @override
  Future<YouTubeProgress> youTubeProgress() async => progress;

  @override
  Future<void> cancelYouTubeUpload() async {
    uploadCancels++;
    pending?.complete(null);
  }

  @override
  Future<void> openYouTubePage(YouTubePage page, String? videoId) async =>
      opened.add((page, videoId));
}

class FakeProjects extends Fake implements ProjectApi {
  final saved = <String>[];

  /// The saved texts for each platform, newest last.
  final texts = <String?>[];

  @override
  Future<void> setPublishTexts(String id, String? json) async =>
      texts.add(json);

  @override
  Future<List<FrameSample>> sampleFrames(
    String id,
    String editJson,
    String source,
    List<int> times,
    int width,
    int height,
    bool png,
    double quality,
    bool measure,
  ) async => [];

  @override
  Future<String?> getProjectThumbnailPath(String projectId) async => '';

  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {}
  @override
  Future<void> saveProject() async {}
  @override
  Future<String> thumbnail(String id, int timeMs, int generation) async => '';
  @override
  Future<String> updateProjectMetadata(
    String id,
    String? name,
    String? description,
    List<String>? tags,
  ) async {
    saved.add('${name ?? description ?? tags}');
    return '{}';
  }
}

EditorController editorWith({
  String name = 'My tutorial',
  int duration = 60000,
  bool thumbnail = false,
}) => EditorController(FakeProjects(), {
  'id': 'project-1',
  'name': name,
  'description': 'What you learn.',
  'tags': ['flutter', 'screen recording'],
  if (thumbnail) 'customThumbnailPath': 'Media/Thumbnails/a.png',
  'duration': duration,
  'width': 1920,
  'height': 1080,
  'fps': 30.0,
  'channels': 1,
  'flattened': false,
  'layers': <String, dynamic>{},
  'edit': {
    'ranges': [
      if (duration > 0) [0, duration],
    ],
    'layout': builtins()[tutorial],
    'volume': 1.0,
    'muted': false,
  },
});

void main() {
  late FakeYouTube youTube;
  setUp(() => youTube = FakeYouTube());

  group('rules', () {
    test('accept what YouTube accepts', () {
      expect(
        youTubeProblem('a' * 100, 'b' * 5000, ['x' * 249, 'y' * 250]),
        null,
      );
      expect(youTubeProblem('Title', '', []), null);
    });

    test('explain what it refuses', () {
      expect(youTubeProblem('  ', '', []), contains('title'));
      expect(youTubeProblem('a' * 101, '', []), contains('101'));
      expect(youTubeProblem('a', 'b' * 5001, []), contains('description'));
      expect(youTubeProblem('a <b>', '', []), contains('title'));
      expect(youTubeProblem('a', '1 > 2', []), contains('description'));
      expect(youTubeProblem('a', '', ['x' * 250, 'y' * 250]), contains('501'));
    });

    test('find the video in a link', () {
      for (final link in [
        'https://www.youtube.com/watch?v=abc_-123XYZ&t=5s',
        'youtu.be/abc_-123XYZ?si=x',
        ' https://youtube.com/shorts/abc_-123XYZ ',
        'https://studio.youtube.com/video/abc_-123XYZ/edit',
      ]) {
        expect(youTubeVideoId(link), 'abc_-123XYZ', reason: link);
      }
      for (final link in [
        '',
        'hello world',
        'https://example.com/watch?v=abc_-123XYZ',
        'https://notyoutube.com/watch?v=abc_-123XYZ',
        'https://www.youtube.com/@channel',
        'https://www.youtube.com/watch?v=short',
      ]) {
        expect(youTubeVideoId(link), null, reason: link);
      }
    });

    test('a schedule must lie in the future', () {
      final now = DateTime.now();
      String? at(Duration offset) =>
          youTubeProblem('a', '', [], publishAt: now.add(offset));
      expect(at(const Duration(minutes: -1)), contains('future'));
      expect(at(const Duration(hours: 1)), null);
    });

    test('count tags like YouTube', () {
      expect(youTubeTagsLength([]), 0);
      expect(youTubeTagsLength(['one', 'two']), 7);
      expect(youTubeTagsLength(['one two']), 9);
    });
  });

  group('Settings', () {
    Future<void> settings(WidgetTester tester, {bool visible = true}) =>
        tester.pumpWidget(
          ProviderScope(
            overrides: [youTubeApiProvider.overrideWithValue(youTube)],
            child: MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: visible ? const YouTubeSettings() : null,
                ),
              ),
            ),
          ),
        );

    Future<void> press(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('guides the setup, then connects and disconnects', (
      tester,
    ) async {
      youTube
        ..hasClient = false
        ..connected = false;
      await settings(tester);
      await tester.pumpAndSettle();
      expect(find.text('YouTube is not connected'), findsOneWidget);
      for (final label in ['Open Google Cloud', 'Open YouTube Data API']) {
        await press(tester, find.text(label));
      }
      expect(youTube.opened.map((e) => e.$1), [
        YouTubePage.createClient,
        YouTubePage.enableApi,
      ]);

      youTube.failure = PlatformException(
        code: 'This file is not from Google.',
        message: 'MediaFailure',
      );
      await press(tester, find.text('Choose file…'));
      expect(find.text('This file is not from Google.'), findsOneWidget);
      youTube.failure = null;
      await press(tester, find.text('Choose file…'));
      expect(find.text('This file is not from Google.'), findsNothing);

      await press(tester, find.widgetWithText(FilledButton, 'Connect YouTube'));
      expect(find.text('YouTube is connected'), findsOneWidget);
      // The guide stays within reach, but folded.
      expect(find.text('Open Google Cloud'), findsNothing);
      await press(tester, find.text('How to connect YouTube'));
      expect(find.text('Open Google Cloud'), findsOneWidget);

      await press(tester, find.text('Disconnect'));
      expect(
        find.widgetWithText(FilledButton, 'Connect YouTube'),
        findsOneWidget,
      );
    });

    testWidgets('a sign-in survives leaving the page and can be cancelled', (
      tester,
    ) async {
      youTube
        ..connected = false
        ..signIn = Completer();
      await settings(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Connect YouTube'));
      await tester.pump();
      await settings(tester, visible: false);
      await tester.pump();
      await settings(tester);
      await tester.pump();
      expect(find.text('Waiting for Google'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(youTube.signInCancels, 1);
      expect(
        find.widgetWithText(FilledButton, 'Connect YouTube'),
        findsOneWidget,
      );
    });

    testWidgets('fits a narrow window', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      youTube
        ..hasClient = false
        ..connected = false;
      await settings(tester);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('The YouTube page', () {
    final edited = <String>[];
    setUp(edited.clear);
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [youTubeApiProvider.overrideWithValue(youTube)],
          child: MaterialApp(
            home: Scaffold(
              body: YouTubeScreen(projects: {'p2'}, onEdit: edited.add),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    YouTubeChannelVideo video(String title, YouTubeVisibility kind, int? at) =>
        YouTubeChannelVideo(
          videoId: title,
          title: title,
          visibility: kind,
          publishAtMs: at,
          views: 1,
          projectIds: title == 'Second' ? ['trashed', 'p2'] : [],
        );

    setUp(
      () => youTube.channel = YouTubeChannel(
        id: 'UC1',
        title: 'My channel',
        handle: '@mine',
        subscribers: 1230,
        views: 99000,
        videoCount: 1,
        videos: [
          video('Third', YouTubeVisibility.scheduled, 1800000000000),
          video('Second', YouTubeVisibility.scheduled, 1799000000000),
          video('Out', YouTubeVisibility.everyone, null),
        ],
      ),
    );

    testWidgets('shows the channel and what comes next first', (tester) async {
      await open(tester);
      expect(find.text('1,230'), findsOneWidget);
      expect(find.text('99,000'), findsOneWidget);
      expect(find.text('Public · 1 view'), findsOneWidget);
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('Second'), lessThan(top('Third')));
      expect(top('Third'), lessThan(top('Out')));
      await tester.tap(find.text('Out'));
      await tester.tap(find.text('Open channel'));
      expect(youTube.opened, [
        (YouTubePage.video, 'Out'),
        (YouTubePage.channel, 'UC1'),
      ]);
    });

    testWidgets('opens the project of a video', (tester) async {
      await open(tester);
      await tester.tap(find.text('Edit project'));
      expect(edited, ['p2']);
      expect(youTube.opened, isEmpty);
    });

    testWidgets('moves a scheduled video', (tester) async {
      await open(tester);
      final soon = DateUtils.dateOnly(DateTime.now())
          .add(const Duration(days: 3, hours: 9))
          .millisecondsSinceEpoch;
      youTube.channel!.videos[1].publishAtMs = soon;
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      final button = find.text('Change time').first;
      youTube.canEdit = false;
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('may not change videos yet'), findsOneWidget);
      youTube.canEdit = true;
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(youTube.times, [('Second', soon)]);
      expect(youTube.channelReads, 3);
    });

    testWidgets('a failure does not ask YouTube again and again', (
      tester,
    ) async {
      youTube
        ..failure = PlatformException(code: 'Offline.', message: 'MediaFailure')
        ..accountDelay = const Duration(milliseconds: 300);
      await open(tester);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(youTube.channelReads, 1);
      expect(find.text('Offline.'), findsOneWidget);
    });

    testWidgets('asks an older connection to connect again', (tester) async {
      youTube.canRead = false;
      await open(tester);
      expect(find.text('My channel · @mine'), findsNothing);
      await tester.tap(find.text('Connect again'));
      await tester.pumpAndSettle();
      expect(find.text('My channel · @mine'), findsOneWidget);
    });

    testWidgets('shows an error and tries again', (tester) async {
      youTube.failure = PlatformException(
        code: 'No connection.',
        message: 'MediaFailure',
      );
      await open(tester);
      expect(find.text('No connection.'), findsOneWidget);
      youTube.failure = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('My channel · @mine'), findsOneWidget);
    });

    test('has a button only while connected', () async {
      youTube.connected = false;
      final container = ProviderContainer(
        overrides: [youTubeApiProvider.overrideWithValue(youTube)],
      );
      addTearDown(container.dispose);
      container.listen(youTubeConnectedProvider, (_, _) {});
      container.listen(youTubeProvider, (_, _) {});
      await pumpEventQueue();
      expect(container.read(youTubeConnectedProvider), false);
      await container.read(youTubeProvider.notifier).connect();
      expect(container.read(youTubeConnectedProvider), true);
      await container.read(youTubeProvider.notifier).disconnect();
      expect(container.read(youTubeConnectedProvider), false);
    });
  });

  group('A video on YouTube', () {
    var again = 0;
    setUp(() => again = 0);
    Future<void> open(WidgetTester tester, Widget child) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [youTubeApiProvider.overrideWithValue(youTube)],
          child: MaterialApp(home: Scaffold(body: child)),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('gets the thumbnail of the project', (tester) async {
      final editor = editorWith(thumbnail: true);
      addTearDown(editor.dispose);
      youTube.link = YouTubeLink(videoId: 'abc_-123XYZ');
      await open(tester, YouTubeThumbnailDialog(editor, openSettings: () {}));
      youTube.failure = PlatformException(
        code: 'Not your video.',
        message: 'MediaFailure',
      );
      await tester.tap(find.text('Update thumbnail'));
      await tester.pumpAndSettle();
      expect(find.text('Not your video.'), findsOneWidget);
      youTube.failure = null;
      await tester.tap(find.text('Update thumbnail'));
      await tester.pumpAndSettle();
      expect(youTube.thumbnails, [('project-1', 'abc_-123XYZ')]);
      expect(find.text('Thumbnail updated'), findsOneWidget);
    });

    testWidgets('shows its time while it is scheduled', (tester) async {
      final now = DateTime.now();
      youTube.link = YouTubeLink(
        videoId: 'abc',
        visibility: YouTubeVisibility.scheduled,
        publishAtMs: now.add(const Duration(days: 1)).millisecondsSinceEpoch,
      );
      await open(tester, YouTubeLinkCard('project-1', again: () => again++));
      expect(find.text('Scheduled on YouTube'), findsOneWidget);
      expect(find.text('Already on YouTube'), findsNothing);
      expect(find.textContaining('Public from'), findsOneWidget);
      expect(find.text('Change time'), findsOneWidget);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Upload again…'));
      await tester.pumpAndSettle();
      expect(again, 1);

      youTube.link!.publishAtMs = now.millisecondsSinceEpoch - 1000;
      await tester.pumpWidget(const SizedBox());
      await open(tester, YouTubeLinkCard('project-1', again: () => again++));
      expect(find.text('Already on YouTube'), findsOneWidget);
      expect(find.text('Change time'), findsNothing);
    });

    testWidgets('can be linked, is shown, and can be forgotten', (
      tester,
    ) async {
      await open(tester, YouTubeLinkCard('project-1', again: () => again++));
      await tester.tap(find.textContaining('Add its link'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField),
        'https://youtu.be/abc_-123XYZ',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        find.text('https://www.youtube.com/watch?v=abc_-123XYZ'),
        findsOneWidget,
      );
      await tester.tap(find.text('Open'));
      expect(youTube.opened.single, (YouTubePage.video, 'abc_-123XYZ'));
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Remove link'));
      await tester.pumpAndSettle();
      expect(youTube.link, null);
      expect(find.textContaining('Add its link'), findsOneWidget);
    });
  });
}
