import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/platform/platform_selection.dart';
import 'package:recedit/core/workspace/workspace.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/domain/track_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/editor/presentation/screens/editor_screen.dart';
import 'package:recedit/features/editor/presentation/widgets/assets_panel.dart';
import 'package:recedit/features/editor/presentation/widgets/export_dialog.dart';
import 'package:recedit/features/mcp/application/integration.dart';
import 'package:recedit/features/mcp/domain/media_catalog.dart';
import 'package:recedit/features/mcp/domain/tools.dart';
import 'package:recedit/features/mcp/presentation/widgets/permissions_dialog.dart';
import 'package:recedit/features/mcp/presentation/widgets/settings.dart';
import 'package:recedit/generated/recorder.g.dart';

const _projectId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _takeId = '10000000-0000-4000-8000-000000000001';
const _screenTrackId = '40000000-0000-4000-8000-000000000001';

class _Api extends ProjectApi {
  MediaFolderInfo? imports = MediaFolderInfo(name: 'AI media', available: true);
  MediaFolderInfo? exports;
  final chosen = <MediaFolder>[], forgotten = <MediaFolder>[];
  final importedPaths = <String>[];
  final voiceRequests = <VoiceRequest>[];
  int assets = 0, importAssetsCalls = 0;
  ExportOptions? exported;

  String _asset(String kind, String label, int durationMs, String origin) {
    final id = '50000000-0000-4000-8000-${'${++assets}'.padLeft(12, '0')}';
    final audio = kind == 'audio';
    return jsonEncode({
      'id': id,
      'kind': kind,
      'label': label,
      'relativeMediaPath': 'Media/Assets/$id.${audio ? 'm4a' : 'mp4'}',
      'absolutePath': '/Users/secret/$id',
      'mediaDurationMs': durationMs,
      'width': audio ? 0 : 1920,
      'height': audio ? 0 : 1080,
      'fps': audio ? 0.0 : 30.0,
      'audioRate': 48000.0,
      'channels': 1,
      'tracks': {
        if (audio) 'audio': {'trackID': 1, 'offsetSec': 0.0},
      },
      'createdAt': 1.0,
      'origin': origin,
    });
  }

  @override
  Future<void> setPreferences(String json) async {}
  @override
  Future<void> saveProject() async {}
  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {}
  @override
  Future<void> previewRanges(String id, String? editJson) async {}
  @override
  Future<String> editorStatus() async => '{}';
  @override
  Future<List<double>> waveform(String id) async => [0.2, 0.5];
  @override
  Future<String> thumbnail(String id, int timeMs, int generation) async =>
      throw StateError('No image');
  @override
  Future<String?> getAssetThumbnail(String p, String a, int timeMs) async =>
      null;

  MediaFolderInfo? _of(MediaFolder folder) =>
      folder == MediaFolder.imports ? imports : exports;

  @override
  Future<MediaFolderInfo?> mediaFolder(MediaFolder folder) async => _of(folder);
  @override
  Future<MediaFolderInfo?> chooseMediaFolder(MediaFolder folder) async {
    chosen.add(folder);
    return exports = MediaFolderInfo(name: 'Finished videos', available: true);
  }

  @override
  Future<void> forgetMediaFolder(MediaFolder folder) async =>
      forgotten.add(folder);

  @override
  Future<List<FolderFile>> importFolderFiles() async => [
    for (final (path, kind) in [
      ('voice/intro.m4a', 'audio'),
      ('voice/outro.m4a', 'audio'),
      ('broll.mp4', 'video'),
      ('logo.png', 'image'),
    ])
      FolderFile(path: path, kind: kind, bytes: 10, modifiedMs: 20),
  ];

  @override
  Future<String> importFolderFile(
    String projectId,
    String path,
    String? label,
    String origin,
  ) async {
    if (path == 'broken.m4a') {
      throw PlatformException(
        code: 'media',
        message: 'Cannot open /Users/secret/AI media/broken.m4a',
      );
    }
    if (path == 'empty.m4a') {
      throw PlatformException(code: 'media', message: 'The file has no sound.');
    }
    importedPaths.add(path);
    return _asset(
      path.endsWith('.m4a') ? 'audio' : 'imported_video',
      label ?? path,
      2000,
      origin,
    );
  }

  @override
  Future<List<String>> importAssets(String projectId) async {
    importAssetsCalls++;
    return [
      _asset('audio', 'Music', 3000, 'imported'),
      _asset('imported_video', 'B-roll', 3000, 'imported'),
    ];
  }

  @override
  Future<List<VoiceInfo>> voices() async => [
    for (final (id, name, language) in [
      ('v.sam', 'Samantha', 'en-US'),
      ('v.daniel', 'Daniel', 'en-GB'),
      ('v.lekha', 'Lekha', 'hi-IN'),
    ])
      VoiceInfo(id: id, name: name, language: language, quality: 'standard'),
  ];

  @override
  Future<String> createVoiceAsset(VoiceRequest request) async {
    if (request.voiceId == 'missing') {
      // What Pigeon makes of a MediaFailure thrown in the Mac app.
      throw PlatformException(
        code: 'No voice has this id. Use list_voices.',
        message: 'MediaFailure',
      );
    }
    voiceRequests.add(request);
    return _asset('audio', request.label ?? 'Voice', 1500, 'ai_generated');
  }

  @override
  Future<String?> exportMovie(ExportOptions options, String filename) async {
    exported = options;
    return null;
  }
}

Json _project() => {
  'version': 3,
  'id': _projectId,
  'name': 'Media demo',
  'media': 'Media/sources.mov',
  'duration': 10000,
  'editedDuration': 10000,
  'width': 1920,
  'height': 1080,
  'fps': 30.0,
  'audioRate': 48000.0,
  'channels': 1,
  'flattened': false,
  'recordingMode': 'screen_only',
  'edit': {
    'ranges': <List<int>>[],
    'layout': builtins()[tutorial]!,
    'volume': 1.0,
    'muted': false,
  },
  'assets': [
    {
      'id': _takeId,
      'kind': 'screen_only',
      'label': 'Take',
      'relativeMediaPath': 'Media/sources.mov',
      'mediaDurationMs': 10000,
      'width': 1920,
      'height': 1080,
      'fps': 30.0,
      'audioRate': 0.0,
      'channels': 0,
      'tracks': {
        'screen': {'trackID': 1, 'offsetSec': 0.0},
      },
      'createdAt': 1.0,
      'origin': 'recorded',
    },
  ],
  'tracks': [
    makeTrack(
      id: _screenTrackId,
      kind: 'video',
      name: 'Screen',
      suggestedRole: 'screen',
      frame: clone(builtins()[tutorial]!['screen'] as Json),
    ),
  ],
  'clips': [
    {
      'id': '20000000-0000-4000-8000-000000000001',
      'assetId': _takeId,
      'trackId': _screenTrackId,
      'sourceRole': 'screen',
      'sourceStartMs': 0,
      'sourceEndMs': 10000,
      'timelineStartMs': 0,
      'timelineEndMs': 10000,
      'label': 'Take',
      'groupId': null,
      'muted': true,
      'volume': 0.0,
      'fitMode': 'fit',
      'layerOverride': null,
      'placeholder': false,
    },
  ],
  'groups': <Json>[],
};

const _capabilities = PlatformCapabilities(
  platform: PlatformKind.macos,
  displayName: 'macOS',
  supportsMediaFolders: true,
  supportsVoiceClips: true,
  supportsLoudness: true,
  screenCapture: true,
  cameraCapture: true,
  microphoneCapture: true,
  simultaneousCapture: true,
  supportedVideoCodecs: ['H.264'],
  supportedAudioCodecs: ['AAC'],
  supportedContainers: ['MP4'],
  supportedExportFormats: ['MP4'],
  h264Encoding: true,
  hevcEncoding: true,
  hardwareAcceleration: true,
  maxRecordingHeight: 2160,
  maxRecordingFps: 30,
  browserStorage: false,
  persistentDirectoryAccess: true,
  embeddedMcpServer: true,
  mcpBridgeAvailable: false,
  backgroundRecordingNote: '',
  webglAvailable: false,
  webCodecsAvailable: false,
  nativeFrameExtraction: true,
  supportsRevealInFileManager: true,
  supportsFileSystemPicker: true,
  supportsOpfs: false,
  supportsIndexedDb: false,
  supportsMediaStore: false,
  supportsLocalNotifications: false,
  supportsMultiClipProjects: true,
  storageLabel: '',
  fileManagerLabel: 'Reveal in Finder',
  disabledReasons: {},
);

void main() {
  late _Api api;
  late EditorController editor;
  late Integration mcp;

  Future<void> open(
    WidgetTester tester, {
    Set<int> allowed = const {0, 2, 22},
    bool automatic = true,
  }) async {
    api = _Api();
    editor = EditorController(api, _project());
    addTearDown(editor.dispose);
    mcp = Integration(Workspace(api));
    addTearDown(mcp.dispose);
    mcp.editor = editor;
    mcp.allowed
      ..clear()
      ..addAll(allowed);
    mcp.ask.clear();
    mcp.automatic = automatic;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            mcp.screen = context;
            return const Scaffold();
          },
        ),
      ),
    );
  }

  /// Runs a tool. Also checks that no response shows where files are.
  Future<Json> call(String name, [Json args = const {}]) async {
    final result = await mcp.invoke('test', name, {
      'projectId': _projectId,
      ...args,
    });
    final text = jsonEncode(result);
    expectSync(text, isNot(contains('/Users/')));
    expectSync(text, isNot(contains('absolutePath')));
    return result;
  }

  Matcher refuses(String text) => throwsA(
    isA<FormatException>().having((e) => e.message, 'message', contains(text)),
  );

  test('Every media tool is described, valid and listed', () {
    expect(mediaToolDescriptions.keys.toSet(), mediaToolNames);
    for (final name in mediaToolNames) {
      expect(descriptions[name], mediaToolDescriptions[name]);
      expect(schema(name)['required'], contains('projectId'));
      expect(mediaResponseFields(name), isNotEmpty);
      expect(mediaToolRights(name), contains(22));
    }
  });

  group('import folder', () {
    testWidgets('files are listed by kind, text and page', (tester) async {
      await open(tester);
      final all = await call('list_import_files');
      expect(all['available'], isTrue);
      expect(all['folder'], 'AI media');
      expect(all['total'], 4);
      expect(all['files'].first, {
        'path': 'voice/intro.m4a',
        'kind': 'audio',
        'bytes': 10,
        'modifiedMs': 20,
      });
      final some = await call('list_import_files', {
        'kind': 'audio',
        'query': 'VOICE',
        'offset': 1,
        'limit': 1,
      });
      expect(some['total'], 2);
      expect([for (final f in some['files']) f['path']], ['voice/outro.m4a']);
    });

    testWidgets('without a folder the client learns what to ask for', (
      tester,
    ) async {
      await open(tester);
      api.imports = null;
      final none = await call('list_import_files');
      expect(none['available'], isFalse);
      expect(none['reason'], contains('Settings → MCP integration'));
      await expectLater(
        call('import_files', {
          'files': [
            {'path': 'broll.mp4'},
          ],
        }),
        refuses('No import folder is approved'),
      );
      api.imports = MediaFolderInfo(name: 'AI media', available: false);
      final gone = await call('list_import_files');
      expect(gone['available'], isFalse);
      expect(gone['reason'], contains('not available'));
    });

    testWidgets('a bad file does not lose the others', (tester) async {
      await open(tester);
      final result = await call('import_files', {
        'origin': 'ai_generated',
        'files': [
          {'path': 'voice/intro.m4a', 'label': 'Intro'},
          {'path': 'broken.m4a'},
          {'path': 'empty.m4a'},
          {'path': '../outside.m4a'},
          {'path': '/Users/secret/other.m4a'},
          {'path': 'broll.mp4'},
        ],
      });
      expect(
        [for (final i in result['imported']) i['asset']['label']],
        ['Intro', 'broll.mp4'],
      );
      expect(result['imported'].first['asset']['origin'], 'ai_generated');
      expect([for (final f in result['failed']) f['index']], [1, 2, 3, 4]);
      expect(
        [for (final f in result['failed']) f['reason']],
        [
          'Could not import this file.',
          'The file has no sound.',
          'Use a relative path from list_import_files.',
          'Use a relative path from list_import_files.',
        ],
      );
      expect(api.importedPaths, ['voice/intro.m4a', 'broll.mp4']);
      expect(editor.assets, hasLength(3));
      expect(editor.clips, hasLength(1), reason: 'nothing was placed');
    });

    testWidgets('placed sounds follow each other on one track', (tester) async {
      await open(tester);
      final result = await call('import_files', {
        'placeAtMs': 1000,
        'volume': .4,
        'trackName': 'Music',
        'files': [
          {'path': 'voice/intro.m4a'},
          {'path': 'broll.mp4'},
          {'path': 'voice/outro.m4a'},
        ],
      });
      final items = result['imported'] as List;
      expect(items[0]['clip']['timelineStartMs'], 1000);
      expect(items[0]['clip']['volume'], .4);
      expect(items[1]['clip'], isNull);
      expect(items[1]['note'], contains('add_clip_to_timeline'));
      expect(items[2]['clip']['timelineStartMs'], 3000);
      expect(items[2]['clip']['trackId'], items[0]['clip']['trackId']);
      expect(editor.tracks.last['name'], 'Music');
    });
  });

  group('voice', () {
    testWidgets('voices are filtered by language', (tester) async {
      await open(tester);
      final english = await call('list_voices', {'language': 'en'});
      expect(
        [for (final v in english['voices']) v['id']],
        ['v.sam', 'v.daniel'],
      );
      final none = await call('list_voices', {'language': 'fr-FR'});
      expect(none['voices'], isEmpty);
      expect(none['reason'], contains('No installed voice'));
    });

    testWidgets('a voice gets its own track in one undo step', (tester) async {
      await open(tester);
      final steps = editor.history.undoStack.length;
      final result = await call('create_voice_clip', {
        'text': ' नमस्ते ',
        'language': 'hi-IN',
        'rate': 1.5,
        'pitch': 1,
        'placeAtMs': 500,
      });
      final request = api.voiceRequests.single;
      expect(request.text, 'नमस्ते');
      expect(request.language, 'hi-IN');
      expect(request.rate, 1.5);
      expect(request.pitch, 1.0);
      expect(result['durationMs'], 1500);
      expect(result['clip']['timelineStartMs'], 500);
      expect(result['clip']['timelineEndMs'], 2000);
      expect(result['revision'], editor.revision);
      final track = trackById(editor.tracks, result['clip']['trackId'])!;
      expect(track['name'], 'Voice');
      expect(track['kind'], 'audio');
      expect(editor.history.undoStack.length, steps + 1);
      editor.undo(false);
      expect(editor.clips, hasLength(1));
      expect(editor.tracks, hasLength(1));
      expect(
        editor.assetById(result['asset']['id']),
        isNotNull,
        reason: 'undo keeps the created file in the assets',
      );
    });

    testWidgets('music under a voice gets a second track', (tester) async {
      await open(tester);
      final voice = await call('create_voice_clip', {
        'text': 'Hello',
        'placeAtMs': 500,
      });
      Future<Json> add(int startMs) => call('add_clip_to_timeline', {
        'assetId': voice['asset']['id'],
        'timelineStartMs': startMs,
        'volume': 0.2,
        'previewOnly': false,
      });
      final voiceTrack = voice['clip']['trackId'];
      // Free time on the voice track is used first.
      final after = await add(5000);
      expect(
        after['changed']['clips']['created'].single['trackId'],
        voiceTrack,
      );
      final under = await add(0);
      final created = under['changed']['tracks']['created'].single;
      expect((created['kind'], created['name']), ('audio', 'Audio'));
      final clip = under['changed']['clips']['created'].single;
      expect(clip['trackId'], created['id']);
      expect((clip['timelineStartMs'], clip['volume']), (0, 0.2));
      // A track the client names is still never swapped for another.
      await expectLater(
        call('add_clip_to_timeline', {
          'assetId': voice['asset']['id'],
          'trackId': voiceTrack,
          'timelineStartMs': 500,
          'previewOnly': false,
        }),
        refuses('Overlapping clips'),
      );
    });

    testWidgets("the Mac app's own error text reaches the client", (
      tester,
    ) async {
      await open(tester);
      await expectLater(
        call('create_voice_clip', {'text': 'Hello', 'voiceId': 'missing'}),
        refuses('No voice has this id'),
      );
    });

    testWidgets('without a position it is only an asset', (tester) async {
      await open(tester, allowed: {0, 22}, automatic: false);
      final result = await call('create_voice_clip', {'text': 'Hello'});
      expect(result['clip'], isNull);
      expect(editor.clips, hasLength(1));
      expect(editor.assets, hasLength(2));
      await expectLater(
        call('create_voice_clip', {'text': 'Hello', 'placeAtMs': 0}),
        refuses('Permission denied'),
      );
      await expectLater(
        call('create_voice_clip', {'text': '   '}),
        refuses('text must not be empty'),
      );
      expect(api.voiceRequests, hasLength(1));
    });

    testWidgets('placing asks once, only while auto-apply is off', (
      tester,
    ) async {
      await open(tester, automatic: false);
      Future<Json> place() =>
          call('create_voice_clip', {'text': 'Hello', 'placeAtMs': 0});

      final refused = expectLater(place(), refuses('Permission denied'));
      await tester.pumpAndSettle();
      expect(find.text('Add a voice clip?'), findsOneWidget);
      expect(api.voiceRequests, isEmpty, reason: 'it asks first');
      await tester.tap(find.text('Reject'));
      await tester.pumpAndSettle();
      await refused;
      expect(editor.assets, hasLength(1));

      final approved = place();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect((await approved)['clip'], isNotNull);
      expect(find.byType(AlertDialog), findsNothing);

      mcp.automatic = true;
      final silent = place();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect((await silent)['clip'], isNotNull);
    });

    testWidgets('an old revision is refused before anything is made', (
      tester,
    ) async {
      await open(tester);
      await expectLater(
        call('create_voice_clip', {'text': 'Hello', 'revision': 99}),
        refuses('Stale revision'),
      );
      expect(api.voiceRequests, isEmpty);
    });
  });

  group('widgets', () {
    Widget app(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

    testWidgets('folders for AI apps can be chosen and removed', (
      tester,
    ) async {
      final api = _Api()
        ..imports = MediaFolderInfo(name: 'AI media', available: false);
      await tester.pumpWidget(app(McpMediaFolders(api)));
      await tester.pumpAndSettle();
      expect(find.text('Folders for AI apps'), findsOneWidget);
      expect(find.text('AI media · Folder not available'), findsOneWidget);
      expect(find.text('No folder'), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);

      await tester.tap(find.text('Choose…').last);
      await tester.pumpAndSettle();
      expect(api.chosen, [MediaFolder.exports]);
      expect(find.text('Finished videos'), findsOneWidget);

      await tester.tap(find.text('Remove').first);
      await tester.pumpAndSettle();
      expect(api.forgotten, [MediaFolder.imports]);
      expect(find.text('No folder'), findsOneWidget);
    });

    testWidgets('settings and permissions say what is asked', (tester) async {
      tester.view
        ..physicalSize = const Size(900, 3000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: [workspaceProvider.overrideWith((_) => Workspace(_Api()))],
      );
      addTearDown(container.dispose);
      final mcp = container.read(integrationProvider);
      Future<void> show(Widget child) async {
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: app(child)),
        );
        await tester.pumpAndSettle();
      }

      await show(const McpSettings());
      final folders = container
          .read(platformBundleProvider)
          .capabilities
          .supportsMediaFolders;
      expect(
        find.text('Folders for AI apps'),
        folders ? findsOneWidget : findsNothing,
      );
      await tester.tap(find.text('Show every tool'));
      await tester.pumpAndSettle();
      expect(mcp.showAllTools, isTrue);

      await show(
        const SizedBox(height: 700, width: 640, child: McpPermissionsPanel()),
      );
      expect(find.text('RECedit will not ask.'), findsNothing);
      expect(
        find.text(
          'Allow also applies edits and starts recordings without asking.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('All permissions/allow')));
      await tester.pumpAndSettle();
      expect(mcp.neverAsks, isTrue);
      expect(find.text('RECedit will not ask.'), findsOneWidget);
    });

    testWidgets('Import media adds every chosen file', (tester) async {
      tester.view
        ..physicalSize = const Size(1600, 1000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _Api();
      final container = ProviderContainer(
        overrides: [workspaceProvider.overrideWith((_) => Workspace(api))],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: EditorScreen({'texture': -1, 'project': _project()}),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('add-asset-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import media'));
      await tester.pumpAndSettle();
      expect(api.importAssetsCalls, 1);
      expect(find.text('Music'), findsOneWidget);
      expect(find.text('B-roll'), findsOneWidget);
      expect(find.text('Audio'), findsWidgets);
      expect(find.byTooltip('Play audio'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Create voice returns text, voice, speed and placement', (
      tester,
    ) async {
      final voices = await _Api().voices();
      VoiceDraft? draft;
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  draft = await showCreateVoiceDialog(context, voices),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final create = find.widgetWithText(FilledButton, 'Create');
      expect(tester.widget<FilledButton>(create).onPressed, isNull);
      await tester.enterText(find.byType(TextField), 'Welcome back');
      await tester.tap(find.text('Add to timeline at playhead'));
      await tester.pump();
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(draft!.text, 'Welcome back');
      expect(draft!.voice.id, 'v.sam');
      expect(draft!.rate, 1);
      expect(draft!.addToTimeline, isFalse);
    });

    testWidgets('export offers loudness and the approved folder', (
      tester,
    ) async {
      final api = _Api()
        ..exports = MediaFolderInfo(name: 'Finished videos', available: true);
      final editor = EditorController(api, _project());
      addTearDown(editor.dispose);
      await tester.pumpWidget(
        app(
          ExportDialog(editor, Workspace(api), -1, capabilities: _capabilities),
        ),
      );
      await tester.pumpAndSettle();
      final loudness = find.text('Even out loudness (-14 LUFS, for YouTube)');
      await tester.ensureVisible(loudness);
      await tester.tap(loudness);
      final folder = find.text('Save in Finished videos without asking');
      await tester.ensureVisible(folder);
      await tester.tap(folder);
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Export'));
      await tester.pumpAndSettle();
      expect(editor.exportConfig['targetLufs'], -14);
      expect(editor.exportConfig['toExportFolder'], isTrue);
      expect(api.exported!.targetLufs, -14);
      expect(api.exported!.toExportFolder, isTrue);
    });
  });
}
