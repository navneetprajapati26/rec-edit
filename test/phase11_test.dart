import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/domain/track_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/editor/presentation/widgets/panels.dart';
import 'package:recedit/features/mcp/application/integration.dart';
import 'package:recedit/features/mcp/domain/catalog.dart';
import 'package:recedit/features/mcp/domain/tools.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'workspace_helpers.dart';

const _projectId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _trackId = '99999999-9999-4999-8999-999999999991';
const _assetScreenId = '10000000-0000-4000-8000-000000000001';
const _assetUnusedId = '10000000-0000-4000-8000-000000000002';
const _assetNestedId = '10000000-0000-4000-8000-000000000003';
const _clipScreenId = '20000000-0000-4000-8000-000000000001';
const _folderRootId = '40000000-0000-4000-8000-000000000001';
const _folderChildId = '40000000-0000-4000-8000-000000000002';
const _folderOtherId = '40000000-0000-4000-8000-000000000003';

class _FakePhase11Api extends ProjectApi {
  int _uploadCounter = 0;
  final Map<String, BytesBuilder> _thumbBuffers = {};
  final List<String> deletedAssetIds = [];
  final List<Map<String, dynamic>> metadataUpdates = [];
  final List<String?> publishTexts = [];

  @override
  Future<void> setPublishTexts(String id, String? json) async =>
      publishTexts.add(json);

  String? customThumbPath;
  int clearThumbCalls = 0;
  int exportThumbCalls = 0;
  String? lastExportSuggestedName;

  @override
  Future<void> saveProject() async {}

  @override
  Future<void> previewRanges(String id, String? editJson) async {}

  @override
  Future<String> editorStatus() async => '{}';

  @override
  Future<List<double>> waveform(String id) async => [0.2, 0.4];

  @override
  Future<String> thumbnail(String id, int timeMs, int generation) async =>
      throw StateError('No image');

  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {}

  @override
  Future<void> deleteAsset(String projectId, String assetId) async {
    deletedAssetIds.add(assetId);
  }

  @override
  Future<String> updateProjectMetadata(
    String id,
    String? name,
    String? description,
    List<String>? tags,
  ) async {
    final payload = {
      'id': id,
      'name': name ?? 'Untitled',
      'description': description ?? '',
      'tags': tags ?? <String>[],
      'customThumbnailPath': customThumbPath,
    };
    metadataUpdates.add(payload);
    return jsonEncode(payload);
  }

  @override
  Future<String> beginThumbnailUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
  ) async {
    final id = 'thumb-${++_uploadCounter}';
    _thumbBuffers[id] = BytesBuilder();
    return id;
  }

  @override
  Future<int> appendThumbnailChunk(
    String uploadId,
    int offset,
    Uint8List chunk,
  ) async {
    final buf = _thumbBuffers[uploadId];
    if (buf == null) throw StateError('Unknown uploadId');
    buf.add(chunk);
    return buf.length;
  }

  @override
  Future<String> commitThumbnailUpload(String uploadId) async {
    final buf = _thumbBuffers.remove(uploadId);
    if (buf == null) throw StateError('Unknown uploadId');
    customThumbPath = 'Media/Thumbnails/thumbnail.png';
    return jsonEncode({
      'customThumbnailPath': customThumbPath,
      'hasCustomThumbnail': true,
    });
  }

  @override
  Future<void> abortThumbnailUpload(String uploadId) async {
    _thumbBuffers.remove(uploadId);
  }

  final assetThumbs = <(String, String)>[];

  @override
  Future<String> setThumbnailFromAsset(String projectId, String assetId) async {
    assetThumbs.add((projectId, assetId));
    customThumbPath = 'Media/Thumbnails/thumbnail.png';
    return jsonEncode({'customThumbnailPath': customThumbPath});
  }

  @override
  Future<void> clearProjectThumbnail(String projectId) async {
    clearThumbCalls++;
    customThumbPath = null;
  }

  @override
  Future<String?> getProjectThumbnailPath(String projectId) async => null;

  @override
  Future<String?> exportProjectThumbnail(
    String projectId,
    String suggestedName,
  ) async {
    exportThumbCalls++;
    lastExportSuggestedName = suggestedName;
    return '/tmp/$suggestedName.png';
  }
}

Json _makeAsset(
  String id, {
  String label = 'Asset',
  String? folderId,
  String kind = 'imported_video',
  int durationMs = 5000,
}) => {
  'id': id,
  'kind': kind,
  'label': label,
  'relativeMediaPath': kind == 'ai_placeholder'
      ? null
      : 'Media/Assets/$id.mp4',
  'mediaDurationMs': durationMs,
  'width': 1920,
  'height': 1080,
  'fps': 30.0,
  'audioRate': 48000.0,
  'channels': 2,
  'tracks': <String, Json>{},
  'createdAt': 1700000000.0,
  'origin': kind == 'ai_placeholder' ? 'placeholder' : 'imported',
  'folderId': ?folderId,
};

Json _makeClip(String id, String assetId, {int start = 0, int end = 5000}) => {
  'id': id,
  'assetId': assetId,
  'trackId': _trackId,
  'sourceRole': 'screen',
  'sourceStartMs': 0,
  'sourceEndMs': end - start,
  'timelineStartMs': start,
  'timelineEndMs': end,
  'label': 'Clip',
  'groupId': null,
  'muted': false,
  'volume': 1.0,
  'fitMode': 'fit',
  'layerOverride': null,
  'placeholder': false,
};

Json _makeFolder(String id, String name, {String? parentId}) => {
  'id': id,
  'name': name,
  'parentId': parentId,
  'createdAt': 1700000000.0,
};

Json _makeProject({
  List<Json>? assetFolders,
  List<Json>? assets,
  List<Json>? clips,
  String description = '',
  List<String> tags = const [],
  String? customThumbnailPath,
}) => {
  'version': 3,
  'tracks': [
    makeTrack(id: _trackId, kind: 'video', name: 'Screen', suggestedRole: 'screen'),
  ],
  'id': _projectId,
  'name': 'Phase 11 Tutorial',
  'created': 1700000000.0,
  'modified': 1700000000.0,
  'duration': 5000,
  'editedDuration': 5000,
  'media': '',
  'flattened': false,
  'status': 'ready',
  'width': 1920,
  'height': 1080,
  'fps': 30.0,
  'audioRate': 48000.0,
  'channels': 2,
  'thumbnail': 'thumbnail.jpg',
  'description': description,
  'tags': tags,
  'customThumbnailPath': ?customThumbnailPath,
  'edit': {
    'layout': builtins()[tutorial]!,
    'ranges': <List<int>>[],
    'volume': 1.0,
    'muted': false,
  },
  'assetFolders': assetFolders ?? <Json>[],
  'assets': assets ?? [_makeAsset(_assetScreenId, label: 'Screen Take')],
  'clips': clips ?? [_makeClip(_clipScreenId, _assetScreenId)],
  'groups': <Json>[],
};

void main() {
  group('Asset folder & YouTube metadata validation (edit_model.dart)', () {
    test('accepts valid nested folders and folderId references', () {
      final folders = [
        _makeFolder(_folderRootId, 'B-Roll'),
        _makeFolder(_folderChildId, 'AI Clips', parentId: _folderRootId),
      ];
      final assets = [
        _makeAsset(_assetScreenId, folderId: _folderRootId),
        _makeAsset(_assetUnusedId, folderId: _folderChildId),
      ];
      expect(validateAssetFolders(folders: folders, assets: assets), isNull);
    });

    test('rejects duplicate folder IDs (case-insensitive)', () {
      final folders = [
        _makeFolder(_folderRootId, 'One'),
        _makeFolder(_folderRootId.toUpperCase(), 'Two'),
      ];
      expect(
        validateAssetFolders(folders: folders, assets: const []),
        contains('Duplicate'),
      );
    });

    test('rejects self-parenting and circular parentId chains', () {
      final selfParent = [
        _makeFolder(_folderRootId, 'Loop', parentId: _folderRootId),
      ];
      expect(
        validateAssetFolders(folders: selfParent, assets: const []),
        contains('own parent'),
      );

      final twoCycle = [
        _makeFolder(_folderRootId, 'A', parentId: _folderChildId),
        _makeFolder(_folderChildId, 'B', parentId: _folderRootId),
      ];
      expect(
        validateAssetFolders(folders: twoCycle, assets: const []),
        contains('Circular'),
      );
    });

    test('rejects invalid asset folderId and empty/oversized folder names', () {
      expect(
        validateAssetFolders(
          folders: [_makeFolder(_folderRootId, 'Valid')],
          assets: [_makeAsset(_assetScreenId, folderId: _folderOtherId)],
        ),
        contains('missing folder'),
      );
      expect(
        validateAssetFolders(
          folders: [_makeFolder(_folderRootId, '   ')],
          assets: const [],
        ),
        contains('non-empty'),
      );
      expect(
        validateAssetFolders(
          folders: [_makeFolder(_folderRootId, 'a' * (maxFolderNameBytes + 1))],
          assets: const [],
        ),
        contains('UTF-8'),
      );
    });

    test('deleteAssetFolderFromState supports move_to_root, move_to_parent, reject_if_non_empty, and delete_unreferenced guard', () {
      final folders = [
        _makeFolder(_folderRootId, 'Parent'),
        _makeFolder(_folderChildId, 'Child', parentId: _folderRootId),
      ];
      final assets = [
        _makeAsset(_assetScreenId, folderId: _folderChildId),
        _makeAsset(_assetUnusedId, folderId: _folderChildId),
      ];
      final clips = [_makeClip(_clipScreenId, _assetScreenId)];

      // move_to_root keeps all assets and moves them to null.
      final movedRoot = deleteAssetFolderFromState(
        folders: folders,
        assets: assets,
        clips: clips,
        folderId: _folderChildId,
        onNonEmpty: 'move_to_root',
      );
      expect(movedRoot.folders.length, 1);
      expect(movedRoot.deletedAssetIds, isEmpty);
      expect(movedRoot.assets.every((a) => a['folderId'] == null), isTrue);

      // move_to_parent moves contained assets to Parent.
      final movedParent = deleteAssetFolderFromState(
        folders: folders,
        assets: assets,
        clips: clips,
        folderId: _folderChildId,
        onNonEmpty: 'move_to_parent',
      );
      expect(
        movedParent.assets.every((a) => a['folderId'] == _folderRootId),
        isTrue,
      );

      // reject_if_non_empty throws when folder has assets.
      expect(
        () => deleteAssetFolderFromState(
          folders: folders,
          assets: assets,
          clips: clips,
          folderId: _folderChildId,
          onNonEmpty: 'reject_if_non_empty',
        ),
        throwsFormatException,
      );

      // delete_unreferenced refuses when a contained asset is referenced by a clip.
      expect(
        () => deleteAssetFolderFromState(
          folders: folders,
          assets: assets,
          clips: clips,
          folderId: _folderRootId,
          onNonEmpty: 'delete_unreferenced',
        ),
        throwsFormatException,
      );

      // delete_unreferenced succeeds when none of the subtree assets are referenced.
      final unrefAssets = [_makeAsset(_assetUnusedId, folderId: _folderChildId)];
      final deleted = deleteAssetFolderFromState(
        folders: folders,
        assets: unrefAssets,
        clips: const [],
        folderId: _folderRootId,
        onNonEmpty: 'delete_unreferenced',
      );
      expect(deleted.folders, isEmpty);
      expect(deleted.assets, isEmpty);
      expect(deleted.deletedAssetIds, [_assetUnusedId]);
    });

    test('normalizes tags case-insensitively and validates thumbnail paths', () {
      expect(
        normalizeProjectTags([' Flutter ', 'flutter', 'Dart', '', 'DART', 'macOS']),
        ['Flutter', 'Dart', 'macOS'],
      );
      expect(isValidThumbnailRelativePath('Media/Thumbnails/thumbnail.png'), isTrue);
      expect(isValidThumbnailRelativePath('Media/Thumbnails/cover.jpg'), isTrue);
      expect(isValidThumbnailRelativePath('Media/Thumbnails/cover.webp'), isTrue);
      expect(isValidThumbnailRelativePath('../secret.png'), isFalse);
      expect(isValidThumbnailRelativePath('Media/Thumbnails/../a.png'), isFalse);
      expect(isValidThumbnailRelativePath('/abs/path.png'), isFalse);
      expect(isValidThumbnailRelativePath('Media/Thumbnails/a.exe'), isFalse);
    });

    test('backward-compatible v1 -> v3 migration defaults folders, description, and tags', () {
      final legacyV1 = {
        'version': 1,
        'id': _projectId,
        'name': 'Old Tutorial',
        'created': 1700000000.0,
        'modified': 1700000000.0,
        'duration': 5000,
        'editedDuration': 5000,
        'media': 'Media/sources.mov',
        'flattened': false,
        'status': 'ready',
        'width': 1920,
        'height': 1080,
        'fps': 30.0,
        'audioRate': 48000.0,
        'channels': 2,
        'trackIDs': {'screen': 1, 'camera': 2, 'audio': 3},
        'trackOffsets': {'screen': 0.0, 'camera': 0.0, 'audio': 0.0},
        'edit': {
          'layout': builtins()[tutorial]!,
          'ranges': [[0, 5000]],
          'volume': 1.0,
          'muted': false,
        },
      };
      final migrated = migrateProjectToV3(legacyV1);
      expect(migrated['version'], 3);
      expect(migrated['assetFolders'], isEmpty);
      expect(migrated['description'], '');
      expect(migrated['tags'], isEmpty);
      expect(validateProject(migrated), isNull);
    });
  });

  group('SourceBrowser focused Project tab', () {
    testWidgets('removes old sections and copies title, description, and tags', (
      tester,
    ) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map;
            copied.add(args['text'] as String);
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      final api = _FakePhase11Api();
      final project = _makeProject(
        description: 'Learn Flutter + Swift in 10 minutes.',
        tags: ['flutter', 'swift', 'macos'],
      );
      final editor = EditorController(api, project);
      addTearDown(editor.dispose);

      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 1200,
              child: SourceBrowser(
                editor,
                (_) {},
                assetsPanel: const SizedBox.shrink(),
                initialTab: 1,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Removed legacy sections must NOT be present.
      expect(find.text('Display'), findsNothing);
      expect(find.text('Webcam'), findsNothing);
      expect(find.text('Microphone'), findsNothing);
      expect(find.text('Layout presets'), findsNothing);
      expect(find.text('Find projects'), findsNothing);

      // Focused YouTube metadata sections must be present.
      expect(find.text('Download'), findsOneWidget);
      expect(find.text('Title'), findsOneWidget);
      expect(find.text('Description'), findsOneWidget);
      expect(find.text('Tags'), findsOneWidget);
      expect(find.text('flutter'), findsOneWidget);
      expect(find.text('swift'), findsOneWidget);
      expect(find.text('macos'), findsOneWidget);

      // Tap Title Copy, Description Copy, and Tags Copy all.
      expect(find.text('Copy'), findsNWidgets(2));
      await tester.tap(find.text('Copy').first);
      await tester.pump();
      expect(find.text('Copied'), findsOneWidget);
      await tester.tap(find.text('Copy').first);
      await tester.pump();
      await tester.tap(find.text('Copy all'));
      await tester.pump();

      expect(copied, [
        'Phase 11 Tutorial',
        'Learn Flutter + Swift in 10 minutes.',
        'flutter, swift, macos',
      ]);
      expect(tester.takeException(), isNull);
    });
  });

  group('Phase 11 MCP tools', () {
    late _FakePhase11Api api;
    late EditorController editor;
    late Integration integration;

    setUp(() {
      api = _FakePhase11Api();
      final project = _makeProject(
        assetFolders: [_makeFolder(_folderRootId, 'B-Roll')],
        assets: [
          _makeAsset(_assetScreenId, label: 'Screen Take'),
          _makeAsset(_assetUnusedId, label: 'Unused Clip', folderId: _folderRootId),
          _makeAsset(_assetNestedId, label: 'Nested Clip', folderId: _folderRootId),
        ],
        clips: [_makeClip(_clipScreenId, _assetScreenId)],
        description: 'Initial desc',
        tags: ['intro'],
      );
      editor = EditorController(api, project);
      integration = workspaceContainer(api).read(mcpProvider.notifier).service
        ..editor = editor;
      integration.notifier.state = integration.access.copyWith(
        allowed: {...integration.access.allowed, 0, 2, 13, 22},
        ask: {},
      );
    });

    tearDown(() {
      editor.dispose();
    });

    test('all 13 new MCP tools are registered with valid schemas', () {
      const expectedTools = [
        'list_asset_folders',
        'create_asset_folder',
        'update_asset_folder',
        'delete_asset_folder',
        'update_asset',
        'delete_asset',
        'update_project_metadata',
        'begin_thumbnail_upload',
        'append_thumbnail_chunk',
        'commit_thumbnail_upload',
        'abort_thumbnail_upload',
        'set_project_thumbnail',
        'set_thumbnail_from_asset',
        'clear_project_thumbnail',
      ];
      for (final name in expectedTools) {
        expect(descriptions.containsKey(name), isTrue, reason: 'missing $name');
        final s = schema(name);
        expect(s['type'], 'object');
        expect(s['additionalProperties'], isFalse);
        expect(responseSchema(name)['type'], 'object');
      }
      expect(extraTools.containsAll(expectedTools), isTrue);
    });

    test('each platform gets its own text, and nothing is published', () async {
      Future<Map<String, dynamic>> write(Map<String, dynamic> args) =>
          integration.invoke('Test', 'update_publish_texts', {
            'projectId': _projectId,
            ...args,
          });
      final texts = {
        'youTube': {
          'title': 'For YouTube',
          'tags': ['one', 'One', 'two'],
        },
        'instagram': {'caption': 'For Instagram'},
        'linkedIn': {'text': 'For LinkedIn'},
      };
      final preview = await write(texts);
      expect(preview['preview'], isTrue);
      expect(preview['proposed']['instagram']['caption'], 'For Instagram');
      expect(api.publishTexts, isEmpty);
      expect(editor.project['publishTexts'], null);

      await write({...texts, 'previewOnly': false});
      expect(jsonDecode(api.publishTexts.single!), {
        'youTube': {
          'title': 'For YouTube',
          'tags': ['one', 'two'],
        },
        'instagram': {'caption': 'For Instagram'},
        'linkedIn': {'text': 'For LinkedIn'},
      });
      final read = await integration.invoke('Test', 'get_project_metadata', {
        'projectId': _projectId,
      });
      expect(read['publishTexts']['youTube']['title'], 'For YouTube');
      expect(read['publishTexts']['linkedIn']['text'], 'For LinkedIn');
      // Written by nobody, so it still follows the project.
      expect(
        read['publishTexts']['youTube']['description'],
        editor.project['description'] ?? '',
      );

      final problem = await write({
        'instagram': {'caption': List.filled(31, '#a').join(' ')},
      });
      expect(problem['problems'].keys, contains('instagram'));
      await write({
        'useProjectText': ['youTube', 'instagram', 'linkedIn'],
        'previewOnly': false,
      });
      expect(api.publishTexts.last, null);
      await expectLater(write({}), throwsFormatException);
      await expectLater(
        write({
          ...texts,
          'revision': editor.revision + 1,
        }),
        throwsFormatException,
      );
    });

    test('folder CRUD and asset move/update/delete enforce previewOnly and clip guards', () async {
      // list_asset_folders
      final listed = await integration.invoke('Test', 'list_asset_folders', {
        'projectId': _projectId,
      });
      expect(listed['count'], 1);
      expect(listed['rootAssetCount'], 1);
      expect((listed['folders'] as List).first['itemCount'], 2);

      // create_asset_folder defaults to previewOnly: true
      final createPreview = await integration.invoke('Test', 'create_asset_folder', {
        'projectId': _projectId,
        'name': 'Graphics',
      });
      expect(createPreview['preview'], isTrue);
      expect(editor.assetFolders.length, 1);

      // apply create_asset_folder
      final created = await integration.invoke('Test', 'create_asset_folder', {
        'projectId': _projectId,
        'name': 'Graphics',
        'previewOnly': false,
      });
      expect(created['preview'], isFalse);
      expect(editor.assetFolders.length, 2);
      final graphicsId = created['folder']['id'] as String;

      // update_asset_folder rename
      await integration.invoke('Test', 'update_asset_folder', {
        'projectId': _projectId,
        'folderId': graphicsId,
        'name': 'Motion Graphics',
        'previewOnly': false,
      });
      expect(
        editor.assetFolders.firstWhere((f) => f['id'] == graphicsId)['name'],
        'Motion Graphics',
      );

      // update_asset moves unused clip into Motion Graphics
      await integration.invoke('Test', 'update_asset', {
        'projectId': _projectId,
        'assetId': _assetUnusedId,
        'folderId': graphicsId,
        'label': 'Renamed Unused',
        'previewOnly': false,
      });
      final movedAsset = editor.assetById(_assetUnusedId)!;
      expect(movedAsset['folderId'], graphicsId);
      expect(movedAsset['label'], 'Renamed Unused');

      // delete_asset rejects asset still used by timeline clip
      await expectLater(
        integration.invoke('Test', 'delete_asset', {
          'projectId': _projectId,
          'assetId': _assetScreenId,
          'previewOnly': false,
        }),
        throwsFormatException,
      );

      // delete_asset succeeds for unused asset
      await integration.invoke('Test', 'delete_asset', {
        'projectId': _projectId,
        'assetId': _assetUnusedId,
        'previewOnly': false,
      });
      expect(editor.assetById(_assetUnusedId), isNull);
      expect(api.deletedAssetIds, [_assetUnusedId]);

      // delete_asset_folder moves contained files to root safely
      await integration.invoke('Test', 'delete_asset_folder', {
        'projectId': _projectId,
        'folderId': _folderRootId,
        'onNonEmpty': 'move_to_root',
        'previewOnly': false,
      });
      expect(editor.assetById(_assetNestedId)!['folderId'], isNull);
    });

    test('metadata updates and thumbnail upload/clear work cleanly without leaking host paths', () async {
      final metaBefore = await integration.invoke('Test', 'get_project_metadata', {
        'projectId': _projectId,
      });
      expect(metaBefore['title'], 'Phase 11 Tutorial');
      expect(metaBefore['description'], 'Initial desc');
      expect(metaBefore['tags'], ['intro']);
      expect(metaBefore['hasCustomThumbnail'], isFalse);

      // Preview metadata update
      final preview = await integration.invoke('Test', 'update_project_metadata', {
        'projectId': _projectId,
        'title': 'Updated Tutorial',
        'description': 'New description',
        'addTags': ['Flutter', 'INTRO', 'YouTube'],
      });
      expect(preview['preview'], isTrue);
      expect(editor.project['name'], 'Phase 11 Tutorial');

      // Apply metadata update
      final applied = await integration.invoke('Test', 'update_project_metadata', {
        'projectId': _projectId,
        'title': 'Updated Tutorial',
        'description': 'New description',
        'addTags': ['Flutter', 'INTRO', 'YouTube'],
        'previewOnly': false,
      });
      expect(applied['preview'], isFalse);
      expect(editor.project['name'], 'Updated Tutorial');
      expect(editor.projectDescription, 'New description');
      expect(editor.projectTags, ['intro', 'Flutter', 'YouTube']);

      // Set thumbnail convenience tool
      final pngStub = base64Encode([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      final setRes = await integration.invoke('Test', 'set_project_thumbnail', {
        'projectId': _projectId,
        'mimeType': 'image/png',
        'dataBase64': pngStub,
      });
      expect(setRes['hasCustomThumbnail'], isTrue);
      expect(setRes['customThumbnailPath'], 'Media/Thumbnails/thumbnail.png');
      expect(jsonEncode(setRes).contains('/Users/'), isFalse);

      // Reject unsupported MIME type
      await expectLater(
        integration.invoke('Test', 'begin_thumbnail_upload', {
          'projectId': _projectId,
          'mimeType': 'image/svg+xml',
          'expectedBytes': 100,
        }),
        throwsFormatException,
      );

      // An image of the project becomes the thumbnail without sending its data
      const imageId = '90000000-0000-4000-8000-000000000009';
      editor.edit['assets'] = [
        ...editor.assets,
        _makeAsset(imageId, label: 'Cover', kind: 'image'),
      ];
      final version = editor.thumbnailVersion;
      Future<Json> fromAsset(String id) => integration.invoke(
        'Test',
        'set_thumbnail_from_asset',
        {'projectId': _projectId, 'assetId': id},
      );
      final fromImage = await fromAsset(imageId.toUpperCase());
      expect(api.assetThumbs, [(_projectId, imageId)]);
      expect(fromImage['assetId'], imageId);
      expect(fromImage['hasCustomThumbnail'], isTrue);
      expect(fromImage['width'], 1920);
      expect(editor.thumbnailVersion, version + 1);
      Matcher refuses(String text) => throwsA(
        isA<FormatException>().having((e) => e.message, 'message', contains(text)),
      );
      await expectLater(fromAsset(_assetScreenId), refuses('not an image'));
      await expectLater(fromAsset(_folderRootId), refuses('Unknown asset'));
      expect(api.assetThumbs, hasLength(1));

      // Clear custom thumbnail
      await integration.invoke('Test', 'clear_project_thumbnail', {
        'projectId': _projectId,
        'previewOnly': false,
      });
      expect(editor.hasCustomThumbnail, isFalse);
      expect(api.clearThumbCalls, 1);
    });
  });
}
