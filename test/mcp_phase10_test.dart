import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sr_tool/features/editor/edit_model.dart';
import 'package:sr_tool/features/editor/editor_controller.dart';
import 'package:sr_tool/features/library/workspace.dart';
import 'package:sr_tool/features/mcp/catalog.dart';
import 'package:sr_tool/features/mcp/integration.dart';
import 'package:sr_tool/features/mcp/tools.dart';
import 'package:sr_tool/generated/recorder.g.dart';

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
          'track': 'overlay',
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
          'zIndex': 10,
          'placeholder': false,
          if (leakHostPath) 'fullPath': '/Users/secret/clip.mp4',
        },
      });
    }
    return jsonEncode({'asset': asset});
  }
}

Json _buildSeedProject() => {
  'version': 2,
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
  'clips': [
    {
      'id': _clipScreenId,
      'assetId': _assetScreenId,
      'track': 'screen',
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
      'zIndex': 0,
      'placeholder': false,
      'absolutePath': '/Users/secret/clip-leak.mov',
    },
    {
      'id': _clipCameraId,
      'assetId': _assetScreenId,
      'track': 'camera',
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
      'zIndex': 1,
      'placeholder': false,
    },
    {
      'id': _clipAudioId,
      'assetId': _assetScreenId,
      'track': 'audio',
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
      'zIndex': 0,
      'placeholder': false,
    },
    {
      'id': _clipOverlayId,
      'assetId': _assetBrollId,
      'track': 'overlay',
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
      'zIndex': 10,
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
    expect(Integration.defaultAsk.contains(22), isTrue);
    expect(Integration.defaultAllowed.contains(22), isFalse);
  });

  test('All 17 Phase 10+ tools have valid describe, input schema, and response schema', () {
    expect(projectV2.length, 17);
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
        overrides: [workspaceProvider.overrideWith((_) => Workspace(api))],
      );
      addTearDown(container.dispose);

      final project = _buildSeedProject();
      final controller = EditorController(api, project);
      addTearDown(controller.dispose);
      final mcp = container.read(integrationProvider);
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
      mcp.allowed
        ..clear()
        ..add(0);
      mcp.ask.clear();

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
      mcp.allowed.add(2);
      final addPreview = await mcp.invoke('test', 'add_clip_to_timeline', {
        'projectId': _projectId,
        'assetId': _assetBrollId,
        'track': 'overlay',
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
          'track': 'overlay',
          'timelineStartMs': 6000,
          'previewOnly': false,
        }),
        throwsFormatException,
      );

      // 4. Grant Right 22 (without Right 21) to test create_ai_placeholder + upload flow.
      mcp.allowed.add(22);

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
        'track': 'overlay',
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
    'Schema v2 unified state, validate_timeline, portrait export config, and save metadata',
    (tester) async {
      final api = _FakeV2Api();
      final container = ProviderContainer(
        overrides: [workspaceProvider.overrideWith((_) => Workspace(api))],
      );
      addTearDown(container.dispose);

      final project = _buildSeedProject();
      project['duration'] = 0;
      project['channels'] = 0;
      project['edit']['ranges'] = <List<int>>[];
      project['edit']['layout'] = builtins()['Mobile Reels / Shorts (9:16)']!;
      final editor = EditorController(api, project);
      addTearDown(editor.dispose);
      final mcp = container.read(integrationProvider);
      mcp.editor = editor;
      addTearDown(() => mcp.editor = null);
      mcp.allowAllPermissions();
      mcp.automatic = true;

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
      expect(active['project']['schemaVersion'], 2);
      expect(active['project']['duration'], 10000);
      expect(active['project']['width'], 1080);
      expect(active['project']['height'], 1920);
      expect(active['project']['savedRevision'], 0);
      expect(active['project']['dirty'], isFalse);

      // 2. get_timeline reports non-empty retained ranges & mapping for Schema v2.
      final tl = await mcp.invoke('test', 'get_timeline', {
        'projectId': _projectId,
      });
      expect(tl['schemaVersion'], 2);
      expect(tl['timelineDurationMs'], 10000);
      expect((tl['retained'] as List).isNotEmpty, isTrue);
      expect((tl['mapping'] as List).isNotEmpty, isTrue);

      // 3. validate_timeline returns a structured Schema v2 report.
      final validation = await mcp.invoke('test', 'validate_timeline', {
        'projectId': _projectId,
      });
      expect(validation['schemaVersion'], 2);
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

      // 6. apply_layout_preset succeeds on Schema v2 with empty legacy ranges.
      final layoutRes = await mcp.invoke('test', 'apply_layout_preset', {
        'projectId': _projectId,
        'name': 'Portrait Post (4:5)',
        'previewOnly': false,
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
}
