import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/workspace/workspace.dart';
import 'package:recedit/features/editor/domain/commands.dart' show newUuid;
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/domain/track_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/mcp/application/integration.dart';
import 'package:recedit/features/mcp/application/permissions.dart';
import 'package:recedit/features/mcp/domain/catalog.dart';
import 'package:recedit/features/mcp/domain/media_catalog.dart';
import 'package:recedit/features/mcp/domain/tools.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'workspace_helpers.dart';

const _projectId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _takeId = '10000000-0000-4000-8000-000000000001';
const _voiceId = '10000000-0000-4000-8000-000000000002';
const _screenTrack = '40000000-0000-4000-8000-000000000001';
const _audioTrack = '40000000-0000-4000-8000-000000000002';
const _screenClip = '20000000-0000-4000-8000-000000000001';
const _voiceClip = '20000000-0000-4000-8000-000000000002';
const _secondClip = '20000000-0000-4000-8000-000000000003';
const _visualId = '50000000-0000-4000-8000-000000000001';
const _spareId = '10000000-0000-4000-8000-000000000003';
const _groupId = '30000000-0000-4000-8000-000000000001';

class _Api extends ProjectApi {
  String stored = '{}';
  int saves = 0;

  /// While set, preferences load only after it completes.
  Completer<void>? loading;

  /// While set, analyses, pictures and exports wait for it.
  Completer<void>? gate;
  MediaFolderInfo? exports;
  final analyzed = <AudioRequest>[], cancelled = <String>[];
  final sampled = <(Json, List<int>)>[];
  String? exportedPath = '/Users/secret/Movies/Demo.mp4';

  @override
  Future<String> preferences() async {
    await loading?.future;
    return stored;
  }

  @override
  Future<void> setPreferences(String json) async {
    saves++;
    stored = json;
  }

  @override
  Future<List<String>> projects() async => [];
  @override
  Future<String> storage(FolderAction action) async => '{}';
  @override
  Future<void> saveProject() async {}
  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {}
  @override
  Future<void> updateScript(String id, String scriptText) async {}
  @override
  Future<void> previewRanges(String id, String? editJson) async {}
  @override
  Future<void> editorCommand(EditorAction action, double value) async {}
  @override
  Future<void> previewQuality(int height) async {}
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
  @override
  Future<String> manage(String id, LibraryAction action, String name) async =>
      id;
  @override
  Future<MediaFolderInfo?> mediaFolder(MediaFolder folder) async =>
      folder == MediaFolder.exports
      ? exports
      : MediaFolderInfo(name: 'AI media', available: true);
  @override
  Future<List<FolderFile>> importFolderFiles() async => [
    FolderFile(path: 'intro.m4a', kind: 'audio', bytes: 10, modifiedMs: 20),
  ];
  @override
  Future<List<VoiceInfo>> voices() async => [
    VoiceInfo(id: 'v', name: 'Sam', language: 'en-US', quality: 'default'),
  ];

  @override
  Future<List<QuietSection>> analyzeAudio(AudioRequest request) async {
    analyzed.add(request);
    await gate?.future;
    return [
      QuietSection(
        start: 2000,
        end: 5000,
        duration: 3000,
        dbfs: -60,
        cutStart: 2200,
        cutEnd: 4800,
      ),
    ];
  }

  @override
  Future<SpeechResult> analyzeSpeech(SpeechRequest request) async {
    await gate?.future;
    return SpeechResult(
      available: true,
      locale: 'en-US',
      segments: [
        SpeechSegment(start: 0, end: 1500, text: 'Hello'),
        SpeechSegment(start: 5000, end: 6000, text: 'again'),
      ],
    );
  }

  @override
  Future<double> analysisProgress(String operation) async => .5;
  @override
  Future<double> speechProgress(String operation) async => .5;
  @override
  Future<void> cancelAnalysis(String operation) async =>
      cancelled.add(operation);
  @override
  Future<void> cancelSpeech(String operation) async => cancelled.add(operation);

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
  ) async {
    sampled.add((jsonDecode(editJson), times));
    await gate?.future;
    return [
      for (final t in times)
        FrameSample(
          image: base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
          ),
          width: 64,
          height: 36,
          actualMs: t,
          change: 0,
        ),
    ];
  }

  @override
  Future<String> beginVisualUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
    String? label,
  ) async => 'upload';
  @override
  Future<int> appendVisualChunk(String id, int offset, Uint8List chunk) async =>
      offset + chunk.length;
  @override
  Future<void> abortVisualUpload(String uploadId) async {}
  @override
  Future<String> beginThumbnailUpload(String p, String type, int bytes) async =>
      'upload';
  @override
  Future<int> appendThumbnailChunk(String id, int at, Uint8List chunk) async =>
      at + chunk.length;
  @override
  Future<void> abortThumbnailUpload(String uploadId) async {}

  String _imported(String label) => jsonEncode({
    ..._asset(newUuid(), 'audio', 2000),
    'label': label,
    'absolutePath': '/Users/secret/$label',
  });
  @override
  Future<String> importFolderFile(
    String projectId,
    String path,
    String? label,
    String origin,
  ) async => _imported(path);
  @override
  Future<String> createVoiceAsset(VoiceRequest request) async =>
      _imported('voice');
  @override
  Future<String> commitAssetUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? scriptBeatRef,
    String? transcriptRef,
    String? replaceClipId,
  ) async => jsonEncode({'asset': jsonDecode(_imported('upload'))});

  @override
  Future<String> commitVisualUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? transcriptRef,
  ) async => jsonEncode({
    'id': _visualId,
    'label': 'Diagram',
    'relativeMediaPath': 'Media/Visuals/$_visualId.mp4',
    'absolutePath': '/Users/secret/$_visualId.mp4',
    'mediaDurationMs': 1000,
    'width': 1920,
    'height': 1080,
    'fps': 30.0,
    'origin': origin,
  });
  @override
  Future<String> commitThumbnailUpload(String uploadId) async => jsonEncode({
    'customThumbnailPath': 'Media/Thumbnails/thumbnail.png',
  });
  @override
  Future<String> setThumbnailFromAsset(String projectId, String assetId) =>
      commitThumbnailUpload(assetId);
  @override
  Future<String> createAiPlaceholder(
    String projectId,
    String label,
    int durationMs,
    int width,
    int height,
    String? prompt,
    String? scriptBeatRef,
    String? transcriptRef,
  ) async => jsonEncode({
    ..._asset(newUuid(), 'ai_placeholder', durationMs),
    'relativeMediaPath': null,
    'tracks': <String, dynamic>{},
    'origin': 'placeholder',
  });

  @override
  Future<String?> exportMovie(ExportOptions options, String name) async {
    await gate?.future;
    return exportedPath;
  }

  @override
  Future<String> exportMetadata() async =>
      jsonEncode({'path': exportedPath, 'bytes': 12, 'duration': 10000});
}

Json _recording() => {
  'version': 1,
  'id': _projectId,
  'name': 'Demo',
  'duration': 10000,
  'width': 1920,
  'height': 1080,
  'channels': 1,
  'audioRate': 48000.0,
  'fps': 30,
  'flattened': false,
  'edit': {
    'layout': builtins()[tutorial],
    'ranges': [
      [0, 10000],
    ],
    'volume': 1.0,
    'muted': false,
  },
};

Json _asset(String id, String kind, int ms) => {
  'id': id,
  'kind': kind,
  'label': kind,
  'relativeMediaPath': 'Media/Assets/$id.${kind == 'audio' ? 'm4a' : 'mp4'}',
  'mediaDurationMs': ms,
  'width': kind == 'audio' ? 0 : 1920,
  'height': kind == 'audio' ? 0 : 1080,
  'fps': kind == 'audio' ? 0.0 : 30.0,
  'audioRate': 48000.0,
  'channels': kind == 'audio' ? 1 : 0,
  'tracks': {
    kind == 'audio' ? 'audio' : 'video': {'trackID': 1, 'offsetSec': 0.0},
  },
  'createdAt': 1.0,
  'origin': 'imported',
};

Json _clip(
  String id,
  String asset,
  String track,
  String role,
  int start,
  int end, {
  int source = 0,
  String? group,
}) => {
  'id': id,
  'assetId': asset,
  'trackId': track,
  'sourceRole': role,
  'sourceStartMs': source,
  'sourceEndMs': source + end - start,
  'timelineStartMs': start,
  'timelineEndMs': end,
  'label': role,
  'groupId': group,
  'muted': role != 'audio',
  'volume': role == 'audio' ? 1.0 : 0.0,
  'fitMode': 'fit',
  'layerOverride': null,
  'placeholder': false,
};

/// Two clips of one take and a voice under them. Like every project with clips
/// it has no source ranges, and its sound is in assets.
Json _clips({List<Json>? clips}) {
  final list =
      clips ??
      [
        _clip(_screenClip, _takeId, _screenTrack, 'video', 0, 6000),
        _clip(
          _secondClip,
          _takeId,
          _screenTrack,
          'video',
          6000,
          10000,
          source: 20000,
          group: _groupId,
        ),
        _clip(
          _voiceClip,
          _voiceId,
          _audioTrack,
          'audio',
          0,
          10000,
          group: _groupId,
        ),
      ];
  final tracks = [
    makeTrack(
      id: _screenTrack,
      kind: 'video',
      name: 'Screen',
      suggestedRole: 'screen',
      frame: clone(builtins()[tutorial]!['screen'] as Json),
    ),
    makeTrack(
      id: _audioTrack,
      kind: 'audio',
      name: 'Voice',
      suggestedRole: 'audio',
    ),
  ];
  return {
    ..._recording(),
    'version': 3,
    'channels': 0,
    'edit': {..._recording()['edit'] as Json, 'ranges': <dynamic>[]},
    'tracks': tracks,
    'clips': list,
    'groups': [
      if (clips == null)
        {
          'id': _groupId,
          'name': 'Part two',
          'clipIds': [_secondClip, _voiceClip],
          'createdAt': 1.0,
        },
    ],
    'assets': [
      _asset(_takeId, 'imported_video', 60000),
      _asset(_voiceId, 'audio', 600000),
      _asset(_spareId, 'audio', 1000),
    ],
  };
}

/// Fails for every declared field of [value] that has another type.
void _matches(Object? value, Json rule, String at, List<String> problems) {
  final type = rule['type'];
  final types = type is List ? type : [type];
  final fits = types.any(
    (t) => switch (t) {
      'null' => value == null,
      'object' => value is Map,
      'array' => value is List,
      'string' => value is String,
      'boolean' => value is bool,
      'integer' => value is int,
      'number' => value is num,
      _ => true,
    },
  );
  if (!fits) {
    problems.add('$at: $value is not $types');
    return;
  }
  if (value is! Map || rule['properties'] is! Map) return;
  for (final MapEntry(:key, value: field)
      in (rule['properties'] as Map).entries) {
    if (value.containsKey(key)) {
      _matches(value[key], Json.from(field), '$at.$key', problems);
    }
  }
}

final _refusesNow = throwsA(isA<FormatException>());
Matcher _refuses(String text) =>
    throwsA(isA<FormatException>().having((e) => e.message, 'message', contains(text)));

void main() {
  late _Api api;
  late Integration m;
  late EditorController e;

  /// A window with [project] open, as in the app.
  Future<void> open(WidgetTester tester, Json project) async {
    api = _Api();
    m = workspaceContainer(api).read(mcpProvider.notifier).service;
    e = EditorController(api, project);
    addTearDown(e.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            m.screen = context;
            return const Scaffold();
          },
        ),
      ),
    );
    m.editor = e;
  }

  Future<Json> call(String name, [Json args = const {}]) => m.invoke(
    'test',
    name,
    {
      if ((schema(name)['properties'] as Map).containsKey('projectId'))
        'projectId': _projectId,
      ...args,
    },
  );

  /// Runs [name] until it asks, and presses [answer].
  Future<Json> answer(
    WidgetTester tester,
    String name,
    Json args,
    String button,
  ) async {
    final result = call(name, args);
    unawaited(result.then<void>((_) {}, onError: (_) {}));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
    return result;
  }

  group('Saved access', () {
    test('comes back in the next session', () async {
      final api = _Api();
      final first = workspaceContainer(api);
      await first.read(workspaceProvider.notifier).reload();
      final one = first.read(mcpProvider.notifier).service;
      one.notifier.allowAllPermissions();
      expect(one.access.neverAsks, isTrue);
      one.notifier.state = one.access.copyWith(
        library: true,
        activeScope: false,
        authorized: {'p1'},
      );
      one.notifier.setShowAllTools(true);
      first.dispose();

      final second = workspaceContainer(api);
      final two = second.read(mcpProvider.notifier).service;
      expect(two.access.neverAsks, isFalse);
      await second.read(workspaceProvider.notifier).reload();
      expect(two.access.neverAsks, isTrue);
      expect(two.access.library, isTrue);
      expect(two.access.activeScope, isFalse);
      expect(two.access.showAllTools, isTrue);
      expect(two.access.authorized, {'p1'});
      expect(two.access.running, isFalse, reason: 'the server never starts itself');

      two.notifier.setAccess([14], McpAccess.ask);
      expect(two.access.automatic, isFalse);
      final saved = jsonDecode(api.stored)['mcpAccess'] as Json;
      expect(saved['rights']['Export video'], 'ask');
      expect(saved['automatic'], isFalse);
    });

    test('is not overwritten before it is loaded', () async {
      final api = _Api()..loading = Completer();
      api.stored = jsonEncode({
        'mcpAccess': {
          'rights': {'Export video': 'allow', 'Modify audio': 'allow'},
          'library': true,
        },
      });
      final w = workspaceContainer(api);
      final m = w.read(mcpProvider.notifier).service;
      final loaded = w.read(workspaceProvider.notifier).reload();
      m.notifier.setAccess([11], McpAccess.off);
      m.notifier.update();
      expect(api.saves, 0);

      api.loading!.complete();
      await loaded;
      expect(m.access.accessOf(11), McpAccess.off, reason: 'chosen while loading');
      expect(m.access.accessOf(14), McpAccess.allow);
      expect(m.access.library, isTrue);
      final saved = jsonDecode(api.stored)['mcpAccess'] as Json;
      expect(saved['rights']['Modify audio'], 'off');
      expect(saved['rights']['Export video'], 'allow');
    });

    test('with damaged values never allows more', () async {
      for (final damaged in [
        'text',
        7,
        {'rights': 'all', 'automatic': 'yes', 'library': 1, 'projects': 'x'},
        {
          'rights': {
            for (final name in rights) name: 'ALLOW',
            'Unknown permission': 'allow',
          },
          'automatic': true,
          'projects': [1, null],
        },
      ]) {
        final api = _Api()..stored = jsonEncode({'mcpAccess': damaged});
        final w = workspaceContainer(api);
        final m = w.read(mcpProvider.notifier).service;
        await w.read(workspaceProvider.notifier).reload();
        expect(
          m.access.allowed.difference(McpState.defaultAllowed),
          isEmpty,
          reason: '$damaged',
        );
        expect(m.access.accessOf(4), McpAccess.off);
        expect(m.access.accessOf(15), McpAccess.off);
        expect(m.access.automatic, isFalse);
        expect(m.access.library, isFalse);
        expect(m.access.authorized, isEmpty);
        w.dispose();
      }
    });

    test('automatic needs Apply timeline changes', () {
      final m = workspaceContainer(_Api()).read(mcpProvider.notifier).service;
      m.notifier.setAutomatic(true);
      expect(m.access.automatic, isFalse);
      m.notifier.setAccess([4], McpAccess.allow);
      m.notifier.setAutomatic(true);
      expect(m.access.automatic, isTrue);
      m.notifier.resetPermissions();
      expect(m.access.automatic, isFalse);
    });
  });

  group('Questions', () {
    testWidgets('are never asked when everything is allowed', (tester) async {
      await open(tester, _recording());
      m.notifier.allowAllPermissions();
      final recorded = <String>[];
      m.recorder = (name, _) async {
        recorded.add(name);
        return {'status': 'recording'};
      };
      Future<Json> call(String name, [Json args = const {}]) async {
        final result = m.invoke('test', name, {
          if (!name.startsWith('start_')) 'projectId': _projectId,
          ...args,
        });
        unawaited(result.then<void>((_) {}, onError: (_) {}));
        await tester.pump();
        await tester.pump();
        expect(find.byType(AlertDialog), findsNothing, reason: '$name asked');
        return result;
      }

      final plan = await call('execute_edit_plan', {
        'commands': [
          {'action': 'trim_start', 'durationMs': 1000},
        ],
      });
      await call('apply_edit_plan', {'proposalId': plan['proposalId']});
      expect(e.duration, 9000);
      await call('trim_end', {'durationMs': 1000, 'previewOnly': false});
      expect(e.duration, 8000);
      final cut = await call('remove_ranges', {
        'ranges': [
          {'start': 0, 'end': 500},
        ],
      });
      await call('apply_edits', {'proposalId': cut['proposalId']});
      expect(e.duration, 7500);
      await call('undo_edit');
      expect(e.duration, 8000);
      await call('redo_edit');
      expect(e.duration, 7500);
      await call('start_preview');
      await call('start_recording');
      expect(recorded, ['start_preview', 'start_recording']);
    });

    testWidgets('are asked for edits and recording when automatic is off', (
      tester,
    ) async {
      await open(tester, _recording());
      m.notifier.allowAllPermissions();
      m.notifier.setAutomatic(false);
      m.recorder = (name, _) async => {'status': 'recording'};
      await call('trim_video', {'start': 0, 'end': 5000});
      final rejected = expectLater(
        call('apply_edits', {'proposalId': e.proposal!.id}),
        _refuses('Permission denied. The user rejected'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reject'));
      await tester.pumpAndSettle();
      await rejected;
      expect(e.duration, 10000);
      await answer(tester, 'apply_edits', {
        'proposalId': e.proposal!.id,
      }, 'Approve');
      expect(e.duration, 5000);
      expect(m.access.automatic, isFalse, reason: 'Approve counts once');

      final recording = call('start_recording');
      await tester.pumpAndSettle();
      expect(find.text('Always allow'), findsNothing);
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect((await recording)['status'], 'recording');

      // Applying edits without asking does not cover recordings.
      m.notifier.setAutomatic(true);
      m.notifier.setAccess({21}, McpAccess.off);
      m.notifier.setAutomatic(true);
      expect(m.access.automatic, isTrue);
      await answer(tester, 'start_recording', {}, 'Approve');

      // One question is enough when the permission is asked as well.
      m.notifier.setAccess({15}, McpAccess.ask);
      final asked = call('start_recording');
      await tester.pumpAndSettle();
      expect(find.text('Always allow'), findsNothing);
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect((await asked)['status'], 'recording');
    });

    testWidgets('expire while a hidden window draws nothing', (tester) async {
      await open(tester, _recording());
      m.notifier.setAccess({0}, McpAccess.ask);
      Object? error;
      unawaited(
        call('get_timeline').then<void>((_) {}, onError: (e) => error = e),
      );
      // Time passes without a frame, so the dialog is never built.
      await tester.binding.delayed(const Duration(seconds: 109));
      expect(error, isNull);
      await tester.binding.delayed(const Duration(seconds: 2));
      expect('$error', contains('did not answer'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      m.notifier.setAccess({0}, McpAccess.allow);
      expect(await call('get_timeline'), isNotEmpty);
    });

    testWidgets('Always allow sets and saves that permission', (tester) async {
      await open(tester, _recording());
      final result = await answer(tester, 'mute_audio', {
        'previewOnly': true,
      }, 'Always allow');
      expect(result['changed'], {'muted': true});
      expect(m.access.accessOf(11), McpAccess.allow);
      expect(m.access.automatic, isFalse);
      final saved = jsonDecode(api.stored)['mcpAccess'] as Json;
      expect(saved['rights']['Modify audio'], 'allow');
      await call('mute_audio', {'previewOnly': true});
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('Always allow on an edit turns automatic on', (tester) async {
      await open(tester, _recording());
      m.notifier.setAccess([4], McpAccess.allow);
      await call('trim_video', {'start': 0, 'end': 5000});
      await answer(tester, 'apply_edits', {
        'proposalId': e.proposal!.id,
      }, 'Always allow');
      expect(e.duration, 5000);
      expect(m.access.automatic, isTrue);
      expect(jsonDecode(api.stored)['mcpAccess']['automatic'], isTrue);
      await call('undo_edit');
      expect(e.duration, 10000);
    });

    testWidgets('reject other calls, and a change meanwhile rejects the call', (
      tester,
    ) async {
      await open(tester, _recording());
      m.notifier.setAccess([4], McpAccess.allow);
      await call('trim_video', {'start': 0, 'end': 5000});
      final apply = call('apply_edits', {'proposalId': e.proposal!.id});
      final refused = expectLater(apply, _refusesNow);
      await tester.pumpAndSettle();
      await expectLater(
        call('get_active_project'),
        _refuses('waiting for the user'),
      );
      m.notifier.update();
      await tester.tap(find.text('Always allow'));
      await tester.pumpAndSettle();
      await refused;
      expect(e.duration, 10000);
      // The queue is free again.
      expect((await call('get_active_project'))['project'], isNotNull);
    });

    testWidgets('a denied call says what to change', (tester) async {
      await open(tester, _recording());
      m.notifier.setAccess([14], McpAccess.off);
      await expectLater(
        call('export_video'),
        _refuses('Export video is off for AI apps. Ask the user to set it'),
      );
    });
  });

  group('Several calls', () {
    testWidgets('wait in order, and only so many of them', (tester) async {
      await open(tester, _recording());
      m.notifier.allowAllPermissions();
      api.gate = Completer();
      final done = <String>[];
      final first = call('get_video_frame', {
        'timestampMs': 0,
      }).then((_) => done.add('frame'));
      final waiting = [
        for (var i = 0; i < Integration.maxWaiting; i++)
          call('get_current_playhead').then((_) => done.add('$i')),
      ];
      await expectLater(
        call('get_current_playhead'),
        _refuses('Try again in a few seconds'),
      );
      expect(done, isEmpty);
      api.gate!.complete();
      await Future.wait([first, ...waiting]);
      expect(done, [
        'frame',
        for (var i = 0; i < Integration.maxWaiting; i++) '$i',
      ]);
    });

    testWidgets('give up after a minute', (tester) async {
      await open(tester, _recording());
      m.notifier.allowAllPermissions();
      api.gate = Completer();
      final first = call('get_video_frame', {'timestampMs': 0});
      final late = expectLater(
        call('get_current_playhead'),
        _refuses('still in progress'),
      );
      await tester.pump(Integration.maxWait);
      await late;
      api.gate!.complete();
      await first;
    });

    testWidgets('check permissions when they start, not when they queue', (
      tester,
    ) async {
      await open(tester, _recording());
      m.notifier.allowAllPermissions();
      api.gate = Completer();
      final first = expectLater(
        call('get_video_frame', {'timestampMs': 0}),
        _refusesNow,
      );
      final second = expectLater(
        call('mute_audio'),
        _refuses('Permission denied. Modify audio is off'),
      );
      await tester.pump();
      m.notifier.setAccess([11], McpAccess.off);
      api.gate!.complete();
      await first;
      await second;
    });
  });

  group('Operations', () {
    testWidgets('queue, stay readable and can be cancelled', (tester) async {
      await open(tester, _recording());
      m.notifier.allowAllPermissions();
      api.gate = Completer();
      final running = await call('analyze_silence');
      final queued = await call('analyze_speech');
      final extra = await call('suggest_silence_cuts');
      expect(running['state'], 'running');
      expect(queued['state'], 'queued');
      Future<Json> status(Json job) =>
          call('get_operation_status', {'operationId': job['operationId']});
      expect((await status(queued))['state'], 'queued');
      expect(
        (await call('cancel_operation', {
          'operationId': extra['operationId'],
        }))['state'],
        'cancelled',
      );
      api.gate!.complete();
      await tester.pump(const Duration(seconds: 1));
      final silence = await status(running);
      expect(silence['state'], 'completed');
      expect(silence['progress'], 1);
      final speech = await status(queued);
      expect(speech['state'], 'completed');
      expect(speech['result']['requestedMs'], 10000);
      expect(speech['result']['coveredMs'], 2500);
      expect(speech['result']['partial'], isFalse);
      expect((await status(extra))['state'], 'cancelled');
      final transcript = await call('get_transcript');
      expect(transcript['requestedMs'], 10000);
      expect(transcript['coveredMs'], 2500);
      expect(transcript['partial'], isFalse);
    });

    testWidgets('of clients stop when their access ends', (tester) async {
      await open(tester, _recording());
      m.notifier.allowAllPermissions();
      api.gate = Completer();
      final running = await call('analyze_silence');
      final queued = await call('analyze_speech');
      m.notifier.setActiveScope(false);
      expect(e.jobById(running['operationId'])!.state, 'cancelled');
      expect(e.jobById(queued['operationId'])!.state, 'cancelled');
      expect(api.cancelled, [running['operationId']]);
      api.gate!.complete();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('exports report their own progress and no path', (
      tester,
    ) async {
      await open(tester, _recording());
      m.notifier.allowAllPermissions();
      api.gate = Completer();
      final started = await call('export_video');
      expect(started['state'], 'saving');
      final id = {'operationId': started['operationId']};
      expect((await call('get_operation_status', id))['state'], 'saving');
      api.gate!.complete();
      await tester.pump(const Duration(seconds: 1));
      e.progress = .4; // The polled value lags behind.
      for (final result in [
        await call('get_export_progress'),
        await call('get_export_result'),
        await call('get_operation_status', id),
      ]) {
        expect(result['state'], 'completed');
        expect(result['progress'], 1.0);
        expect(jsonEncode(result), isNot(contains('/Users/')));
      }
    });

    testWidgets('export settings take loudness and an approved folder', (
      tester,
    ) async {
      await open(tester, _recording());
      m.notifier.allowAllPermissions();
      final set = await call('set_export_configuration', {'targetLufs': -14});
      expect(set['targetLufs'], -14);
      expect(
        (await call('set_export_configuration', {
          'targetLufs': null,
        }))['targetLufs'],
        isNull,
      );
      await expectLater(
        call('set_export_configuration', {'targetLufs': -40}),
        _refusesNow,
      );
      await expectLater(
        call('set_export_configuration', {'destination': 'folder'}),
        _refuses('Ask the user to choose one'),
      );
      expect(e.exportConfig['toExportFolder'], isFalse);
      api.exports = MediaFolderInfo(name: 'Videos', available: true);
      final folder = await call('set_export_configuration', {
        'destination': 'folder',
      });
      expect(folder['destination'], 'folder');
      expect(e.exportConfig['toExportFolder'], isTrue);
    });
  });

  group('Projects with clips', () {
    testWidgets('trim, cut ranges and silence on the whole timeline', (
      tester,
    ) async {
      await open(tester, _clips());
      m.notifier.allowAllPermissions();
      final before = jsonEncode(e.edit);
      final cut = await call('remove_ranges', {
        'ranges': [
          {'start': 5000, 'end': 7000},
        ],
      });
      expect((cut['beforeMs'], cut['afterMs']), (10000, 8000));
      await call('apply_edits', {'proposalId': cut['proposalId']});
      expect(e.duration, 8000);
      await call('undo_edit');
      expect(jsonEncode(e.edit), before);

      final plan = await call('execute_edit_plan', {
        'commands': [
          {'action': 'trim_start', 'durationMs': 1000},
          {'action': 'mute_audio'},
          {'action': 'remove_silence'},
        ],
      });
      expect(plan['beforeMs'], 10000);
      expect(
        [for (final c in plan['commands']) (c['beforeMs'], c['afterMs'])],
        [(10000, 9000), (9000, 9000), (9000, 6400)],
      );
      expect(plan['afterMs'], 6400);
      expect(api.analyzed.single.assetId, _voiceId);
      expect(jsonEncode(e.edit), before);
      await call('apply_edit_plan', {'proposalId': plan['proposalId']});
      expect(e.duration, 6400);
      await call('undo_edit');
      expect(jsonEncode(e.edit), before);
    });

    testWidgets('remove silence from a voice with only a camera', (
      tester,
    ) async {
      final project = _clips();
      for (final c in project['clips'] ?? project['edit']['clips']) {
        if (c['sourceRole'] != 'audio') c['sourceRole'] = 'camera';
      }
      await open(tester, project);
      m.notifier.allowAllPermissions();
      final plan = await call('execute_edit_plan', {
        'commands': [
          {'action': 'remove_silence'},
        ],
      });
      expect(plan['afterMs'], lessThan(10000));
    });

    testWidgets('are inspected in edited and source time', (tester) async {
      await open(tester, _clips());
      m.notifier.allowAllPermissions();
      await call('get_before_after_frame', {'timestampMs': 7000});
      final [(before, sourceTimes), (_, editedTimes)] = api.sampled;
      expect(sourceTimes, [21000]);
      expect(editedTimes, [7000]);
      expect(before['clips'].single['sourceEndMs'], 60000);

      await call('seek_to_timestamp', {
        'timestampMs': 21000,
        'timelineMode': 'original',
        'assetId': _takeId,
      });
      expect(e.position, 7000);
      await expectLater(
        call('seek_to_timestamp', {
          'timestampMs': 50000,
          'timelineMode': 'original',
          'assetId': _takeId,
        }),
        _refuses('not on the timeline'),
      );

      await call('analyze_silence');
      await tester.pump(const Duration(seconds: 1));
      final pause = await call('inspect_silence');
      expect(pause['section']['edited'], [2000, 5000]);
      await call('analyze_speech');
      await tester.pump(const Duration(seconds: 1));
      final said = await call('get_transcript');
      expect(said['segments'].last['editedStartMs'], 5000);
      expect(said['segments'].last['assetId'], _voiceId);
    });
  });

  testWidgets('an audio asset goes on an audio track by itself', (
    tester,
  ) async {
    await open(tester, _clips());
    m.notifier.allowAllPermissions();
    Future<Json> add([Json args = const {}]) => call('add_clip_to_timeline', {
      'assetId': _spareId,
      'timelineStartMs': 10000,
      ...args,
    });
    final added = await add({'previewOnly': false});
    expect(added['clip']['sourceRole'], 'audio');
    expect(added['clip']['trackId'], _audioTrack);
    expect(added['createdIds'], [added['clip']['id']]);
    expect((added['beforeMs'], added['afterMs']), (10000, 11000));
    expect(e.duration, 11000);
    await expectLater(add({'sourceRole': 'video'}), _refuses('no video stream'));
    final listed = await call('list_project_assets');
    expect(
      [for (final a in listed['assets']) a['kind']],
      ['imported_video', 'audio', 'audio'],
    );
  });

  group('Tools', () {
    test('an argument that does not exist is named', () {
      expect(
        () => validate({'projectId': 'p', 'bogus': 1}, {
          'type': 'object',
          'properties': {
            'projectId': {'type': 'string'},
          },
          'required': ['projectId'],
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            // The web bridge looks for the first two words.
            'Invalid arguments: "bogus" is not accepted. Allowed: projectId.',
          ),
        ),
      );
    });

    testWidgets('an edit answers with only what changed', (tester) async {
      String id(int i) =>
          '20000000-0000-4000-8000-${'${i + 100}'.padLeft(12, '0')}';
      await open(
        tester,
        _clips(
          clips: [
            for (var i = 0; i < 200; i++)
              _clip(
                id(i),
                _takeId,
                _screenTrack,
                'video',
                i * 200,
                i * 200 + 200,
              ),
          ],
        ),
      );
      m.notifier.allowAllPermissions();
      final edit = {'clipId': id(3), 'label': 'Intro'};
      final compact = await call('update_clip', edit);
      expect(compact['changed'], {
        'clips': {
          'updated': [
            {'id': id(3), 'label': 'Intro'},
          ],
        },
      });
      expect(jsonEncode(compact).length, lessThan(2000));
      final full = await call('update_clip', {...edit, 'detail': 'full'});
      expect(full['previousClips'], hasLength(200));
      expect(full['proposedClips'], hasLength(200));

      final trimmed = await call('trim_start', {'durationMs': 200});
      final clips = trimmed['changed']['clips'] as Json;
      expect(clips['removed'], [id(0)]);
      expect(clips['updated'], hasLength(50));
      expect(clips['updatedCount'], 199);
      expect(jsonEncode(trimmed).length, lessThan(12000));
    });

    testWidgets('are few by default, and the others can be found', (
      tester,
    ) async {
      await open(tester, _recording());
      expect(coreTools.difference(descriptions.keys.toSet()), isEmpty);
      expect(coreTools, containsAll(mediaToolNames));
      expect(coreTools.length, inInclusiveRange(35, 45));
      final caps = await call('get_available_capabilities');
      expect(caps['tools'], unorderedEquals(coreTools));
      expect(caps['toolCount'], descriptions.length);
      expect(caps['moreTools'], contains('find_tools'));
      m.notifier.setShowAllTools(true);
      expect(
        (await call('get_available_capabilities'))['tools'],
        hasLength(descriptions.length),
      );
      final found = await call('find_tools', {'query': 'group clips'});
      final List tools = found['tools'];
      expect(tools.length, inInclusiveRange(1, 10));
      final group = tools.firstWhere((t) => t['name'] == 'group_clips');
      expect(group['description'], isNotEmpty);
      expect(group['inputSchema'], schema('group_clips'));
    });

    testWidgets('call_tool follows the rules of the tool it runs', (
      tester,
    ) async {
      await open(tester, _recording());
      Future<Json> run(String name, [Json args = const {}]) =>
          call('call_tool', {
            'name': name,
            'arguments': {'projectId': _projectId, ...args},
          });
      expect((await run('get_undo_history'))['undo'], 0);
      expect(m.access.activity.first, contains('get_undo_history'));
      m.notifier.setAccess([11], McpAccess.off);
      await expectLater(
        run('mute_audio'),
        _refuses('Permission denied. Modify audio is off'),
      );
      await expectLater(
        run('set_audio_volume', {'volume': 7}),
        _refuses('Invalid volume'),
      );
      await expectLater(run('nothing'), _refuses('Unknown tool'));
      await expectLater(run('call_tool'), _refusesNow);
      await expectLater(
        call('call_tool', {
          'name': 'get_undo_history',
          'arguments': {'projectId': 'another'},
        }),
        _refuses('unauthorized'),
      );
    });

    testWidgets('answer as their response schema says', (tester) async {
      await open(tester, _recording());
      final problems = <String>{}, checked = <String>{};
      final errors = <String, Object>{};
      await tester.runAsync(() async {
        for (final project in [_recording, _clips]) {
          for (final tool in descriptions.keys) {
            for (final analyzed in [false, true]) {
              final api = _Api();
              final container = workspaceContainer(api);
              final m = container.read(mcpProvider.notifier).service
                ..notifier.allowAllPermissions()
                ..screen = tester.element(find.byType(Scaffold))
                ..close = () async {}
                ..recorder = (name, _) async => {
                  'devices': name.startsWith('get_available_')
                      ? <Json>[]
                      : <String, dynamic>{},
                };
              final e = EditorController(api, project());
              m.editor = e;
              if (tool != 'begin_visual_upload') {
                m.activeUploads['upload'] = _projectId;
              }
              Future<Json> invoke(String name, Json args) =>
                  m.invoke('test', name, args);
              if (analyzed) {
                e.analyze({});
                e.analyzeSpeech({});
                await Future<void>.delayed(const Duration(milliseconds: 5));
              }
              final snapshot = await invoke('create_project_snapshot', {
                'projectId': _projectId,
                'name': 'Before',
              });
              final rule = schema(tool);
              final Json known = {
                'projectId': _projectId,
                'clipId': _screenClip,
                'clipIds': [_screenClip, _voiceClip],
                'assetId': _takeId,
                'trackId': _screenTrack,
                'groupId': _groupId,
                'snapshotId': snapshot['id'],
                'otherId': snapshot['id'],
                'operationId': e.operation?.id ?? 'none',
                'name': tool == 'call_tool' ? 'get_timeline' : tutorial,
                'arguments': {'projectId': _projectId},
                'uploadId': 'upload',
                'offset': 0,
                'expectedBytes': 3,
                'dataBase64': 'AAAA',
                'paths': ['intro.m4a'],
                'direction': 'left',
                'commands': [
                  {'action': 'mute_audio'},
                ],
                'changes': {'canvas': <String, dynamic>{}},
                'ranges': [
                  {'start': 1000, 'end': 2000},
                ],
                'timestamps': [0, 1000],
                'timestampMs': 1000,
                'timelineStartMs': tool.contains('visual') ? 0 : 12000,
                'splitMs': 1000,
                'start': 1000,
                'end': 2000,
                'startMs': 1000,
                'endMs': 2000,
                'durationMs': 1000,
                'index': 0,
                'color': '#101828',
                'text': 'Hello there.',
                'query': 'clip',
                'label': 'Label',
                'tags': ['demo'],
                'kind': 'video',
                'volume': .5,
                'height': 1080,
                'zoom': 1,
                'speed': 1,
              };
              final Map props = rule['properties'];
              final required = List<String>.from(rule['required']);
              // Steps that must come first, and arguments of one tool.
              Future<void> before(String name, [Json args = const {}]) =>
                  invoke(name, {'projectId': _projectId, ...args});
              try {
                switch (tool) {
                  case 'apply_edit_plan':
                    known['proposalId'] = (await invoke('trim_start', {
                      'projectId': _projectId,
                      'durationMs': 500,
                    }))['proposalId'];
                  case 'preview_edits' || 'apply_edits':
                    known['proposalId'] = (await invoke('trim_video', {
                      'projectId': _projectId,
                      'start': 0,
                      'end': 5000,
                    }))['proposalId'];
                  case 'undo_edit' || 'redo_edit':
                    await before('mute_audio', {'previewOnly': false});
                    if (tool == 'redo_edit') await before('undo_edit');
                  case 'update_marker' || 'remove_marker':
                    await before('add_marker', {
                      'timestampMs': 1000,
                      'previewOnly': false,
                    });
                    known['markerId'] = e.edit['markers'].first['id'];
                  case 'update_asset_folder' || 'delete_asset_folder':
                    known['folderId'] = (await invoke('create_asset_folder', {
                      'projectId': _projectId,
                      'name': 'Music',
                      'previewOnly': false,
                    }))['folder']['id'];
                  case 'split_at_playhead':
                    e.seek(1000);
                  case 'ripple_delete':
                    e.markIn = 1000;
                    e.markOut = 2000;
                  case 'delete_asset':
                    known['assetId'] = _spareId;
                  case 'place_visual_clip' || 'propose_visual_plan':
                    await before('import_visual_clip', {
                      'mimeType': 'video/mp4',
                      'dataBase64': 'AAAA',
                    });
                  case 'update_visual_clip' || 'remove_visual_clip':
                    await before('import_visual_clip', {
                      'mimeType': 'video/mp4',
                      'dataBase64': 'AAAA',
                    });
                    await before('place_visual_clip', {
                      'clipId': _visualId,
                      'timelineStartMs': 0,
                      'previewOnly': false,
                    });
                  case 'set_thumbnail_from_asset':
                    final image = {
                      ...e.assets.first,
                      'id': '90000000-0000-4000-8000-000000000009',
                      'kind': 'image',
                    };
                    e.edit['assets'] = [...e.assets, image];
                    known['assetId'] = image['id'];
                  case 'commit_thumbnail_upload':
                    known['uploadId'] =
                        (await invoke('begin_thumbnail_upload', {
                          'projectId': _projectId,
                          'mimeType': 'image/png',
                          'expectedBytes': 3,
                        }))['uploadId'];
                  case 'reveal_exported_video':
                    await before('export_video');
                    await Future<void>.delayed(const Duration(milliseconds: 5));
                }
              } catch (error) {
                errors['$tool (setup)'] = error;
              }
              if (tool.contains('visual')) known['clipId'] = _visualId;
              if (tool.contains('layout_preset')) {
                known['newName'] = 'Mine 2';
                if (presetWrites.contains(tool) &&
                    !{
                      'set_default_layout_preset',
                      'duplicate_layout_preset',
                    }.contains(tool)) {
                  known['name'] = 'Mine';
                  if (tool != 'save_current_layout_as_preset') {
                    await m.workspace.preset('Mine', e.currentPreset());
                  }
                }
              }
              final extra = switch (tool) {
                'update_track' => {'name': 'Front'},
                'update_group' => {'name': 'Front'},
                'update_clip' => {'label': 'Front'},
                'update_asset' => {'label': 'Front'},
                'update_asset_folder' => {'name': 'Voices'},
                'delete_track' => {'deleteClips': true},
                'save_current_layout_as_preset' => {'name': 'Mine'},
                'set_webcam_size' => {'width': 300},
                'restore_project_snapshot' => {'previewOnly': true},
                'import_files' => {
                  'files': [
                    {'path': 'intro.m4a'},
                  ],
                },
                'batch_create_placeholders' => {
                  'placeholders': [
                    {'label': 'Slot', 'durationMs': 1000},
                  ],
                },
                'propose_visual_plan' => {
                  'clips': [
                    {'clipId': _visualId, 'timelineStartMs': 0},
                  ],
                },
                'call_tool' => {'arguments': known['arguments']},
                'update_publish_texts' => {
                  'linkedIn': {'text': 'Hello.'},
                },
                _ => const <String, dynamic>{},
              };
              for (final detail in [null, 'full']) {
                final args = <String, dynamic>{
                  for (final key in required)
                    if (known.containsKey(key))
                      key: known[key]
                    else if ((props[key] as Map)['enum'] case final List all)
                      key: all.first
                    else if ((props[key] as Map)['type'] == 'boolean')
                      key: true,
                  ...extra,
                  if (detail != null && props.containsKey('detail'))
                    'detail': detail,
                };
                try {
                  final result = await invoke(tool, args);
                  checked.add(tool);
                  final found = <String>[];
                  _matches(
                    // Pictures travel beside the structured result.
                    jsonDecode(jsonEncode({...result}..remove('_images'))),
                    responseSchema(tool),
                    tool,
                    found,
                  );
                  problems.addAll(found);
                  if (jsonEncode(result).contains('/Users/')) {
                    problems.add('$tool returns a host path');
                  }
                } catch (error) {
                  // Not every tool can work with these fakes.
                  errors[tool] = error;
                }
              }
              container.dispose();
              e.dispose();
            }
          }
        }
      });
      expect(problems, isEmpty);
      // These need a running export, a removed range or a file dialog.
      expect(
        descriptions.keys.toSet().difference(checked),
        {'cancel_export', 'restore_removed_range', 'set_background_image'},
        reason: '$errors',
      );
    });
  });
}
