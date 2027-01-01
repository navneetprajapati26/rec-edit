import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/editor/domain/commands.dart' show presetError;
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/domain/track_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/mcp/application/integration.dart';
import 'package:recedit/features/mcp/domain/catalog.dart';
import 'package:recedit/features/mcp/domain/tools.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'workspace_helpers.dart';

const _projectId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _otherProjectId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const _assetScreenId = '10000000-0000-4000-8000-000000000001';
const _assetBrollId = '10000000-0000-4000-8000-000000000002';
const _assetPlaceholderId = '10000000-0000-4000-8000-000000000003';
const _assetUploadedId = '10000000-0000-4000-8000-000000000004';
const _clipScreenId = '20000000-0000-4000-8000-000000000001';
const _clipCameraId = '20000000-0000-4000-8000-000000000002';
const _clipAudioId = '20000000-0000-4000-8000-000000000003';
const _clipOverlayId = '20000000-0000-4000-8000-000000000004';
const _trackOverlayId = '40000000-0000-4000-8000-000000000001';
const _trackCameraId = '40000000-0000-4000-8000-000000000002';
const _trackScreenId = '40000000-0000-4000-8000-000000000003';
const _trackAudioId = '40000000-0000-4000-8000-000000000004';
const _groupMainId = '30000000-0000-4000-8000-000000000001';

class _FakeV2Api extends ProjectApi {
  int _uploadCounter = 0;
  final Map<String, BytesBuilder> _buffers = {};
  final Map<String, String> _uploadProjects = {};
  final List<String> updatedEdits = [];
  final List<String> callOrder = [];
  int createPlaceholderCalls = 0;
  int commitAssetCalls = 0;
  String? lastReplaceClipId;
  bool leakHostPath = true;

  @override
  Future<void> saveProject() async {
    callOrder.add('saveProject');
  }

  @override
  Future<void> setPreferences(String json) async {}

  @override
  Future<void> previewRanges(String id, String? editJson) async {}

  @override
  Future<String> editorStatus() async => '{}';

  @override
  Future<List<double>> waveform(String id) async => [0.2, 0.5, 0.3];

  @override
  Future<String> thumbnail(String id, int timeMs, int generation) async =>
      throw StateError('No image');

  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {
    callOrder.add('updateEdit');
    updatedEdits.add(editJson);
  }

  @override
  Future<String> beginVisualUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
    String? label,
  ) async {
    final id = 'u-${++_uploadCounter}';
    _buffers[id] = BytesBuilder();
    _uploadProjects[id] = projectId;
    return id;
  }

  @override
  Future<int> appendVisualChunk(
    String uploadId,
    int offset,
    Uint8List chunk,
  ) async {
    final buf = _buffers[uploadId];
    if (buf == null) throw StateError('Unknown uploadId');
    buf.add(chunk);
    return buf.length;
  }

  @override
  Future<void> abortVisualUpload(String uploadId) async {
    _buffers.remove(uploadId);
    _uploadProjects.remove(uploadId);
  }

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
  ) async {
    callOrder.add('createAiPlaceholder');
    createPlaceholderCalls++;
    return jsonEncode({
      'id': _assetPlaceholderId,
      'kind': 'ai_placeholder',
      'label': label,
      'relativeMediaPath': null,
      if (leakHostPath) 'absolutePath': '/Users/secret/placeholder',
      'mediaDurationMs': durationMs,
      'width': width,
      'height': height,
      'fps': 30.0,
      'audioRate': 0.0,
      'channels': 0,
      'tracks': <String, dynamic>{},
      'createdAt': 100.0,
      'origin': 'placeholder',
      if (prompt != null || scriptBeatRef != null || transcriptRef != null)
        'metadata': {
          'prompt': ?prompt,
          'scriptBeatRef': ?scriptBeatRef,
          'transcriptRef': ?transcriptRef,
        },
    });
  }

  @override
  Future<String> commitAssetUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? scriptBeatRef,
    String? transcriptRef,
    String? replaceClipId,
  ) async {
    callOrder.add('commitAssetUpload');
    commitAssetCalls++;
    lastReplaceClipId = replaceClipId;
    final buf = _buffers.remove(uploadId);
    if (buf == null) throw StateError('Unknown uploadId');
    _uploadProjects.remove(uploadId);
    final asset = {
      'id': _assetUploadedId,
      'kind': origin == 'ai_generated' ? 'ai_video' : 'imported_video',
      'label': 'Generated Diagram',
      'relativeMediaPath': 'Media/Assets/$_assetUploadedId.mp4',
      if (leakHostPath) 'absolutePath': '/Users/secret/host/$_assetUploadedId.mp4',
      if (leakHostPath) 'filePath': '/Users/secret/file/$_assetUploadedId.mp4',
      'mediaDurationMs': 4000,
      'width': 1920,
      'height': 1080,
      'fps': 30.0,
      'audioRate': 48000.0,
      'channels': 2,
      'tracks': <String, dynamic>{},
      'createdAt': 200.0,
      'origin': origin,
      if (prompt != null || scriptBeatRef != null || transcriptRef != null)
        'metadata': {
          'prompt': ?prompt,
          'scriptBeatRef': ?scriptBeatRef,
          'transcriptRef': ?transcriptRef,
        },
    };
    if (replaceClipId != null) {
      return jsonEncode({
        'asset': asset,
        'replacedClip': {
          'id': replaceClipId,
          'assetId': _assetUploadedId,
          'trackId': _trackOverlayId,
          'sourceRole': 'video',
          'sourceStartMs': 0,
          'sourceEndMs': 3000,
          'timelineStartMs': 2000,
          'timelineEndMs': 5000,
          'label': 'Generated Diagram',
          'groupId': null,
          'muted': true,
          'volume': 0.0,
          'fitMode': 'fit',
          'layerOverride': null,
          'placeholder': false,
          if (leakHostPath) 'fullPath': '/Users/secret/clip.mp4',
        },
      });
    }
    return jsonEncode({'asset': asset});
  }
}

Json _buildSeedProject() => {
  'version': 3,
  'id': _projectId,
  'name': 'Phase 10 Demo',
  'media': 'Media/sources.mov',
  'duration': 10000,
  'editedDuration': 10000,
  'width': 1920,
  'height': 1080,
  'fps': 30.0,
  'audioRate': 48000.0,
  'channels': 1,
  'flattened': false,
  'recordingMode': 'screen_camera',
  'trackIDs': {'screen': 1, 'camera': 2, 'audio': 3},
  'trackOffsets': {'screen': 0.0, 'camera': 0.0, 'audio': 0.0},
  'edit': {
    'ranges': [
      [0, 10000],
    ],
    'layout': builtins()[tutorial]!,
    'volume': 1.0,
    'muted': false,
  },
  'assets': [
    {
      'id': _assetScreenId,
      'kind': 'screen_camera',
      'label': 'Main Take',
      'relativeMediaPath': 'Media/sources.mov',
      'absolutePath': '/Users/secret/should-not-leak/sources.mov',
      'mediaDurationMs': 10000,
      'width': 1920,
      'height': 1080,
      'fps': 30.0,
      'audioRate': 48000.0,
      'channels': 1,
      'tracks': {
        'screen': {'trackID': 1, 'offsetSec': 0.0},
        'camera': {'trackID': 2, 'offsetSec': 0.0},
        'audio': {'trackID': 3, 'offsetSec': 0.0},
      },
      'createdAt': 1.0,
      'origin': 'recorded',
      'metadata': {'captureMode': 'screen_camera', 'hostPath': '/secret'},
    },
    {
      'id': _assetBrollId,
      'kind': 'ai_video',
      'label': 'B-Roll Clip',
      'relativeMediaPath': 'Media/Visuals/$_assetBrollId.mp4',
      'mediaDurationMs': 5000,
      'width': 1920,
      'height': 1080,
      'fps': 30.0,
      'audioRate': 0.0,
      'channels': 0,
      'tracks': <String, dynamic>{},
      'createdAt': 2.0,
      'origin': 'ai_generated',
      'metadata': {'prompt': 'Show architecture diagram'},
    },
  ],
  'tracks': [
    makeTrack(
      id: _trackOverlayId,
      kind: 'video',
      name: 'Overlay',
      suggestedRole: 'video',
    ),
    makeTrack(
      id: _trackCameraId,
      kind: 'video',
      name: 'Camera',
      suggestedRole: 'camera',
      frame: clone(builtins()[tutorial]!['camera'] as Json),
    ),
    makeTrack(
      id: _trackScreenId,
      kind: 'video',
      name: 'Screen',
      suggestedRole: 'screen',
      frame: clone(builtins()[tutorial]!['screen'] as Json),
    ),
    makeTrack(
      id: _trackAudioId,
      kind: 'audio',
      name: 'Audio',
      suggestedRole: 'audio',
    ),
  ],
  'clips': [
    {
      'id': _clipScreenId,
      'assetId': _assetScreenId,
      'trackId': _trackScreenId,
      'sourceRole': 'screen',
      'sourceStartMs': 0,
      'sourceEndMs': 10000,
      'timelineStartMs': 0,
      'timelineEndMs': 10000,
      'label': 'Main Screen',
      'groupId': _groupMainId,
      'muted': true,
      'volume': 0.0,
      'fitMode': 'fit',
      'layerOverride': null,
      'placeholder': false,
      'absolutePath': '/Users/secret/clip-leak.mov',
    },
    {
      'id': _clipCameraId,
      'assetId': _assetScreenId,
      'trackId': _trackCameraId,
      'sourceRole': 'camera',
      'sourceStartMs': 0,
      'sourceEndMs': 10000,
      'timelineStartMs': 0,
      'timelineEndMs': 10000,
      'label': 'Main Camera',
      'groupId': _groupMainId,
      'muted': true,
      'volume': 0.0,
      'fitMode': 'fill',
      'layerOverride': null,
      'placeholder': false,
    },
    {
      'id': _clipAudioId,
      'assetId': _assetScreenId,
      'trackId': _trackAudioId,
      'sourceRole': 'audio',
      'sourceStartMs': 0,
      'sourceEndMs': 10000,
      'timelineStartMs': 0,
      'timelineEndMs': 10000,
      'label': 'Main Audio',
      'groupId': _groupMainId,
      'muted': false,
      'volume': 1.0,
      'fitMode': 'fit',
      'layerOverride': null,
      'placeholder': false,
    },
    {
      'id': _clipOverlayId,
      'assetId': _assetBrollId,
      'trackId': _trackOverlayId,
      'sourceRole': 'video',
      'sourceStartMs': 0,
      'sourceEndMs': 3000,
      'timelineStartMs': 2000,
      'timelineEndMs': 5000,
      'label': 'Intro B-Roll',
      'groupId': null,
      'muted': true,
      'volume': 0.0,
      'fitMode': 'fit',
      'layerOverride': null,
      'placeholder': false,
    },
  ],
  'groups': [
    {
      'id': _groupMainId,
      'name': 'Segment 1',
      'clipIds': [_clipScreenId, _clipCameraId, _clipAudioId],
      'color': '#38BDF8',
      'createdAt': 1.0,
    },
  ],
};

bool _containsForbiddenPath(Object? value) {
  final encoded = jsonEncode(value);
  return encoded.contains('/Users/') ||
      encoded.contains('absolutePath') ||
      encoded.contains('filePath') ||
      encoded.contains('fullPath') ||
      encoded.contains('hostPath');
}

void main() {
  test('Right 22 is appended in ask mode without renumbering rights 0..21', () {
    expect(rights.length, 23);
    expect(rights[21], 'Import & sync generated visual clips');
    expect(rights[22], 'Manage project assets, clips & groups');
    expect(McpState.defaultAsk.contains(22), isTrue);
    expect(McpState.defaultAllowed.contains(22), isFalse);
  });

  test('All 28 Phase 10+ tools have valid describe, input schema, and response schema', () {
    expect(projectV2.length, 28);
    for (final name in projectV2) {
      expect(descriptions.containsKey(name), isTrue, reason: 'missing $name');
      expect(descriptions[name]!.isNotEmpty, isTrue);
      final s = schema(name);
      expect(s['type'], 'object');
      expect(s['additionalProperties'], isFalse);
      final rs = responseSchema(name);
      expect(rs['type'], 'object');
      expect(rs['properties'], isA<Map>());
    }
    // Group requires at least 2 clips.
    expect(
      () => validate({
        'projectId': _projectId,
        'clipIds': [_clipScreenId],
      }, schema('group_clips')),
      throwsFormatException,
    );
    // Reject unexpected extra properties strictly.
    expect(
      () => validate({
        'projectId': _projectId,
        'evilPath': '/etc/passwd',
      }, schema('list_project_assets')),
      throwsFormatException,
    );
  });

  testWidgets(
    'Phase 10 MCP reads, create_ai_placeholder, commit_asset_upload, edits, previewOnly, stale revision, and 1-step undo',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _FakeV2Api();
      final container = ProviderContainer(
        overrides: [unloadedWorkspace(api)],
      );
      addTearDown(container.dispose);

      final project = _buildSeedProject();
      final controller = EditorController(api, project);
      addTearDown(controller.dispose);
      final mcp = container.read(mcpProvider.notifier).service;
      mcp.editor = controller;
      addTearDown(() => mcp.editor = null);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                mcp.screen = context;
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
          ),
        ),
      );
      await tester.pump();

      final editor = mcp.editor!;
      mcp.notifier.state = mcp.access.copyWith(allowed: {0}, ask: {});

      // 1. Read tools succeed with ONLY Right 0 and never leak raw host paths.
      final assetsRes = await mcp.invoke('test', 'list_project_assets', {
        'projectId': _projectId,
      });
      expect(assetsRes['count'], 2);
      expect(_containsForbiddenPath(assetsRes), isFalse);
      final assetList = List<Json>.from(assetsRes['assets'] as List);
      expect(assetList.first['usedCount'], 3);
      expect(assetList.last['usedCount'], 1);

      final clipsRes = await mcp.invoke('test', 'list_timeline_clips', {
        'projectId': _projectId,
      });
      expect(clipsRes['count'], 4);
      expect(clipsRes['timelineDurationMs'], 10000);
      expect(_containsForbiddenPath(clipsRes), isFalse);

      final overlayRes = await mcp.invoke('test', 'list_timeline_clips', {
        'projectId': _projectId,
        'track': 'overlay',
      });
      expect(overlayRes['count'], 1);

      final detailsRes = await mcp.invoke('test', 'get_clip_details', {
        'projectId': _projectId,
        'clipId': _clipScreenId,
      });
      expect(detailsRes['asset']['id'], _assetScreenId);
      expect(detailsRes['group']['id'], _groupMainId);
      expect(detailsRes['neighbors'], {'previous': null, 'next': null});
      expect(_containsForbiddenPath(detailsRes), isFalse);

      final groupsRes = await mcp.invoke('test', 'list_clip_groups', {
        'projectId': _projectId,
      });
      expect(groupsRes['count'], 1);

      // 2. Right 22 is denied by default when missing from allowed & ask.
      await expectLater(
        mcp.invoke('test', 'create_ai_placeholder', {
          'projectId': _projectId,
          'label': 'Denied Slot',
          'durationMs': 3000,
        }),
        throwsFormatException,
      );
      expect(api.createPlaceholderCalls, 0);

      // 3. Edit tools default to previewOnly: true (require Right 2, NOT Right 22).
      mcp.notifier.state = mcp.access.copyWith(allowed: {...mcp.access.allowed, 2});
      final addPreview = await mcp.invoke('test', 'add_clip_to_timeline', {
        'projectId': _projectId,
        'assetId': _assetBrollId,
        'trackId': _trackOverlayId,
        'timelineStartMs': 6000,
      });
      expect(addPreview['preview'], isTrue);
      expect(addPreview['proposalId'], isA<String>());
      expect(editor.revision, 0);
      expect(editor.clips.length, 4);

      // Stale revision rejected cleanly.
      await expectLater(
        mcp.invoke('test', 'move_clip', {
          'projectId': _projectId,
          'clipId': _clipOverlayId,
          'timelineStartMs': 4000,
          'revision': 999,
        }),
        throwsFormatException,
      );

      // Applying without Right 22 is rejected.
      await expectLater(
        mcp.invoke('test', 'add_clip_to_timeline', {
          'projectId': _projectId,
          'assetId': _assetBrollId,
          'trackId': _trackOverlayId,
          'timelineStartMs': 6000,
          'previewOnly': false,
        }),
        throwsFormatException,
      );

      // 4. Grant Right 22 (without Right 21) to test create_ai_placeholder + upload flow.
      mcp.notifier.state = mcp.access.copyWith(allowed: {...mcp.access.allowed, 22});

      // create_ai_placeholder previewOnly default does NOT call api.createAiPlaceholder.
      final phPreview = await mcp.invoke('test', 'create_ai_placeholder', {
        'projectId': _projectId,
        'label': 'AI Hero Visual',
        'durationMs': 4000,
        'prompt': 'Kinetic typography intro',
        'scriptBeatRef': 'beat-1',
      });
      expect(phPreview['preview'], isTrue);
      expect(phPreview['proposalId'], isA<String>());
      expect(phPreview['asset']['relativeMediaPath'], isNull);
      expect(api.createPlaceholderCalls, 0);

      // create_ai_placeholder with previewOnly: false calls native API and syncs editor.
      final phApply = await mcp.invoke('test', 'create_ai_placeholder', {
        'projectId': _projectId,
        'label': 'AI Hero Visual',
        'durationMs': 4000,
        'prompt': 'Kinetic typography intro',
        'scriptBeatRef': 'beat-1',
        'previewOnly': false,
      });
      expect(phApply['preview'], isFalse);
      expect(api.createPlaceholderCalls, 1);
      expect(phApply['asset']['id'], _assetPlaceholderId);
      expect(phApply['asset']['relativeMediaPath'], isNull);
      expect(_containsForbiddenPath(phApply), isFalse);
      expect(editor.assetById(_assetPlaceholderId), isNotNull);

      // Chunked upload with Right 22 ONLY (no Right 21 needed for begin/append/abort).
      final bytes = Uint8List.fromList([0, 0, 0, 24, 102, 116, 121, 112]);
      final begin = await mcp.invoke('test', 'begin_visual_upload', {
        'projectId': _projectId,
        'mimeType': 'video/mp4',
        'expectedBytes': bytes.length,
        'label': 'Generated Diagram',
      });
      final uploadId = begin['uploadId'] as String;
      await mcp.invoke('test', 'append_visual_chunk', {
        'projectId': _projectId,
        'uploadId': uploadId,
        'offset': 0,
        'dataBase64': base64Encode(bytes),
      });

      // Cross-project upload ownership check rejects wrong projectId.
      mcp.activeUploads['foreign-upload'] = _otherProjectId;
      await expectLater(
        mcp.invoke('test', 'commit_asset_upload', {
          'projectId': _projectId,
          'uploadId': 'foreign-upload',
        }),
        throwsFormatException,
      );
      mcp.activeUploads.remove('foreign-upload');

      // commit_asset_upload flushes pending edits before calling native commitAssetUpload.
      api.callOrder.clear();
      editor.updateClipProps(
        _clipOverlayId,
        (c) => c['label'] = 'Pending Rename Before Upload',
      );
      final committed = await mcp.invoke('test', 'commit_asset_upload', {
        'projectId': _projectId,
        'uploadId': uploadId,
        'origin': 'ai_generated',
        'prompt': 'Diagram animation',
        'scriptBeatRef': 'beat-2',
        'replaceClipId': _clipOverlayId,
      });
      final updateIdx = api.callOrder.indexOf('updateEdit');
      final saveIdx = api.callOrder.indexOf('saveProject');
      final commitIdx = api.callOrder.indexOf('commitAssetUpload');
      expect(updateIdx, greaterThanOrEqualTo(0));
      expect(saveIdx, greaterThan(updateIdx));
      expect(commitIdx, greaterThan(saveIdx));
      expect(api.commitAssetCalls, 1);
      expect(api.lastReplaceClipId, _clipOverlayId);
      expect(_containsForbiddenPath(committed), isFalse);
      expect(committed['asset']['id'], _assetUploadedId);
      expect(committed['replacedClip']['id'], _clipOverlayId);
      expect(committed['replacedClip']['assetId'], _assetUploadedId);
      expect(editor.assetById(_assetUploadedId), isNotNull);
      expect(editor.clipById(_clipOverlayId)?['assetId'], _assetUploadedId);

      // 5. All 9 edit tools applied with previewOnly: false and verified 1-step undoable!
      void expectSingleStepUndo(void Function() assertAfter, void Function() assertUndone) {
        assertAfter();
        editor.undo(false);
        assertUndone();
        editor.undo(true);
        assertAfter();
      }

      // 5a. add_clip_to_timeline
      final revBeforeAdd = editor.revision;
      final addRes = await mcp.invoke('test', 'add_clip_to_timeline', {
        'projectId': _projectId,
        'assetId': _assetBrollId,
        'trackId': _trackOverlayId,
        'timelineStartMs': 6000,
        'previewOnly': false,
        'revision': revBeforeAdd,
      });
      final addedClipId = addRes['clip']['id'] as String;
      expect(editor.revision, revBeforeAdd + 1);
      expectSingleStepUndo(
        () => expect(editor.clips.length, 5),
        () => expect(editor.clips.length, 4),
      );

      // 5b. move_clip (group move!)
      await mcp.invoke('test', 'move_clip', {
        'projectId': _projectId,
        'clipId': _clipScreenId,
        'timelineStartMs': 1000,
        'moveGroup': true,
        'previewOnly': false,
      });
      expectSingleStepUndo(
        () {
          expect(editor.clipById(_clipScreenId)?['timelineStartMs'], 1000);
          expect(editor.clipById(_clipCameraId)?['timelineStartMs'], 1000);
          expect(editor.clipById(_clipAudioId)?['timelineStartMs'], 1000);
        },
        () {
          expect(editor.clipById(_clipScreenId)?['timelineStartMs'], 0);
          expect(editor.clipById(_clipCameraId)?['timelineStartMs'], 0);
          expect(editor.clipById(_clipAudioId)?['timelineStartMs'], 0);
        },
      );

      // 5c. update_clip
      await mcp.invoke('test', 'update_clip', {
        'projectId': _projectId,
        'clipId': _clipOverlayId,
        'label': 'Updated Overlay',
        'fitMode': 'fill',
        'volume': 0.5,
        'muted': false,
        'layerOverride': {'x': 100, 'y': 100, 'width': 640, 'height': 360},
        'previewOnly': false,
      });
      expectSingleStepUndo(
        () {
          final c = editor.clipById(_clipOverlayId)!;
          expect(c['label'], 'Updated Overlay');
          expect(c['fitMode'], 'fill');
          expect(c['muted'], isFalse);
          expect(c['layerOverride']['width'], 640);
        },
        () => expect(editor.clipById(_clipOverlayId)?['fitMode'], 'fit'),
      );

      // 5d. split_clip (group split!)
      final splitRes = await mcp.invoke('test', 'split_clip', {
        'projectId': _projectId,
        'clipId': _clipScreenId,
        'timestampMs': 5000,
        'splitGroup': true,
        'previewOnly': false,
      });
      expect(splitRes['splitGroupId'], isA<String>());
      expectSingleStepUndo(
        () {
          expect(editor.clips.length, 8);
          expect(editor.groups.length, 2);
        },
        () {
          expect(editor.clips.length, 5);
          expect(editor.groups.length, 1);
        },
      );

      // 5e. replace_clip_asset
      await mcp.invoke('test', 'replace_clip_asset', {
        'projectId': _projectId,
        'clipId': addedClipId,
        'assetId': _assetPlaceholderId,
        'previewOnly': false,
      });
      expectSingleStepUndo(
        () {
          expect(editor.clipById(addedClipId)?['assetId'], _assetPlaceholderId);
          expect(editor.clipById(addedClipId)?['placeholder'], isTrue);
        },
        () {
          expect(editor.clipById(addedClipId)?['assetId'], _assetBrollId);
          expect(editor.clipById(addedClipId)?['placeholder'], isFalse);
        },
      );

      // 5f. group_clips
      final grpRes = await mcp.invoke('test', 'group_clips', {
        'projectId': _projectId,
        'clipIds': [_clipOverlayId, addedClipId],
        'name': 'Overlay Pair',
        'color': '#F59E0B',
        'previewOnly': false,
      });
      final overlayGroupId = grpRes['groupId'] as String;
      expectSingleStepUndo(
        () => expect(editor.groupById(overlayGroupId)?['name'], 'Overlay Pair'),
        () => expect(editor.groupById(overlayGroupId), isNull),
      );

      // 5g. update_group
      await mcp.invoke('test', 'update_group', {
        'projectId': _projectId,
        'groupId': overlayGroupId,
        'name': 'Renamed Pair',
        'color': '#10B981',
        'previewOnly': false,
      });
      expectSingleStepUndo(
        () {
          expect(editor.groupById(overlayGroupId)?['name'], 'Renamed Pair');
          expect(editor.groupById(overlayGroupId)?['color'], '#10B981');
        },
        () {
          expect(editor.groupById(overlayGroupId)?['name'], 'Overlay Pair');
          expect(editor.groupById(overlayGroupId)?['color'], '#F59E0B');
        },
      );

      // 5h. ungroup_clips
      await mcp.invoke('test', 'ungroup_clips', {
        'projectId': _projectId,
        'groupId': overlayGroupId,
        'previewOnly': false,
      });
      expectSingleStepUndo(
        () {
          expect(editor.groupById(overlayGroupId), isNull);
          expect(editor.clipById(_clipOverlayId)?['groupId'], isNull);
        },
        () {
          expect(editor.groupById(overlayGroupId), isNotNull);
          expect(editor.clipById(_clipOverlayId)?['groupId'], overlayGroupId);
        },
      );

      // 5i. remove_clip (non-destructive: asset preserved!)
      final removeRes = await mcp.invoke('test', 'remove_clip', {
        'projectId': _projectId,
        'clipId': addedClipId,
        'previewOnly': false,
      });
      expect(removeRes['assetPreserved'], isTrue);
      expect(removeRes['removedClipIds'], [addedClipId]);
      expectSingleStepUndo(
        () {
          expect(editor.clipById(addedClipId), isNull);
          expect(editor.assetById(_assetPlaceholderId), isNotNull);
        },
        () => expect(editor.clipById(addedClipId), isNotNull),
      );
    },
  );

  testWidgets(
    'Schema v3 unified state, validate_timeline, portrait export config, and save metadata',
    (tester) async {
      final api = _FakeV2Api();
      final container = ProviderContainer(
        overrides: [unloadedWorkspace(api)],
      );
      addTearDown(container.dispose);

      final project = _buildSeedProject();
      project['duration'] = 0;
      project['channels'] = 0;
      project['edit']['ranges'] = <List<int>>[];
      project['edit']['layout'] = builtins()['Mobile Reels / Shorts (9:16)']!;
      final editor = EditorController(api, project);
      addTearDown(editor.dispose);
      final mcp = container.read(mcpProvider.notifier).service;
      mcp.editor = editor;
      addTearDown(() => mcp.editor = null);
      mcp.notifier.allowAllPermissions();
      mcp.notifier.state = mcp.access.copyWith(automatic: true);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
              builder: (ctx) {
                mcp.screen = ctx;
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
          ),
        ),
      );
      await tester.pump();

      // 1. Unified state resolver reports canvas dims (1080x1920) and clip duration.
      final active = await mcp.invoke('test', 'get_active_project', {});
      expect(active['project']['schemaVersion'], 3);
      expect(active['project']['duration'], 10000);
      expect(active['project']['width'], 1080);
      expect(active['project']['height'], 1920);
      expect(active['project']['savedRevision'], 0);
      expect(active['project']['dirty'], isFalse);

      // 2. get_timeline reports non-empty retained ranges & mapping for Schema v3.
      final tl = await mcp.invoke('test', 'get_timeline', {
        'projectId': _projectId,
      });
      expect(tl['schemaVersion'], 3);
      expect(tl['timelineDurationMs'], 10000);
      expect((tl['retained'] as List).isNotEmpty, isTrue);
      expect((tl['mapping'] as List).isNotEmpty, isTrue);

      // 3. validate_timeline returns a structured Schema v3 report.
      final validation = await mcp.invoke('test', 'validate_timeline', {
        'projectId': _projectId,
      });
      expect(validation['schemaVersion'], 3);
      expect(validation['timelineDurationMs'], 10000);
      expect(validation['valid'], isTrue);
      expect(validation['summary'], isA<Map>());

      // 4. Portrait export config accepts height 1920 & explicit width/height.
      final exp = await mcp.invoke('test', 'set_export_configuration', {
        'projectId': _projectId,
        'width': 1080,
        'height': 1920,
      });
      expect(exp['widthPx'], 1080);
      expect(exp['heightPx'], 1920);
      expect((exp['presets'] as Map).containsKey('Instagram Reels'), isTrue);
      expect((exp['presets'] as Map).containsKey('YouTube Shorts'), isTrue);

      // 5. save_project returns persistence metadata.
      final saved = await mcp.invoke('test', 'save_project', {
        'projectId': _projectId,
      });
      expect(saved['persisted'], isTrue);
      expect(saved['savedRevision'], editor.revision);
      expect(saved['currentRevision'], editor.revision);
      expect(saved['dirty'], isFalse);
      expect(saved['lastSavedAt'], isNotNull);

      // 6. A preset is a template: a timeline with clips keeps its canvas
      // unless changeCanvas is set.
      final keptCanvas = await mcp.invoke('test', 'apply_layout_preset', {
        'projectId': _projectId,
        'name': 'Portrait Post (4:5)',
        'detail': 'full',
      });
      expect(keptCanvas['proposed']['layout']['width'], 1080.0);
      expect(keptCanvas['proposed']['layout']['height'], 1920.0);
      final layoutRes = await mcp.invoke('test', 'apply_layout_preset', {
        'projectId': _projectId,
        'name': 'Portrait Post (4:5)',
        'changeCanvas': true,
        'previewOnly': false,
        'detail': 'full',
      });
      expect(layoutRes['proposed']['layout']['width'], 1080.0);
      expect(layoutRes['proposed']['layout']['height'], 1350.0);

      // 7. Regression: toggling camera 'locked' updates active camera clip layerOverride.
      editor.changeLayout((next) => next['camera']['locked'] = false);
      expect(editor.effectivePreviewLayout['camera']['locked'], isFalse);
      editor.changeLayout((next) => next['camera']['locked'] = true);
      expect(editor.effectivePreviewLayout['camera']['locked'], isTrue);
    },
  );

  group('tracks', () {
    late _FakeV2Api api;
    late EditorController editor;
    late Integration mcp;

    Future<void> open(
      WidgetTester tester, {
      void Function(Json project)? seed,
      Set<int> allowed = const {0, 2, 4, 10, 16, 22},
    }) async {
      api = _FakeV2Api();
      final container = ProviderContainer(
        overrides: [unloadedWorkspace(api)],
      );
      addTearDown(container.dispose);
      final project = _buildSeedProject();
      seed?.call(project);
      editor = EditorController(api, project);
      addTearDown(editor.dispose);
      mcp = container.read(mcpProvider.notifier).service;
      mcp.editor = editor;
      addTearDown(() => mcp.editor = null);
      mcp.notifier.state = mcp.access.copyWith(allowed: {...allowed}, ask: {}, automatic: true);
      await tester.pumpWidget(const SizedBox.shrink());
    }

    Future<Json> call(String name, [Json args = const {}]) =>
        mcp.invoke('test', name, {'projectId': _projectId, ...args});

    Matcher refuses(String text) => throwsA(
      isA<FormatException>().having((e) => e.message, 'message', contains(text)),
    );
    List<String> names() => [for (final t in editor.tracks) t['name'] as String];
    void lock(Json project, String id) =>
        trackById(List<Json>.from(project['tracks'] as List), id)!['locked'] =
            true;

    testWidgets('list_tracks and state outputs list tracks front first', (
      tester,
    ) async {
      await open(tester, allowed: {0});
      final res = await call('list_tracks');
      final tracks = List<Json>.from(res['tracks'] as List);
      expect(
        [for (final t in tracks) (t['name'], t['index'], t['clipCount'])],
        [('Overlay', 0, 1), ('Camera', 1, 1), ('Screen', 2, 1), ('Audio', 3, 1)],
      );
      expect(_containsForbiddenPath(res), isFalse);
      for (final name in [
        'get_timeline',
        'get_timeline_tracks',
        'get_current_layout',
        'get_project_details',
        'list_timeline_clips',
      ]) {
        expect((await call(name))['tracks'], res['tracks'], reason: name);
      }
      final details = await call('get_clip_details', {
        'clipId': _clipCameraId,
      });
      expect(details['track']['name'], 'Camera');
      expect(details['clip']['trackId'], _trackCameraId);
      expect(details['clip']['sourceRole'], 'camera');
    });

    final edits = <String, (Json, void Function(EditorController))>{
      'add_track': (
        {'kind': 'video', 'name': 'Titles'},
        (e) => expect(e.tracks.first['name'], 'Titles'),
      ),
      'update_track': (
        {
          'trackId': _trackCameraId,
          'name': 'Face',
          'color': '#38BDF8',
          'locked': true,
          'hidden': true,
          'muted': true,
          'solo': true,
          'syncLock': false,
          'height': 80,
        },
        (e) {
          final t = trackById(e.tracks, _trackCameraId)!;
          expect(t['name'], 'Face');
          expect(t['color'], '#38BDF8');
          for (final k in ['locked', 'hidden', 'muted', 'solo']) {
            expect(t[k], isTrue, reason: k);
          }
          expect(t['syncLock'], isFalse);
          expect(t['height'], 80);
        },
      ),
      'reorder_track': (
        {'trackId': _trackScreenId, 'index': 0},
        (e) => expect(e.tracks.first['id'], _trackScreenId),
      ),
      'delete_track': (
        {'trackId': _trackCameraId, 'deleteClips': true},
        (e) {
          expect(trackById(e.tracks, _trackCameraId), isNull);
          expect(e.clipById(_clipCameraId), isNull);
          expect(e.assetById(_assetScreenId), isNotNull);
          expect(e.groups.single['clipIds'], [_clipScreenId, _clipAudioId]);
        },
      ),
    };
    for (final MapEntry(key: name, value: (args, check)) in edits.entries) {
      testWidgets('$name previews, applies, undoes and checks access', (
        tester,
      ) async {
        await open(tester);
        final before = jsonEncode(editor.edit);

        // Preview is the default and changes nothing.
        final compact = await call(name, args);
        expect(compact['preview'], isTrue);
        expect(compact['changed'], contains('tracks'));
        expect(compact.keys, isNot(contains('proposedTracks')));
        final preview = await call(name, {...args, 'detail': 'full'});
        expect(preview['preview'], isTrue);
        expect(jsonEncode(editor.edit), before);
        expect(editor.revision, 0);
        expect(preview['previousTracks'], hasLength(4));
        expect(preview['proposedTracks'], isNot(preview['previousTracks']));

        await expectLater(
          call(name, {...args, 'previewOnly': false, 'revision': 9}),
          refuses('Stale revision'),
        );

        // Applying needs the same permission as clip edits.
        mcp.notifier.state = mcp.access.copyWith(allowed: {...mcp.access.allowed}..remove(22));
        await expectLater(
          call(name, {...args, 'previewOnly': false}),
          refuses('Permission denied'),
        );
        mcp.notifier.state = mcp.access.copyWith(allowed: {...mcp.access.allowed}..remove(2));
        await expectLater(call(name, args), refuses('Permission denied'));
        expect(jsonEncode(editor.edit), before);
        mcp.notifier.state = mcp.access.copyWith(allowed: {...mcp.access.allowed, 2, 22});

        final applied = await call(name, {
          ...args,
          'previewOnly': false,
          'revision': 0,
        });
        expect(applied['preview'], isFalse);
        expect(editor.revision, 1);
        check(editor);
        expect(editor.history.undoStack, hasLength(1));
        editor.undo(false);
        expect(jsonEncode(editor.edit), before);

        // An applied proposal gives the previewed result, also in one step.
        final proposal = await call(name, {...args, 'detail': 'full'});
        await call('apply_edit_plan', {'proposalId': proposal['proposalId']});
        check(editor);
        expect(
          [for (final t in editor.tracks) t['id']],
          [for (final t in proposal['proposedTracks']) t['id']],
        );
        editor.undo(false);
        expect(jsonEncode(editor.edit), before);
      });
    }

    testWidgets('a proposal from an older revision is refused', (tester) async {
      await open(tester);
      final old = await call('reorder_track', {
        'trackId': _trackScreenId,
        'index': 0,
      });
      editor.updateTrack(_trackCameraId, {'hidden': true});
      await expectLater(
        call('apply_edit_plan', {'proposalId': old['proposalId']}),
        refuses('Stale'),
      );
    });

    testWidgets('track order stays video above audio', (tester) async {
      await open(tester);
      await call('add_track', {'kind': 'audio', 'index': 0, 'previewOnly': false});
      expect(names(), ['Overlay', 'Camera', 'Screen', 'Audio 2', 'Audio']);
      await call('reorder_track', {
        'trackId': _trackOverlayId,
        'index': 50,
        'previewOnly': false,
      });
      expect(names(), ['Camera', 'Screen', 'Overlay', 'Audio 2', 'Audio']);
      await expectLater(
        call('update_track', {'trackId': _trackOverlayId}),
        refuses('Provide at least one'),
      );
      await expectLater(
        call('update_track', {'trackId': _trackOverlayId, 'color': 'red'}),
        refuses('color'),
      );
      await expectLater(
        call('reorder_track', {'trackId': _clipScreenId, 'index': 0}),
        refuses('Available tracks'),
      );
    });

    testWidgets('delete_track asks before removing clips', (tester) async {
      await open(tester);
      await expectLater(
        call('delete_track', {'trackId': _trackOverlayId}),
        refuses('has 1 clip(s). Pass deleteClips: true'),
      );
      final res = await call('delete_track', {
        'trackId': _trackOverlayId,
        'deleteClips': true,
      });
      expect(res['removedClipCount'], 1);
      expect(res['removedClipIds'], [_clipOverlayId]);
      final added = await call('add_track', {
        'kind': 'video',
        'previewOnly': false,
      });
      // An empty track needs no confirmation flag.
      await call('delete_track', {
        'trackId': added['trackId'],
        'previewOnly': false,
      });
      expect(editor.tracks, hasLength(4));
    });

    testWidgets('locked tracks refuse every edit until unlocked', (
      tester,
    ) async {
      await open(tester, seed: (p) => lock(p, _trackOverlayId));
      final locked = refuses('Track "Overlay" is locked.');
      for (final (name, args) in <(String, Json)>[
        ('move_clip', {'clipId': _clipOverlayId, 'timelineStartMs': 0}),
        ('update_clip', {'clipId': _clipOverlayId, 'label': 'X'}),
        ('split_clip', {'clipId': _clipOverlayId, 'timestampMs': 3000}),
        ('remove_clip', {'clipId': _clipOverlayId}),
        ('replace_clip_asset', {
          'clipId': _clipOverlayId,
          'assetId': _assetScreenId,
        }),
        ('add_clip_to_timeline', {
          'assetId': _assetBrollId,
          'trackId': _trackOverlayId,
          'timelineStartMs': 6000,
        }),
        ('move_clip', {
          'clipId': _clipCameraId,
          'timelineStartMs': 0,
          'moveGroup': false,
          'trackId': _trackOverlayId,
        }),
        ('delete_track', {'trackId': _trackOverlayId, 'deleteClips': true}),
      ]) {
        await expectLater(call(name, args), locked, reason: name);
        await expectLater(
          call(name, {...args, 'previewOnly': false}),
          locked,
          reason: '$name applied',
        );
      }
      // The upload is refused before the native engine replaces anything.
      mcp.activeUploads['u'] = _projectId;
      await expectLater(
        call('commit_asset_upload', {
          'uploadId': 'u',
          'replaceClipId': _clipOverlayId,
        }),
        locked,
      );
      expect(api.commitAssetCalls, 0);
      expect(editor.revision, 0);

      // Unlocking is an ordinary, previewed edit.
      final unlock = await call('update_track', {
        'trackId': _trackOverlayId,
        'locked': false,
      });
      await expectLater(
        call('remove_clip', {'clipId': _clipOverlayId}),
        locked,
      );
      await call('apply_edit_plan', {'proposalId': unlock['proposalId']});
      await call('remove_clip', {
        'clipId': _clipOverlayId,
        'previewOnly': false,
      });
      expect(editor.clipById(_clipOverlayId), isNull);
    });

    testWidgets('snapshots cannot get past a lock, and old ones migrate', (
      tester,
    ) async {
      await open(tester, allowed: {0, 2, 4, 10, 11, 13, 22});
      final v2 = clone(editor.edit)..remove('tracks');
      for (final c in v2['clips'] as List) {
        c['track'] = c['sourceRole'] == 'video' ? 'overlay' : c['sourceRole'];
        c['zIndex'] = c['track'] == 'overlay' ? 10 : 0;
        c
          ..remove('trackId')
          ..remove('sourceRole');
      }
      final empty = clone(editor.edit)
        ..['clips'] = <Json>[]
        ..['groups'] = <Json>[];
      final export = clone(editor.exportConfig);
      await mcp.workspace.setting('snapshots-$_projectId', [
        {'id': 'old', 'name': 'v2', 'edit': v2, 'export': export},
        {'id': 'empty', 'name': 'empty', 'edit': empty, 'export': export},
      ]);
      await call('restore_project_snapshot', {
        'snapshotId': 'old',
        'previewOnly': false,
      });
      expect(names(), ['Overlay', 'Camera', 'Screen', 'Audio']);
      expect(editor.clips.every((c) => c['trackId'] is String), isTrue);
      expect(editor.clips.any((c) => c.containsKey('zIndex')), isFalse);
      editor.undo(false);
      editor.updateTrack(_trackOverlayId, {'locked': true});
      await expectLater(
        call('restore_project_snapshot', {'snapshotId': 'empty'}),
        refuses('Track "Overlay" is locked.'),
      );
    });

    testWidgets('the old track name works only when it is unambiguous', (
      tester,
    ) async {
      await open(tester);
      Future<Json> add(Json args) => call('add_clip_to_timeline', {
        'assetId': _assetBrollId,
        'timelineStartMs': 6000,
        ...args,
      });
      // By name in any case, then by role.
      for (final name in ['oVeRlAy', 'main']) {
        final res = await add({'track': name});
        expect(res['clip']['trackId'], _trackOverlayId, reason: name);
      }
      await expectLater(
        add({'track': 'broll'}),
        refuses('"Overlay" (video, $_trackOverlayId)'),
      );
      await expectLater(
        add({'track': 'overlay', 'trackId': _trackScreenId}),
        refuses('different tracks'),
      );
      expect(
        (await add({'track': 'overlay', 'trackId': _trackOverlayId}))['preview'],
        isTrue,
      );

      // Two tracks with the role and none with the name.
      editor.renameTrack(_trackOverlayId, 'B-roll');
      editor.addTrack('video');
      await expectLater(add({'track': 'overlay'}), refuses('More than one track'));
      final filtered = await call('list_timeline_clips', {
        'trackId': _trackOverlayId,
      });
      expect(filtered['count'], 1);
    });

    testWidgets('zIndex points to reorder_track', (tester) async {
      await open(tester);
      await expectLater(
        call('update_clip', {'clipId': _clipOverlayId, 'zIndex': 4}),
        refuses('reorder_track'),
      );
      await expectLater(
        call('add_clip_to_timeline', {'assetId': _assetBrollId, 'zIndex': 4}),
        refuses('reorder_track'),
      );
      for (final n in ['add_clip_to_timeline', 'update_clip']) {
        expect(schema(n)['properties'], isNot(contains('zIndex')));
      }
    });

    testWidgets('clips only go to tracks of their kind', (tester) async {
      await open(tester);
      await expectLater(
        call('move_clip', {
          'clipId': _clipOverlayId,
          'timelineStartMs': 0,
          'trackId': _trackAudioId,
        }),
        refuses('Track "Audio" is an audio track and cannot hold a video clip.'),
      );
      await expectLater(
        call('add_clip_to_timeline', {
          'assetId': _assetBrollId,
          'trackId': _trackAudioId,
        }),
        refuses('has no audio'),
      );
      await expectLater(
        call('add_clip_to_timeline', {
          'assetId': _assetScreenId,
          'sourceRole': 'audio',
          'trackId': _trackScreenId,
        }),
        refuses('cannot hold an audio clip'),
      );
      await call('move_clip', {
        'clipId': _clipOverlayId,
        'timelineStartMs': 12000,
        'trackId': _trackScreenId,
        'previewOnly': false,
      });
      final moved = editor.clipById(_clipOverlayId)!;
      expect(moved['trackId'], _trackScreenId);
      expect(moved['sourceRole'], 'video');
    });

    testWidgets('automatic placement uses or creates a suitable track', (
      tester,
    ) async {
      await open(tester, seed: (p) => lock(p, _trackCameraId));
      final screen = await call('add_clip_to_timeline', {
        'assetId': _assetScreenId,
        'timelineStartMs': 10000,
      });
      expect(screen['clip']['trackId'], _trackScreenId);
      expect(screen['clip']['sourceRole'], 'screen');
      expect(screen, isNot(contains('createdTrackId')));

      // The camera track is locked, so a new one is added in the same step.
      final camera = await call('add_clip_to_timeline', {
        'assetId': _assetScreenId,
        'sourceRole': 'camera',
        'timelineStartMs': 10000,
        'previewOnly': false,
      });
      expect(names().first, 'Camera 2');
      expect(editor.tracks.first['id'], camera['createdTrackId']);
      expect(camera['clip']['fitMode'], 'fill');
      expect(editor.tracks.first['frame']['width'], 262);
      editor.undo(false);
      expect(editor.tracks, hasLength(4));
      expect(editor.clips, hasLength(4));
    });

    testWidgets('presets are templates with optional reset and canvas', (
      tester,
    ) async {
      await open(
        tester,
        seed: (p) => p['clips'][0]['layerOverride'] = {
          'x': 10.0,
          'y': 10.0,
          'width': 400.0,
          'height': 300.0,
          'fill': false,
        },
      );
      final before = jsonEncode(editor.edit);
      final squareLayout = builtins()[tutorial]!;
      resizeCanvas(squareLayout, 1080, 1080);
      await mcp.workspace.setting('presets', {
        'Two cameras': {
          ...squareLayout,
          'slots': [
            for (final (name, role) in [
              ('Face', 'camera'),
              ('Hands', 'camera'),
              ('Desk', 'screen'),
            ])
              {
                'name': name,
                'kind': 'video',
                'suggestedRole': role,
                'frame': layer(0, 0, 540, 540),
              },
          ],
        },
      });
      final preview = await call('apply_layout_preset', {
        'name': 'Two cameras',
        'detail': 'full',
      });
      expect(jsonEncode(editor.edit), before);
      final diff = preview['trackChanges'] as Json;
      expect([for (final t in diff['added']) t['name']], ['Hands']);
      expect(
        [for (final t in diff['changed']) t['id']],
        [_trackCameraId, _trackScreenId],
      );
      expect(diff['removed'], isEmpty);
      expect(diff['clipFramesReset'], 0);
      expect(preview['proposed']['layout']['width'], 1920);
      expect(
        preview['proposed']['clips'][0]['layerOverride']['width'],
        400,
      );

      final reset = await call('apply_layout_preset', {
        'name': 'Two cameras',
        'resetFrames': true,
        'changeCanvas': true,
        'previewOnly': false,
      });
      expect(reset['trackChanges']['clipFramesReset'], 1);
      expect(editor.layout['width'], 1080);
      expect(editor.clipById(_clipScreenId)!['layerOverride'], isNull);
      expect(editor.clips, hasLength(4));
      editor.undo(false);
      expect(jsonEncode(editor.edit), before);
    });

    testWidgets('layout commands change the track frame unless it is locked', (
      tester,
    ) async {
      await open(tester);
      const args = {
        'changes': {
          'webcam': {'x': 100, 'y': 100},
        },
        'previewOnly': false,
      };
      await call('update_layout', args);
      expect(trackById(editor.tracks, _trackCameraId)!['frame']['x'], 100);
      editor.updateTrack(_trackCameraId, {'locked': true});
      await expectLater(
        call('update_layout', args),
        refuses('Track "Camera" is locked.'),
      );
    });

    testWidgets('changing the canvas is allowed with a locked track', (
      tester,
    ) async {
      await open(
        tester,
        seed: (p) {
          lock(p, _trackOverlayId);
          p['clips'][3]['layerOverride'] = {
            'x': 10.0,
            'y': 10.0,
            'width': 400.0,
            'height': 300.0,
          };
        },
      );
      await call('apply_layout_preset', {
        'name': 'Portrait Post (4:5)',
        'resetFrames': true,
        'changeCanvas': true,
        'previewOnly': false,
      });
      expect(editor.layout['height'], 1350);
      expect(editor.clipById(_clipOverlayId)!['layerOverride'], isNotNull);
      expect(trackById(editor.tracks, _trackOverlayId)!['locked'], isTrue);
    });

    testWidgets('presets store slots and invalid ones are rejected', (
      tester,
    ) async {
      await open(tester);
      await call('save_current_layout_as_preset', {'name': 'Mine'});
      final saved = mcp.workspaceState.presets['Mine']!;
      expect(
        [for (final s in saved['slots']) s['name']],
        ['Overlay', 'Camera', 'Screen', 'Audio'],
      );
      expect(jsonEncode(saved), isNot(contains('Media/')));
      final read = await mcp.invoke('test', 'get_layout_preset', {
        'name': 'Mine',
      });
      expect(read['slots'], saved['slots']);
      final list = await mcp.invoke('test', 'list_layout_presets', {});
      final mine = (list['presets'] as List).lastWhere(
        (p) => p['name'] == 'Mine',
      );
      expect(mine['slots'], hasLength(4));
      expect(
        [
          for (final s in (list['presets'] as List).first['slots']) s['name'],
        ],
        ['Camera', 'Screen', 'Microphone'],
      );

      Json slot(String kind, {String name = 'A', Json? frame, String? role}) =>
          {'name': name, 'kind': kind, 'suggestedRole': role, 'frame': frame};
      final bad = <String, List<dynamic>>{
        'Too many tracks': [for (var i = 0; i < 51; i++) slot('video')],
        'above audio': [slot('audio'), slot('video')],
        'track kind': [slot('text')],
        'Track name': [slot('video', name: 'x' * 501)],
        'track frame': [
          slot('video', frame: {'x': -5, 'y': 0, 'width': 10, 'height': 10}),
        ],
        'role': [slot('video', role: 'audio')],
        'slot 1': ['nonsense'],
      };
      final reached = <String>[];
      for (final MapEntry(key: message, value: slots) in bad.entries) {
        final preset = {...builtins()[tutorial]!, 'slots': slots};
        expect(presetError(preset), contains(message));
        // The preset list already leaves out slots it cannot read.
        await mcp.workspace.setting('presets', {'Bad': preset});
        final read = mcp.workspaceState.presets['Bad']!;
        if (presetError(read) == null) continue;
        reached.add(message);
        final before = jsonEncode(editor.edit);
        await expectLater(
          call('duplicate_layout_preset', {'name': 'Bad', 'newName': 'Copy'}),
          refuses(message),
          reason: message,
        );
        await expectLater(
          call('apply_layout_preset', {'name': 'Bad', 'previewOnly': false}),
          refuses(message),
          reason: message,
        );
        expect(mcp.workspaceState.presets, isNot(contains('Copy')));
        expect(jsonEncode(editor.edit), before);
      }
      expect(reached, containsAll(['above audio', 'role']));
    });

    testWidgets('validation names tracks and keeps ids in fields', (
      tester,
    ) async {
      await open(
        tester,
        seed: (p) => (p['clips'] as List).add({
          ...p['clips'][3] as Json,
          'id': '20000000-0000-4000-8000-000000000009',
        }),
      );
      final res = await call('validate_timeline');
      final issue = (res['issues'] as List).firstWhere(
        (i) => i['kind'] == 'overlapping_clips',
      );
      expect(issue['message'], contains('"Overlay"'));
      expect(issue['trackId'], _trackOverlayId);
      expect(res['valid'], isFalse);
    });
  });
}
