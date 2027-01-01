import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/editor/domain/commands.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/editor/presentation/widgets/assets_panel.dart';
import 'package:recedit/features/editor/presentation/widgets/panels.dart';
import 'package:recedit/features/editor/presentation/widgets/timeline_view.dart';
import 'package:recedit/features/studio/presentation/controllers/recording_controller.dart';
import 'package:recedit/generated/recorder.g.dart';

const _projectId = '11111111-1111-4111-8111-111111111111';
const _assetScreenCam = '22222222-2222-4222-8222-222222222001';
const _assetScreenOnly = '22222222-2222-4222-8222-222222222002';
const _assetCamOnly = '22222222-2222-4222-8222-222222222003';
const _assetImported = '22222222-2222-4222-8222-222222222004';
const _assetPlaceholder = '22222222-2222-4222-8222-222222222005';
const _assetLegacy = '22222222-2222-4222-8222-222222222006';

Json _makeAsset({
  required String id,
  required String kind,
  required String label,
  String origin = 'recorded',
  int durationMs = 10000,
  int channels = 2,
  int width = 1920,
  int height = 1080,
  String? relativeMediaPath,
  Map<String, dynamic>? tracks,
  Map<String, dynamic>? metadata,
}) {
  final path = kind == 'ai_placeholder'
      ? null
      : (relativeMediaPath ?? 'Media/Assets/$id.mov');
  return {
    'id': id,
    'kind': kind,
    'label': label,
    'relativeMediaPath': path,
    'mediaDurationMs': durationMs,
    'width': width,
    'height': height,
    'fps': 30.0,
    'audioRate': channels > 0 ? 48000.0 : 0.0,
    'channels': channels,
    'tracks': tracks ??
        {
          if (kind == 'screen_camera' || kind == 'screen_only')
            'screen': {'trackID': 1, 'offsetSec': 0.0},
          if (kind == 'screen_camera' || kind == 'camera_only')
            'camera': {'trackID': 2, 'offsetSec': 0.0},
          if (channels > 0) 'audio': {'trackID': 3, 'offsetSec': 0.0},
        },
    'createdAt': 1700000000.0,
    'origin': origin,
    'metadata': ?metadata,
  };
}

Json _emptyV2Project({
  int version = 3,
  List<Json>? assets,
  List<Json>? tracks,
  List<Json>? clips,
  List<Json>? groups,
}) => {
  'version': version,
  'tracks': ?tracks,
  'id': _projectId,
  'name': 'Multi-Clip Demo',
  'media': '',
  'duration': 0,
  'editedDuration': 0,
  'flattened': false,
  'width': 1920,
  'height': 1080,
  'fps': 30,
  'audioRate': 48000,
  'channels': 2,
  'assets': assets ?? <Json>[],
  'clips': clips ?? <Json>[],
  'groups': groups ?? <Json>[],
  'edit': {
    'ranges': <dynamic>[],
    'layout': builtins()[tutorial]!,
    'volume': 1.0,
    'muted': false,
  },
};

class _FakeMultiClipApi extends ProjectApi {
  int updateCalls = 0;
  String? lastEditJson;
  final List<String> deletedAssetIds = [];
  final List<String> revealedAssetIds = [];
  final List<(String, String, int)> thumbnailCalls = [];
  final List<(String, String)> waveformCalls = [];
  List<double> nextAssetWaveform = const [];
  String? nextImportAssetJson;
  String? nextPlaceholderJson;
  String? nextFinalizedJson;

  @override
  Future<String?> getAssetThumbnail(
    String projectId,
    String assetId,
    int timeMs,
  ) async {
    thumbnailCalls.add((projectId, assetId, timeMs));
    return null;
  }

  @override
  Future<List<double>> getAssetWaveform(
    String projectId,
    String assetId,
  ) async {
    waveformCalls.add((projectId, assetId));
    return nextAssetWaveform;
  }

  @override
  Future<String> editorStatus() async => jsonEncode({
    'position': 0,
    'playing': false,
    'saved': 0,
    'progress': 0.0,
    'saveError': '',
    'error': '',
  });

  @override
  Future<List<double>> waveform(String id) async => [];

  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {
    updateCalls++;
    lastEditJson = editJson;
  }

  @override
  Future<void> saveProject() async {}

  @override
  Future<void> editorCommand(EditorAction action, double value) async {}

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
    return nextPlaceholderJson ??
        jsonEncode(
          _makeAsset(
            id: _assetPlaceholder,
            kind: 'ai_placeholder',
            label: label,
            origin: 'placeholder',
            durationMs: durationMs,
            width: width,
            height: height,
            channels: 0,
            tracks: {},
            metadata: {
              'prompt': ?prompt,
              'scriptBeatRef': ?scriptBeatRef,
              'transcriptRef': ?transcriptRef,
            },
          ),
        );
  }

  @override
  Future<String?> importAsset(String projectId) async => nextImportAssetJson;

  @override
  Future<void> deleteAsset(String projectId, String assetId) async {
    deletedAssetIds.add(assetId);
  }

  @override
  Future<void> revealAsset(String projectId, String assetId) async {
    revealedAssetIds.add(assetId);
  }

  @override
  Future<String> finalizeRecordedAsset(
    String projectId,
    String assetId,
    String label,
    String captureMode,
  ) async {
    return nextFinalizedJson ??
        jsonEncode(
          _makeAsset(
            id: assetId,
            kind: captureMode,
            label: label,
            origin: 'recorded',
            durationMs: 6000,
          ),
        );
  }
}

void main() {
  group('EditorController Phase 10 multi-clip mutations', () {
    test('Empty v2 container opens cleanly, adds clip, and undoes back to empty', () {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      expect(e.isEmptyContainer, isTrue);
      expect(e.isMultiClipProject, isTrue);
      expect(e.duration, 0);
      expect(e.clips, isEmpty);
      expect(e.assets, isEmpty);

      final asset = _makeAsset(
        id: _assetScreenOnly,
        kind: 'screen_only',
        label: 'Intro Screen',
        durationMs: 4000,
        channels: 0,
      );
      final clipId = e.addClipFromAsset(asset, startMs: 0);
      expect(clipId, isNotNull);
      expect(e.isEmptyContainer, isFalse);
      expect(e.duration, 4000);
      expect(e.clips.length, 1);

      // Single undo reverts back to empty container without crashing.
      e.undo(false);
      expect(e.isEmptyContainer, isTrue);
      expect(e.clips, isEmpty);
      expect(e.duration, 0);

      // Redo brings it back.
      e.undo(true);
      expect(e.clips.length, 1);
      expect(e.duration, 4000);
    });

    test('dropping a combined take after a camera take keeps its camera and microphone', () {
      final e = EditorController(_FakeMultiClipApi(), _emptyV2Project());
      addTearDown(e.dispose);
      e.addClipFromAsset(_makeAsset(
        id: _assetCamOnly, kind: 'camera_only', label: 'Camera', channels: 0,
        durationMs: 2000,
      ));
      e.addClipFromAsset(_makeAsset(
        id: _assetScreenCam, kind: 'screen_camera', label: 'Combined',
      ), trackId: e.addTrack('video'), startMs: 1000);

      final take = e.clips.where((c) => c['assetId'] == _assetScreenCam);
      expect(take.map((c) => c['sourceRole']).toSet(), {'screen', 'camera', 'audio'});
      expect(take.map((c) => c['timelineStartMs']).toSet(), {2000});
      expect(take.map((c) => c['groupId']).toSet(), {e.groups.single['id']});
      e.undo(false);
      expect(e.clips.single['assetId'], _assetCamOnly);
    });

    test('addClipFromAsset auto-groups screen_camera into screen+camera+audio in 1 undo step', () {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final scAsset = _makeAsset(
        id: _assetScreenCam,
        kind: 'screen_camera',
        label: 'Take 1',
        durationMs: 8000,
      );
      e.addClipFromAsset(scAsset, startMs: 0);

      expect(e.clips.length, 3);
      expect(e.clips.map((c) => c['sourceRole']).toSet(), {'screen', 'camera', 'audio'});
      expect(e.groups.length, 1);
      final group = e.groups.first;
      expect((group['clipIds'] as List).length, 3);
      expect(e.clips.every((c) => c['groupId'] == group['id']), isTrue);
      expect(validateState(assets: e.assets, tracks: e.tracks, clips: e.clips, groups: e.groups), isNull);

      // Single undo removes all 3 clips + group atomically.
      expect(e.history.undoStack.length, 1);
      e.undo(false);
      expect(e.clips, isEmpty);
      expect(e.groups, isEmpty);
    });

    test('addClipFromAsset handles screen_only, camera_only, imported_video, ai_placeholder, flattened_legacy', () {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final imported = _makeAsset(
        id: _assetImported,
        kind: 'imported_video',
        label: 'Intro B-Roll',
        origin: 'imported',
        durationMs: 3000,
        channels: 0,
      );
      // The first imported video creates a track, unmuted.
      e.addClipFromAsset(imported, startMs: 0);
      expect(e.trackOf(e.clips.single)!['name'], 'Video');

      expect(e.clips.single['muted'], isFalse);

      // The next one plays after it on the same track.
      e.addClipFromAsset(imported, startMs: 500);
      expect(e.clips.last['trackId'], e.clips.first['trackId']);
      expect(e.clips.last['timelineStartMs'], 3000);
      expect(e.clips.last['muted'], isFalse);

      // A placeholder follows them with placeholder: true.
      final slot = _makeAsset(
        id: _assetPlaceholder,
        kind: 'ai_placeholder',
        label: 'Diagram Slot',
        origin: 'placeholder',
        durationMs: 4000,
        channels: 0,
        metadata: {'prompt': 'Show flow diagram'},
      );
      e.addClipFromAsset(slot, append: true);
      expect(e.clips.last['sourceRole'], 'video');
      expect(e.clips.last['muted'], isTrue);
      expect(e.clips.last['placeholder'], isTrue);
      expect(e.clips.last['timelineStartMs'], 6000);

      // screen_only + audio auto-groups screen & audio.
      final screenOnly = _makeAsset(
        id: _assetScreenOnly,
        kind: 'screen_only',
        label: 'Code Walkthrough',
        durationMs: 5000,
      );
      e.addClipFromAsset(screenOnly, append: true);
      expect(
        e.clips.where((c) => c['assetId'] == _assetScreenOnly).map((c) => c['sourceRole']).toSet(),
        {'screen', 'audio'},
      );

      // camera_only without audio creates single camera clip.
      final camOnly = _makeAsset(
        id: _assetCamOnly,
        kind: 'camera_only',
        label: 'Outro Cam',
        durationMs: 3000,
        channels: 0,
      );
      e.addClipFromAsset(camOnly, append: true);
      expect(e.clips.last['sourceRole'], 'camera');

      // flattened_legacy follows the other videos.
      final legacy = _makeAsset(
        id: _assetLegacy,
        kind: 'flattened_legacy',
        label: 'Legacy Movie',
        durationMs: 2000,
        channels: 2,
      );
      e.addClipFromAsset(legacy, append: true);
      expect(e.clips.last['sourceRole'], 'video');
      expect(e.clips.last['timelineStartMs'], 10000);
      expect(e.tracks.map((t) => t['name']), ['Camera', 'Video', 'Screen', 'Microphone']);
      expect(validateState(assets: e.assets, tracks: e.tracks, clips: e.clips, groups: e.groups), isNull);
    });

    test('moveClip moves entire group atomically and clamps start >= 0', () {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final sc = _makeAsset(
        id: _assetScreenCam,
        kind: 'screen_camera',
        label: 'Take 1',
        durationMs: 5000,
      );
      final primaryId = e.addClipFromAsset(sc, startMs: 2000)!;

      e.moveClip(primaryId, 5000);
      expect(e.clips.every((c) => c['timelineStartMs'] == 5000), isTrue);
      expect(e.clips.every((c) => c['timelineEndMs'] == 10000), isTrue);

      // Attempt moving below 0 clamps cleanly to 0.
      e.moveClip(primaryId, -3000);
      expect(e.clips.every((c) => c['timelineStartMs'] == 0), isTrue);
      expect(e.clips.every((c) => c['timelineEndMs'] == 5000), isTrue);

      // Single undo restores 5000..10000.
      e.undo(false);
      expect(e.clips.every((c) => c['timelineStartMs'] == 5000), isTrue);
    });

    test('trimClip respects [0, mediaDurationMs] and prevents same-track overlap', () {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final a = _makeAsset(
        id: _assetScreenOnly,
        kind: 'screen_only',
        label: 'A',
        durationMs: 5000,
        channels: 0,
      );
      final firstId = e.addClipFromAsset(a, startMs: 0)!;
      final secondId = e.addClipFromAsset(a, startMs: 6000)!;

      // Trim end past neighbor clamps at neighbor start (6000) and mediaDuration (5000).
      e.trimClip(firstId, newTimelineEndMs: 9000);
      expect(e.clipById(firstId)!['timelineEndMs'], 5000);

      // Trim start of second clip past first clip end clamps to 5000? SourceStart is 0 so cannot go earlier than 0!
      e.trimClip(secondId, newTimelineStartMs: 7000);
      expect(e.clipById(secondId)!['timelineStartMs'], 7000);
      expect(e.clipById(secondId)!['sourceStartMs'], 1000);

      // Now try pulling first clip end past second clip start (7000) — clamped by mediaDuration (5000).
      e.trimClip(firstId, newTimelineEndMs: 4000);
      expect(e.clipById(firstId)!['timelineEndMs'], 4000);
      expect(e.clipById(firstId)!['sourceEndMs'], 4000);

      // Trim start negative clamps to 0.
      e.trimClip(firstId, newTimelineStartMs: -500);
      expect(e.clipById(firstId)!['timelineStartMs'], 0);
      expect(e.clipById(firstId)!['sourceStartMs'], 0);
      expect(hasSameTrackOverlap(e.clips), isFalse);
    });

    test('splitClipAtPlayhead splits linked group into two linked groups in 1 undo step', () {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final sc = _makeAsset(
        id: _assetScreenCam,
        kind: 'screen_camera',
        label: 'Main Take',
        durationMs: 10000,
      );
      e.addClipFromAsset(sc, startMs: 0);
      expect(e.clips.length, 3);
      expect(e.groups.length, 1);

      final undoBefore = e.history.undoStack.length;
      e.position = 4000;
      e.splitClipAtPlayhead();

      expect(e.history.undoStack.length, undoBefore + 1);
      expect(e.clips.length, 6);
      expect(e.groups.length, 2);
      expect(validateState(assets: e.assets, tracks: e.tracks, clips: e.clips, groups: e.groups), isNull);

      final leftClips = e.clips.where((c) => c['timelineEndMs'] == 4000).toList();
      final rightClips = e.clips.where((c) => c['timelineStartMs'] == 4000).toList();
      expect(leftClips.length, 3);
      expect(rightClips.length, 3);
      expect(leftClips.every((c) => c['sourceEndMs'] == 4000), isTrue);
      expect(rightClips.every((c) => c['sourceStartMs'] == 4000), isTrue);
      expect(
        {for (final c in leftClips) c['groupId']}.length,
        1,
      );
      expect(
        {for (final c in rightClips) c['groupId']}.length,
        1,
      );
      expect(leftClips.first['groupId'], isNot(rightClips.first['groupId']));

      // Single undo restores single unsplit 3-clip group!
      e.undo(false);
      expect(e.clips.length, 3);
      expect(e.groups.length, 1);
      expect(e.clips.every((c) => c['timelineEndMs'] == 10000), isTrue);
    });

    test('duplicateClip and reorderClip work cleanly', () {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final a = _makeAsset(
        id: _assetScreenOnly,
        kind: 'screen_only',
        label: 'Part A',
        durationMs: 3000,
        channels: 0,
      );
      final idA = e.addClipFromAsset(a, startMs: 0)!;
      e.duplicateClip(idA);
      expect(e.clips.length, 2);
      final idCopy = e.selectedClipIds.single;
      expect(e.clipById(idCopy)!['timelineStartMs'], 3000);
      expect(e.clipById(idCopy)!['timelineEndMs'], 6000);

      e.trimClip(idCopy, newTimelineEndMs: 5000);
      // Now A is [0..3000] (3s) and Copy is [3000..5000] (2s). Swap Copy earlier!
      e.reorderClip(idCopy, -1);
      expect(e.clipById(idCopy)!['timelineStartMs'], 0);
      expect(e.clipById(idCopy)!['timelineEndMs'], 2000);
      expect(e.clipById(idA)!['timelineStartMs'], 2000);
      expect(e.clipById(idA)!['timelineEndMs'], 5000);
      expect(validateState(assets: e.assets, tracks: e.tracks, clips: e.clips, groups: e.groups), isNull);
    });

    test('groupSelectedClips, renameGroup, updateGroupColor, and ungroupClips', () {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final a1 = _makeAsset(
        id: _assetScreenOnly,
        kind: 'screen_only',
        label: 'Screen',
        durationMs: 4000,
        channels: 0,
      );
      final a2 = _makeAsset(
        id: _assetCamOnly,
        kind: 'camera_only',
        label: 'Cam',
        durationMs: 4000,
        channels: 0,
      );
      final c1 = e.addClipFromAsset(a1, startMs: 0)!;
      final c2 = e.addClipFromAsset(a2, startMs: 0)!;

      e.selectClip(c1);
      e.selectClip(c2, additive: true);
      expect(e.selectedClipIds, {c1, c2});

      final gid = e.groupSelectedClips(name: 'Intro Pair', color: '#14B8A6')!;
      expect(e.groups.length, 1);
      expect(e.groupById(gid)!['name'], 'Intro Pair');
      expect(e.groupById(gid)!['color'], '#14B8A6');

      e.renameGroup(gid, 'Opening');
      e.updateGroupColor(gid, '#6366F1');
      expect(e.groupById(gid)!['name'], 'Opening');
      expect(e.groupById(gid)!['color'], '#6366F1');

      e.ungroupClips(gid);
      expect(e.groups, isEmpty);
      expect(e.clipById(c1)!['groupId'], isNull);
      expect(e.clipById(c2)!['groupId'], isNull);
      expect(validateState(assets: e.assets, tracks: e.tracks, clips: e.clips, groups: e.groups), isNull);
    });

    test('removeClip preserves asset in assets[]; deleteAsset guards references', () async {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final a = _makeAsset(
        id: _assetImported,
        kind: 'imported_video',
        label: 'B-Roll',
        origin: 'imported',
        durationMs: 5000,
        channels: 0,
      );
      final cid = e.addClipFromAsset(a, startMs: 0)!;

      // Deleting referenced asset must throw and NOT call api.deleteAsset.
      await expectLater(e.deleteAsset(_assetImported), throwsStateError);
      expect(api.deletedAssetIds, isEmpty);
      expect(e.assets.length, 1);

      // Removing clip is non-destructive: asset stays in pool.
      e.removeClip(cid);
      expect(e.clips, isEmpty);
      expect(e.assets.length, 1);
      expect(clipUsedCount(e.clips, _assetImported), 0);

      // Now deleting unreferenced asset succeeds.
      await e.deleteAsset(_assetImported);
      expect(api.deletedAssetIds, [_assetImported]);
      expect(e.assets, isEmpty);
    });

    test('asset pool bridge: createAiPlaceholderAsset, importMediaAsset, registerRecordedAsset', () async {
      final api = _FakeMultiClipApi();
      api.nextImportAssetJson = jsonEncode(
        _makeAsset(
          id: _assetImported,
          kind: 'imported_video',
          label: 'Imported.mp4',
          origin: 'imported',
          durationMs: 4500,
          channels: 0,
        ),
      );
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final slot = await e.createAiPlaceholderAsset(
        const AiPlaceholderDraft(
          label: 'Architecture Diagram',
          durationMs: 5000,
          width: 1920,
          height: 1080,
          prompt: 'Animate boxes',
        ),
      );
      expect(slot?['kind'], 'ai_placeholder');
      expect(e.assets.length, 1);

      final imported = await e.importMediaAsset();
      expect(imported?['id'], _assetImported);
      expect(e.assets.length, 2);

      final recorded = await e.registerRecordedAsset(
        const StudioCaptureResult(
          projectId: _projectId,
          assetId: _assetScreenCam,
          captureMode: CaptureMode.screenCamera,
          durationMs: 6000,
        ),
        autoPlace: true,
      );
      expect(recorded?['kind'], 'screen_camera');
      expect(e.assets.length, 3);
      expect(e.clips.length, 3); // auto-grouped screen + camera + audio
      expect(e.groups.length, 1);
    });

    test('migrated v2 project shrinks duration when last clip is shortened or deleted', () {
      final api = _FakeMultiClipApi();
      final asset = _makeAsset(
        id: _assetScreenOnly,
        kind: 'screen_only',
        label: 'Migrated Take',
        durationMs: 10000,
        channels: 0,
      );
      const clipId = '33333333-3333-4333-8333-333333333001';
      final migrated = _emptyV2Project(
        version: 2,
        assets: [asset],
        clips: [
          {
            'id': clipId,
            'assetId': _assetScreenOnly,
            'track': 'screen',
            'sourceStartMs': 0,
            'sourceEndMs': 10000,
            'timelineStartMs': 0,
            'timelineEndMs': 10000,
            'label': 'Migrated Take',
            'groupId': null,
            'muted': true,
            'volume': 0.0,
            'fitMode': 'fit',
            'layerOverride': null,
            'zIndex': 0,
            'placeholder': false,
          },
        ],
      );
      // Stale v1 ranges remain in edit['ranges'].
      migrated['edit']['ranges'] = [
        [0, 10000],
      ];
      migrated['duration'] = 10000;
      migrated['editedDuration'] = 10000;

      final e = EditorController(api, migrated);
      addTearDown(e.dispose);

      expect(e.isMultiClipProject, isTrue);
      expect(e.duration, 10000);

      // (a) Shortening the only clip shrinks duration immediately instead of staying pinned to ranges.
      e.trimClip(clipId, newTimelineEndMs: 4000);
      expect(e.duration, 4000);
      expect(e.project['editedDuration'], 4000);

      // (b) Deleting the last clip shrinks duration to 0 even with stale edit['ranges'] and retained asset.
      e.removeClip(clipId);
      expect(e.clips, isEmpty);
      expect(e.assets.length, 1);
      expect(e.isEmptyContainer, isFalse);
      expect(e.isMultiClipProject, isTrue);
      expect(e.duration, 0);
      expect(e.project['editedDuration'], 0);
    });
  });

  group('tracks', () {
    EditorController open([Json? project]) {
      final e = EditorController(
        _FakeMultiClipApi(),
        project ?? _emptyV2Project(),
      );
      addTearDown(e.dispose);
      return e;
    }

    Json take({String kind = 'screen_camera', int durationMs = 4000}) =>
        _makeAsset(
          id: switch (kind) {
            'screen_camera' => _assetScreenCam,
            'screen_only' => _assetScreenOnly,
            'camera_only' => _assetCamOnly,
            _ => _assetImported,
          },
          kind: kind,
          label: kind,
          durationMs: durationMs,
          origin: kind == 'imported_video' ? 'imported' : 'recorded',
        );
    List<Object?> names(EditorController e) => [
      for (final t in e.tracks) t['name'],
    ];
    String idOf(EditorController e, String name) =>
        e.tracks.firstWhere((t) => t['name'] == name)['id'] as String;
    Json roleClip(EditorController e, String role) =>
        e.clips.firstWhere((c) => c['sourceRole'] == role);
    void oneStep(EditorController e, bool Function() run) {
      final before = clone(e.edit);
      final steps = e.history.undoStack.length;
      expect(run(), isTrue, reason: e.error);
      expect(e.history.undoStack.length, steps + 1);
      expect(e.project['tracks'], e.tracks);
      expect(
        validateState(
          assets: e.assets,
          tracks: e.tracks,
          clips: e.clips,
          groups: e.groups,
        ),
        isNull,
      );
      final after = clone(e.edit);
      e.undo(false);
      expect(e.edit, before);
      e.undo(true);
      expect(e.edit, after);
    }

    void refused(EditorController e, void Function() run, String message) {
      final before = clone(e.edit);
      e.error = null;
      run();
      expect(e.error, message);
      expect(e.edit, before);
    }

    test('a v2 project opens as v3 without an undo step', () {
      final v2 = _emptyV2Project(
        version: 2,
        assets: [take()],
        clips: [
          for (final (i, lane) in ['screen', 'camera', 'audio'].indexed)
            {
              'id': '33333333-3333-4333-8333-33333333300$i',
              'assetId': _assetScreenCam,
              'track': lane,
              'sourceStartMs': 0,
              'sourceEndMs': 4000,
              'timelineStartMs': 0,
              'timelineEndMs': 4000,
              'label': null,
              'groupId': null,
              'muted': lane != 'audio',
              'volume': lane == 'audio' ? 1.0 : 0.0,
              'fitMode': 'fit',
              'layerOverride': null,
              'zIndex': i,
              'placeholder': false,
            },
        ],
      );
      final e = open(v2);
      expect(e.project['version'], 3);
      expect(names(e), ['Camera', 'Screen', 'Audio']);
      expect(e.history.undoStack, isEmpty);
      expect(e.edit['tracks'], e.project['tracks']);
      expect(e.duration, 4000);
      expect(e.activeAudioClips, hasLength(1));
      expect(e.effectiveClipLayerStyle(roleClip(e, 'camera'))['x'], 1646);
      oneStep(e, () => e.renameTrack(idOf(e, 'Audio'), 'Voice'));
    });

    test('a take creates Camera, Screen and Microphone with frames', () {
      final e = open();
      oneStep(e, () => e.addClipFromAsset(take()) != null);
      expect(names(e), ['Camera', 'Screen', 'Microphone']);
      expect(e.clips.every((c) => c['layerOverride'] == null), isTrue);
      expect(e.tracks[0]['frame']['x'], 1646);
      expect(e.tracks[1]['frame']['width'], 1632);
      expect(roleClip(e, 'camera')['fitMode'], 'fill');
      expect(e.groups.single['clipIds'], hasLength(3));
    });

    test('a recording fills the tracks an empty preset set up', () {
      final e = open();
      oneStep(e, () => e.applyLayoutPreset(builtins()[tutorial]!));
      expect(names(e), ['Camera', 'Screen', 'Microphone']);
      final ids = [for (final t in e.tracks) t['id']];
      e.addClipFromAsset(take());
      expect([for (final t in e.tracks) t['id']], ids);
      expect(e.clips.map((c) => c['trackId']).toSet(), ids.toSet());
      expect(e.clips.every((c) => c['layerOverride'] == null), isTrue);
      expect(e.effectivePreviewLayout['camera']['width'], 262);
    });

    test('append goes to the end of the target tracks only', () {
      final e = open();
      e.addClipFromAsset(take(durationMs: 4000), startMs: 0);
      e.addClipFromAsset(
        take(kind: 'imported_video', durationMs: 9000),
        startMs: 0,
      );
      expect(names(e), ['Video', 'Camera', 'Screen', 'Microphone']);
      e.addClipFromAsset(take(kind: 'screen_only'), append: true);
      final added = e.clips.where((c) => c['assetId'] == _assetScreenOnly);
      expect(added.map((c) => c['timelineStartMs']).toSet(), {4000});
      expect(e.duration, 9000);
    });

    test('append that needs a new track starts after everything else', () {
      final e = open();
      e.addClipFromAsset(take(kind: 'imported_video'), append: true);
      expect(e.clips.single['timelineStartMs'], 0);
      e.addClipFromAsset(take(kind: 'screen_only'), append: true);
      final added = e.clips.where((c) => c['assetId'] == _assetScreenOnly);
      expect(added.map((c) => c['timelineStartMs']).toSet(), {4000});
      // A locked track is not suitable, so this one also needs a new track.
      e.updateTrack(idOf(e, 'Video'), {'locked': true});
      e.addClipFromAsset(take(kind: 'imported_video'), append: true);
      expect(e.clips.last['timelineStartMs'], 8000);
    });

    test('an asset never lands beside the track it was given', () {
      final e = open();
      final sound = e.addTrack('audio', name: 'Voice')!;
      final video = e.addTrack('video')!;
      refused(
        e,
        () => e.addClipFromAsset(take(kind: 'imported_video'), trackId: sound),
        'Track "Voice" does not take this asset.',
      );
      e.updateTrack(video, {'locked': true});
      refused(
        e,
        () => e.addClipFromAsset(take(kind: 'imported_video'), trackId: video),
        'Track "Video" is locked.',
      );
    });

    test('without clips the canvas boxes edit the preset tracks', () {
      final e = open();
      e.applyLayoutPreset(builtins()[tutorial]!);
      expect(e.emptyTrackFrames.map((t) => t['name']), ['Screen', 'Camera']);
      oneStep(e, () {
        e.changeLayout((l) => l['camera']['x'] = 100.0);
        return true;
      });
      expect(e.tracks[0]['frame']['x'], 100);
      expect(e.canvasBoxes['camera']['x'], 100);
      expect(e.currentPreset()['camera']['x'], 100);
      e.updateTrack(idOf(e, 'Camera'), {'locked': true});
      expect(e.canvasBoxes['camera']['visible'], isFalse);
      e.addClipFromAsset(take(kind: 'screen_only'));
      expect(e.emptyTrackFrames, isEmpty);
    });

    test('the requested track wins, then the selected one', () {
      final e = open();
      final a = e.addTrack('video', name: 'A')!;
      final b = e.addTrack('video', name: 'B')!;
      final sound = e.addTrack('audio')!;
      final video = take(kind: 'imported_video');
      e.selectTrack(a);
      expect(e.selectedTrack!['name'], 'A');
      e.addClipFromAsset(video);
      e.addClipFromAsset(video, trackId: b);
      expect(e.clips.map((c) => c['trackId']), [a, b]);
      e.addClipFromAsset(take(kind: 'camera_only'), trackId: a, append: true);
      expect(e.clipsOnTrack(a).last['sourceRole'], 'camera');
      expect(e.clipsOnTrack(a).last['timelineStartMs'], 4000);
      expect(e.clipsOnTrack(sound).single['sourceRole'], 'audio');
      refused(
        e,
        () => e.addClipFromAsset(video, trackId: _projectId),
        'Track not found.',
      );
      e.deleteTrack(a);
      expect(e.selectedTrackId, isNull);
      expect(e.assets, isNotEmpty);
    });

    test('moveClip changes track only within a kind', () {
      final e = open();
      final clip = e.addClipFromAsset(take(kind: 'imported_video'))!;
      final top = e.addTrack('video', name: 'Top')!;
      final sound = e.addTrack('audio')!;
      oneStep(e, () {
        e.moveClip(clip, 0, targetTrackId: top);
        return e.clipById(clip)!['trackId'] == top;
      });
      expect(e.clipById(clip)!['sourceRole'], 'video');
      refused(
        e,
        () => e.moveClip(clip, 0, targetTrackId: sound),
        'Track "Audio" does not take this clip.',
      );
    });

    test('track commands are one undo step each', () {
      final e = open();
      e.addClipFromAsset(take());
      final camera = idOf(e, 'Camera'), screen = idOf(e, 'Screen');
      oneStep(e, () => e.addTrack('video', name: 'Camera', index: 1) != null);
      expect(names(e), ['Camera', 'Camera 2', 'Screen', 'Microphone']);
      oneStep(e, () => e.addTrack('audio', index: 0) != null);
      expect(names(e)[3], 'Audio');
      oneStep(e, () => e.renameTrack(camera, ' Face '));
      oneStep(
        e,
        () => e.updateTrack(camera, {
          'hidden': true,
          'height': 80,
          'color': '#14B8A6',
        }),
      );
      expect(e.trackOf(roleClip(e, 'camera'))!['hidden'], isTrue);
      oneStep(e, () => e.moveTrackTo(camera, 99));
      expect(names(e).sublist(0, 3), ['Camera 2', 'Screen', 'Face']);
      oneStep(e, () => e.duplicateTrack(screen) != null);
      expect(names(e).sublist(0, 3), ['Camera 2', 'Screen 2', 'Screen']);
      final copy = e.clipsOnTrack(idOf(e, 'Screen 2')).single;
      expect(copy['groupId'], isNull);
      expect(copy['id'], isNot(e.clipsOnTrack(screen).single['id']));
      oneStep(e, () => e.deleteEmptyTracks() == 2);
      expect(e.deleteEmptyTracks(), 0);
      oneStep(e, () => e.deleteTrack(camera));
      expect(e.groups.single['clipIds'], hasLength(2));
      expect(e.assets, hasLength(1));

      refused(e, () => e.renameTrack(screen, ' '), 'Track name cannot be empty.');
      refused(
        e,
        () => e.updateTrack(screen, {'kind': 'audio'}),
        'Track field "kind" cannot be changed here.',
      );
      refused(
        e,
        () => e.updateTrack(screen, {'height': 5}),
        'Track height must be between 32 and 160.',
      );
    });

    test('a locked track refuses edits and says so', () {
      final e = open();
      e.addClipFromAsset(take());
      final track = idOf(e, 'Camera');
      final clip = roleClip(e, 'camera')['id'] as String;
      final screenClip = roleClip(e, 'screen')['id'] as String;
      e.updateTrack(track, {'locked': true});
      e.position = 2000;
      for (final edit in <void Function()>[
        () => e.addClipFromAsset(take(kind: 'camera_only'), trackId: track),
        () => e.moveClip(screenClip, 1000), // Linked to the locked clip.
        () => e.trimClip(clip, newTimelineEndMs: 3000),
        () => e.splitClipAtPlayhead(clipId: clip),
        () => e.duplicateClip(clip),
        () => e.removeClip(clip),
        () => e.setClipVisibility(clip, false),
        () => e.changeLayout((l) => l['camera']['x'] = 0.0),
        () => e.updateClipProps(clip, (c) => c['volume'] = .5),
        () => e.applyClipFrameToTrackFrame(clip),
        () => e.deleteTrack(track),
      ]) {
        refused(e, edit, 'Track "Camera" is locked.');
      }
      // Automatic placement goes round it, and it can be unlocked again.
      e.addClipFromAsset(take(kind: 'camera_only'), append: true);
      expect(names(e), contains('Camera 2'));
      expect(e.updateTrack(track, {'locked': false}), isTrue);
      e.ungroupClips(e.groups.first['id'] as String);
      e.trimClip(clip, newTimelineEndMs: 3000);
      expect(e.clipById(clip)!['timelineEndMs'], 3000);
    });

    test('clip frames can return to, or become, the track frame', () {
      final e = open();
      e.addClipFromAsset(take(kind: 'camera_only'), startMs: 0);
      e.addClipFromAsset(take(kind: 'camera_only'), append: true);
      final track = idOf(e, 'Camera');
      final [first, second] = [
        for (final c in e.clipsOnTrack(track)) c['id'] as String,
      ];
      e.setClipVisibility(first, false);
      expect(e.clipsWithOwnFrame, 0);
      e.setClipVisibility(first, true);
      expect(e.clipById(first)!['layerOverride'], isNull);

      e.selectClip(first);
      e.changeLayout((l) => l['camera']['width'] = 900.0);
      e.setClipVisibility(first, false);
      expect(e.clipsWithOwnFrame, 1);
      oneStep(e, () => e.useTrackFrame(first));
      expect(e.clipsWithOwnFrame, 0);
      expect(EditorController.isClipHidden(e.clipById(first)!), isTrue);
      expect(e.clipById(first)!['layerOverride']['width'], 1920);
      e.undo(false);

      oneStep(e, () => e.applyClipFrameToTrackFrame(first));
      expect(e.trackOf(e.clipById(second)!)!['frame']['width'], 900);
      expect(e.trackOf(e.clipById(second)!)!['frame']['visible'], isTrue);
      expect(e.effectiveClipLayerStyle(e.clipById(second)!)['width'], 900);
      expect(EditorController.isClipHidden(e.clipById(first)!), isTrue);

      e.selectClip(second);
      e.changeLayout((l) => l['camera']['width'] = 500.0);
      oneStep(e, () => e.useTrackFrameForTrack(track));
      expect(e.clipsWithOwnFrame, 0);
    });

    test('a preset over clips changes tracks, never clips or locked frames', () {
      final e = open();
      e.addClipFromAsset(take());
      final preset = builtins().values.firstWhere(
        (p) => p['width'] == 1080 && p['camera']['visible'] == true,
      );
      final clipsBefore = clone({'clips': e.clips});
      oneStep(e, () => e.applyLayoutPreset(preset));
      expect({'clips': e.clips}, clipsBefore);
      expect(e.layout['width'], 1920);
      expect(e.tracks[0]['frame']['x'], isNot(1646));

      e.selectClip(roleClip(e, 'camera')['id'] as String);
      e.changeLayout((l) => l['camera']['width'] = 300.0);
      e.setClipVisibility(roleClip(e, 'camera')['id'] as String, false);
      e.updateTrack(idOf(e, 'Screen'), {'locked': true});
      final screen = clone(e.tracks[1]['frame'] as Json);
      oneStep(e, () => e.applyLayoutPreset(builtins()[tutorial]!));
      expect(roleClip(e, 'camera')['layerOverride']['width'], 300);
      expect(e.tracks[1]['frame'], screen);
      oneStep(
        e,
        () => e.applyLayoutPreset(
          preset,
          resetFrames: true,
          changeCanvas: true,
        ),
      );
      expect(e.layout['width'], 1080);
      expect(e.clipsWithOwnFrame, 0);
      expect(EditorController.isClipHidden(roleClip(e, 'camera')), isTrue);
      // The locked frame only follows the canvas.
      expect(
        e.tracks[1]['frame']['x'],
        closeTo((screen['x'] as num) * 1080 / 1920, .001),
      );

      final saved = e.currentPreset();
      expect(saved['slots'].map((s) => s['name']), names(e));
      final other = open();
      other.applyClipPreset(saved);
      expect(names(other), names(e));
      expect(other.layout.containsKey('slots'), isFalse);
      expect(other.layout['width'], 1080);
    });

    test('muted and soloed tracks decide which sound is analysed', () {
      final e = open();
      e.addClipFromAsset(take());
      final mic = idOf(e, 'Microphone');
      expect(e.activeAudioClips.single['trackId'], mic);
      e.updateTrack(mic, {'muted': true});
      expect(e.activeAudioClips, isEmpty);
    });
  });

  group('TimelineView v2 & ClipInspector widgets', () {
    testWidgets('renders empty container drop zone and toggles snap + Copy AI Prompt', (tester) async {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);
      var promptTapped = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 280,
              child: TimelineView(
                e,
                onCopyAiPrompt: () => promptTapped++,
              ),
            ),
          ),
        ),
      );

      // Without tracks there is a prompt instead of fixed lanes.
      expect(find.text('Choose a layout or add a track'), findsOneWidget);
      expect(find.text('Add video track'), findsOneWidget);
      for (final name in builtins().keys) {
        expect(find.text(name), findsOneWidget);
      }
      expect(find.text('Overlay'), findsNothing);

      // Toggle snap.
      expect(e.view.snap, isTrue);
      await tester.tap(find.byTooltip('Snap to edges & playhead'));
      await tester.pump();
      expect(e.view.snap, isFalse);

      // Tap Copy AI Prompt toolbar button.
      await tester.tap(find.text('Copy AI Prompt'));
      await tester.pump();
      expect(promptTapped, 1);
    });

    testWidgets('renders grouped clips, AI Slot badge, and context menu', (tester) async {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final sc = _makeAsset(
        id: _assetScreenCam,
        kind: 'screen_camera',
        label: 'Grouped Take',
        durationMs: 6000,
      );
      e.addClipFromAsset(sc, startMs: 0);

      final slot = _makeAsset(
        id: _assetPlaceholder,
        kind: 'ai_placeholder',
        label: 'Hero Diagram',
        origin: 'placeholder',
        durationMs: 4000,
        channels: 0,
      );
      e.addClipFromAsset(slot, startMs: 6000);
      e.clearClipSelection();

      var promptTapped = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 1100,
              height: 300,
              child: ListenableBuilder(
                listenable: e,
                builder: (_, _) => TimelineView(
                  e,
                  onCopyAiPrompt: () => promptTapped++,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('AI Slot'), findsOneWidget);
      expect(find.text('Hero Diagram'), findsOneWidget);
      expect(find.text('Grouped Take'), findsWidgets);
      expect(find.byIcon(Icons.link_rounded), findsWidgets);

      // Right-click AI slot clip to open context menu.
      await tester.tap(
        find.text('Hero Diagram'),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('Split at playhead'), findsOneWidget);
      expect(find.text('Duplicate'), findsOneWidget);
      expect(find.text('Remove from timeline'), findsOneWidget);

      await tester.tap(find.text('Copy AI Prompt').last);
      await tester.pumpAndSettle();
      expect(promptTapped, 1);
    });

    testWidgets('ClipInspector disables layer controls for flattened_legacy asset', (tester) async {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final legacy = _makeAsset(
        id: _assetLegacy,
        kind: 'flattened_legacy',
        label: 'Old Export',
        durationMs: 5000,
      );
      e.addClipFromAsset(legacy, startMs: 0);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 300,
              child: SingleChildScrollView(
                child: ClipInspector(
                  editor: e,
                  clip: e.selectedClip!,
                  onCopyAiPrompt: () {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(
        find.text(
          'Flattened legacy asset — independent layer geometry controls are disabled.',
        ),
        findsOneWidget,
      );
      // Stacking belongs to the track; this one has nowhere to go.
      for (final icon in [
        Icons.arrow_upward_rounded,
        Icons.arrow_downward_rounded,
      ]) {
        expect(
          tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon))
              .onPressed,
          isNull,
        );
      }
      for (final mode in ['Fit', 'Fill']) {
        expect(
          tester.widget<InkWell>(find.widgetWithText(InkWell, mode)).onTap,
          isNull,
        );
      }
      expect(find.text('Edit on canvas'), findsNothing);
      expect(find.text('Apply frame to track'), findsNothing);
    });

    testWidgets('trackpad pinch (PointerPanZoom) zooms timeline smoothly and ignores plain pan', (tester) async {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final asset = _makeAsset(
        id: _assetScreenOnly,
        kind: 'screen_only',
        label: 'Demo Recording',
        durationMs: 30000,
        channels: 0,
      );
      e.addClipFromAsset(asset, startMs: 0);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 260,
              child: TimelineView(e),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1×'), findsOneWidget);

      final scrollRect = tester.getRect(
        find.descendant(
          of: find.byType(TimelineView),
          matching: find.byType(Scrollbar),
        ),
      );
      final center = scrollRect.center;

      // Plain two-finger trackpad scroll (scale == 1.0) must NOT zoom.
      await tester.sendEventToBinding(
        PointerPanZoomStartEvent(position: center, pointer: 10),
      );
      await tester.sendEventToBinding(
        PointerPanZoomUpdateEvent(
          position: center,
          pointer: 10,
          pan: const Offset(-40, 0),
          panDelta: const Offset(-40, 0),
          scale: 1.0,
        ),
      );
      await tester.sendEventToBinding(
        PointerPanZoomEndEvent(position: center, pointer: 10),
      );
      await tester.pumpAndSettle();
      expect(find.text('1×'), findsOneWidget);

      // Two-finger trackpad pinch out to 1.5× updates zoom readout smoothly.
      await tester.sendEventToBinding(
        PointerPanZoomStartEvent(position: center, pointer: 11),
      );
      await tester.sendEventToBinding(
        PointerPanZoomUpdateEvent(
          position: center,
          pointer: 11,
          scale: 1.5,
        ),
      );
      await tester.pump();
      expect(find.text('1.5×'), findsOneWidget);

      await tester.sendEventToBinding(
        PointerPanZoomUpdateEvent(
          position: center,
          pointer: 11,
          scale: 2.0,
        ),
      );
      await tester.sendEventToBinding(
        PointerPanZoomEndEvent(position: center, pointer: 11),
      );
      await tester.pumpAndSettle();
      expect(find.text('2×'), findsOneWidget);
    });

    testWidgets('touchscreen two-finger pinch zooms timeline in and back out', (tester) async {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final asset = _makeAsset(
        id: _assetScreenOnly,
        kind: 'screen_only',
        label: 'Touch Demo',
        durationMs: 30000,
        channels: 0,
      );
      e.addClipFromAsset(asset, startMs: 0);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 260,
              child: TimelineView(e),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1×'), findsOneWidget);

      final scrollRect = tester.getRect(
        find.descendant(
          of: find.byType(TimelineView),
          matching: find.byType(Scrollbar),
        ),
      );
      final c = scrollRect.center;

      final f1 = await tester.startGesture(
        Offset(c.dx - 50, c.dy),
        kind: PointerDeviceKind.touch,
        pointer: 21,
      );
      final f2 = await tester.startGesture(
        Offset(c.dx + 50, c.dy),
        kind: PointerDeviceKind.touch,
        pointer: 22,
      );
      await tester.pump();

      // Spread fingers from 100px apart to 200px apart => 2× zoom.
      await f1.moveBy(const Offset(-50, 0));
      await f2.moveBy(const Offset(50, 0));
      await tester.pumpAndSettle();
      expect(find.text('2×'), findsOneWidget);

      // Pinch fingers back together to 100px apart => 1× zoom.
      await f1.moveBy(const Offset(50, 0));
      await f2.moveBy(const Offset(-50, 0));
      await f1.up();
      await f2.up();
      await tester.pumpAndSettle();
      expect(find.text('1×'), findsOneWidget);
    });

    testWidgets('PointerScaleEvent zooms timeline smoothly', (tester) async {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final asset = _makeAsset(
        id: _assetScreenOnly,
        kind: 'screen_only',
        label: 'Scale Demo',
        durationMs: 30000,
        channels: 0,
      );
      e.addClipFromAsset(asset, startMs: 0);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 260,
              child: TimelineView(e),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final scrollRect = tester.getRect(
        find.descendant(
          of: find.byType(TimelineView),
          matching: find.byType(Scrollbar),
        ),
      );
      await tester.sendEventToBinding(
        PointerScaleEvent(
          position: scrollRect.center,
          scale: 2.5,
          kind: PointerDeviceKind.trackpad,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2.5×'), findsOneWidget);
    });

    testWidgets('Group button is always visible with 2+ clips and opens picker dialog', (tester) async {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final a1 = _makeAsset(
        id: _assetScreenOnly,
        kind: 'screen_only',
        label: 'Screen Part',
        durationMs: 6000,
        channels: 0,
      );
      final a2 = _makeAsset(
        id: _assetCamOnly,
        kind: 'camera_only',
        label: 'Cam Part',
        durationMs: 6000,
        channels: 0,
      );
      e.addClipFromAsset(a1, startMs: 0);
      e.addClipFromAsset(a2, startMs: 0);
      e.clearClipSelection();

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 280,
              child: ListenableBuilder(
                listenable: e,
                builder: (_, _) => TimelineView(e),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Even with zero clips selected, the Group button is visible and clickable.
      expect(find.text('Group'), findsOneWidget);
      await tester.tap(find.text('Group'));
      await tester.pumpAndSettle();

      expect(find.text('Group Clips'), findsOneWidget);
      final checkboxes = find.byType(CheckboxListTile);
      expect(checkboxes, findsNWidgets(2));
      await tester.tap(checkboxes.at(0));
      await tester.tap(checkboxes.at(1));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'My Pair');
      await tester.tap(find.text('Group 2 clips'));
      await tester.pumpAndSettle();

      expect(e.groups.length, 1);
      expect(e.groups.first['name'], 'My Pair');
      expect((e.groups.first['clipIds'] as List).length, 2);
    });

    testWidgets('Select button toggles Done; clicking Select cancels, clicking Done with 2+ clips groups', (tester) async {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final a1 = _makeAsset(
        id: _assetScreenOnly,
        kind: 'screen_only',
        label: 'Screen Clip',
        durationMs: 6000,
        channels: 0,
      );
      final a2 = _makeAsset(
        id: _assetCamOnly,
        kind: 'camera_only',
        label: 'Cam Clip',
        durationMs: 6000,
        channels: 0,
      );
      e.addClipFromAsset(a1, startMs: 0);
      e.addClipFromAsset(a2, startMs: 0);
      e.clearClipSelection();

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 280,
              child: ListenableBuilder(
                listenable: e,
                builder: (_, _) => TimelineView(e),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially Done is hidden.
      expect(find.text('Select'), findsOneWidget);
      expect(find.text('Done'), findsNothing);

      // Click Select -> enters mode and shows Done next to it.
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_unchecked_rounded), findsNWidgets(2));

      // Click Select again -> deselects and hides Done (does NOT group).
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsNothing);
      expect(e.groups, isEmpty);

      // Re-enter Select, pick 2 clips, click Select again -> still does NOT group.
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Screen Clip'));
      await tester.pumpAndSettle();
      expect(find.text('Select (1)'), findsOneWidget);
      await tester.tap(find.text('Cam Clip'));
      await tester.pumpAndSettle();
      expect(find.text('Select (2)'), findsOneWidget);
      await tester.tap(find.text('Select (2)'));
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsNothing);
      expect(e.groups, isEmpty);

      // Re-enter Select with 2 clips selected, click Done -> creates group and exits!
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(e.groups.length, 1);
      expect((e.groups.first['clipIds'] as List).length, 2);
      expect(find.text('Done'), findsNothing);
    });

    testWidgets('Hide/Show button appears for non-audio clips only and toggles visibility with undo', (tester) async {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final sc = _makeAsset(
        id: _assetScreenCam,
        kind: 'screen_camera',
        label: 'Take 1',
        durationMs: 6000,
      );
      e.addClipFromAsset(sc, startMs: 0);
      final screenClip = e.clips.firstWhere((c) => c['sourceRole'] == 'screen');
      final audioClip = e.clips.firstWhere((c) => c['sourceRole'] == 'audio');

      // Select audio-only clip: Hide button must NOT appear.
      e.selectClip(audioClip['id'] as String);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 280,
              child: ListenableBuilder(
                listenable: e,
                builder: (_, _) => TimelineView(e),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Hide selected'), findsNothing);
      expect(find.byTooltip('Show selected'), findsNothing);

      // Select screen clip: Hide button appears and hides it in 1 undo step.
      e.selectClip(screenClip['id'] as String);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Hide selected'), findsOneWidget);

      await tester.tap(find.byTooltip('Hide selected'));
      await tester.pumpAndSettle();

      expect(
        EditorController.isClipHidden(e.clipById(screenClip['id'] as String)!),
        isTrue,
      );
      expect(find.byTooltip('Show selected'), findsOneWidget);

      // Undo restores visibility cleanly.
      e.undo(false);
      await tester.pumpAndSettle();
      expect(
        EditorController.isClipHidden(e.clipById(screenClip['id'] as String)!),
        isFalse,
      );
      expect(find.byTooltip('Hide selected'), findsOneWidget);
    });

    testWidgets('video clips request frame thumbnails and audio clips render ClipWavePainter waveform', (tester) async {
      final api = _FakeMultiClipApi()
        ..nextAssetWaveform = [0.2, 0.8, 0.4, 0.9, 0.3, 0.6];
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final sc = _makeAsset(
        id: _assetScreenCam,
        kind: 'screen_camera',
        label: 'Take 1',
        durationMs: 6000,
      );
      final slot = _makeAsset(
        id: _assetPlaceholder,
        kind: 'ai_placeholder',
        label: 'AI Slot',
        origin: 'placeholder',
        durationMs: 4000,
        channels: 0,
      );
      e.addClipFromAsset(sc, startMs: 0);
      e.addClipFromAsset(slot, startMs: 6000);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 280,
              child: ListenableBuilder(
                listenable: e,
                builder: (_, _) => TimelineView(e),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Video clips (screen + camera) requested thumbnails; ai_placeholder did not.
      expect(
        api.thumbnailCalls.any((c) => c.$2 == _assetScreenCam),
        isTrue,
      );
      expect(
        api.thumbnailCalls.any((c) => c.$2 == _assetPlaceholder),
        isFalse,
      );

      // Audio clip requested per-asset waveform and rendered ClipWavePainter.
      expect(
        api.waveformCalls.any((c) => c.$2 == _assetScreenCam),
        isTrue,
      );
      final wavePaint = tester.widgetList<CustomPaint>(find.byType(CustomPaint))
          .where((cp) => cp.painter is ClipWavePainter);
      expect(wavePaint, isNotEmpty);
      final painter = wavePaint.first.painter! as ClipWavePainter;
      expect(painter.peaks, [0.2, 0.8, 0.4, 0.9, 0.3, 0.6]);
      expect(painter.gain, greaterThan(0));
    });

    test('per-clip framing: effectivePreviewLayout and changeLayout isolate clip layerOverride', () {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final camAsset = _makeAsset(
        id: _assetCamOnly,
        kind: 'camera_only',
        label: 'Cam 1',
        durationMs: 10000,
        channels: 0,
      );
      e.addClipFromAsset(camAsset, startMs: 0);
      final clip1Id = e.clips.first['id'] as String;
      e.addClipFromAsset(camAsset, startMs: 10000);
      final clip2Id = e.clips.last['id'] as String;

      // Each camera-only take starts full canvas.
      expect(e.effectivePreviewLayout['camera']['width'], 1920.0);

      // Select clip 1 and move its camera frame to Side-by-Side (1424, 24, 472x1032).
      e.selectClip(clip1Id);
      e.changeLayout((layout) {
        layout['camera']['x'] = 1424.0;
        layout['camera']['y'] = 24.0;
        layout['camera']['width'] = 472.0;
        layout['camera']['height'] = 1032.0;
      });

      // Clip 1 owns the custom frame; project default and clip 2 stay untouched!
      expect(e.clipById(clip1Id)!['layerOverride']['x'], 1424.0);
      expect(e.clipById(clip2Id)!['layerOverride'], isNull);
      expect(e.effectiveClipLayerStyle(e.clipById(clip2Id)!)['x'], 0.0);
      expect(e.layout['camera']['x'], 1646.0);

      // effectivePreviewLayout reflects clip 1 when selected...
      expect(e.effectivePreviewLayout['camera']['x'], 1424.0);
      expect(e.effectivePreviewLayout['camera']['height'], 1032.0);

      // ...and reflects clip 2's layout default when clip 2 is selected.
      e.selectClip(clip2Id);
      expect(e.effectivePreviewLayout['camera']['x'], 0.0);
    });

    test('a combined take starts in tutorial framing after a full-canvas camera take', () {
      final e = EditorController(_FakeMultiClipApi(), _emptyV2Project());
      addTearDown(e.dispose);
      final first = e.addClipFromAsset(_makeAsset(
        id: _assetCamOnly, kind: 'camera_only', label: 'Intro', channels: 0,
      ))!;
      e.addClipFromAsset(_makeAsset(id: _assetScreenCam, kind: 'screen_camera', label: 'Demo'), append: true);
      final combined = e.clips.firstWhere((c) => c['sourceRole'] == 'camera' && c['assetId'] == _assetScreenCam);
      expect(combined['layerOverride']['x'], 1646);
      final saved = clone(combined['layerOverride']);
      e.selectClip(first);
      e.applyClipPreset(builtins().values.firstWhere((p) => p['width'] != 1920 || p['height'] != 1080));
      expect(e.clipById(combined['id'])!['layerOverride'], saved);
      expect(e.layout['width'], 1920);
      expect(
        e.effectiveClipLayerStyle(e.clipById(first)!)['width'],
        isNot(1920),
      );
    });

    test('deleting every clip and asset never brings the recording back', () async {
      Json converted({bool emptied = false}) {
        final asset = _makeAsset(
          id: _assetCamOnly, kind: 'camera_only', label: 'Intro', channels: 0,
        );
        final seed = EditorController(_FakeMultiClipApi(), _emptyV2Project());
        seed.addClipFromAsset(asset);
        final project = _emptyV2Project(
          assets: emptied ? [] : [asset],
          tracks: seed.tracks,
          clips: emptied ? [] : seed.clips,
        );
        seed.dispose();
        project['edit']['ranges'] = [[0, 10000]];
        if (emptied) project['sourcesAdopted'] = true;
        return project;
      }

      final e = EditorController(_FakeMultiClipApi(), converted());
      addTearDown(e.dispose);
      expect(e.duration, 10000);
      e.removeClip(e.clips.first['id'] as String);
      await e.deleteAsset(_assetCamOnly);

      final reopened = EditorController(_FakeMultiClipApi(), converted(emptied: true));
      addTearDown(reopened.dispose);
      for (final editor in [e, reopened]) {
        expect(editor.assets, isEmpty);
        expect(editor.isMultiClipProject, isTrue);
        expect(editor.isEmptyContainer, isTrue);
        expect(editor.duration, 0);
      }
    });

    test('resizing the canvas scales every clip frame in one undo step', () {
      final e = EditorController(_FakeMultiClipApi(), _emptyV2Project());
      addTearDown(e.dispose);
      e.addClipFromAsset(_makeAsset(
        id: _assetCamOnly, kind: 'camera_only', label: 'Intro', channels: 0,
      ));
      e.addClipFromAsset(
        _makeAsset(id: _assetScreenCam, kind: 'screen_camera', label: 'Demo'),
        append: true,
      );
      Json frame(String assetId, String role) => e.effectiveClipLayerStyle(
        e.clips.firstWhere(
          (c) => c['assetId'] == assetId && c['sourceRole'] == role,
        ),
      );
      final before = clone({'clips': e.clips, 'tracks': e.tracks});
      final undoSteps = e.history.undoStack.length;

      e.changeLayout((layout) => resizeCanvas(layout, 1080, 1920));

      expect(e.history.undoStack.length, undoSteps + 1);
      final intro = frame(_assetCamOnly, 'camera');
      expect([intro['x'], intro['y'], intro['width'], intro['height']],
          [0, 0, 1080, 1920]);
      for (final track in ['screen', 'camera']) {
        final f = frame(_assetScreenCam, track);
        expect(f['x'] + f['width'], lessThanOrEqualTo(1080), reason: track);
        expect(f['y'] + f['height'], lessThanOrEqualTo(1920), reason: track);
      }
      // The visible clip's frame must not become the project default.
      expect(e.layout['camera']['x'], closeTo(1646 * 1080 / 1920, .001));

      // A colour change leaves frames and project defaults alone.
      final scaled = clone({'clips': e.clips, 'tracks': e.tracks});
      e.changeLayout((layout) => layout['color'] = 'FFFFFF');
      expect(e.layout['color'], 'FFFFFF');
      expect({'clips': e.clips, 'tracks': e.tracks}, scaled);

      e.undo(false);
      e.undo(false);
      expect(e.layout['width'], 1920);
      expect({'clips': e.clips, 'tracks': e.tracks}, before);
    });

    test('MCP layout commands scale clip frames to the new canvas', () {
      final e = EditorController(_FakeMultiClipApi(), _emptyV2Project());
      addTearDown(e.dispose);
      e.addClipFromAsset(_makeAsset(
        id: _assetCamOnly, kind: 'camera_only', label: 'Intro', channels: 0,
      ));
      final presets = builtins();
      final reels = presets['Mobile Reels / Shorts (9:16)']!;
      Json run(Json command) {
        final state = clone(e.edit)..['ranges'] = [[0, 10000]];
        runEdit(state, command, 10000, presets);
        return state;
      }

      final resized = run({'action': 'update_layout', 'changes': {
        'canvas': {'width': 1080, 'height': 1920},
      }});
      expect(resized['tracks'].single['frame']['width'], reels['width']);
      expect(resized['tracks'].single['frame']['height'], reels['height']);

      // A preset follows the editor's rule: with clips the canvas keeps its size
      // and the preset's frames are scaled to it.
      final preset = run({
        'action': 'apply_layout_preset',
        'name': 'Mobile Reels / Shorts (9:16)',
      });
      expect(preset['layout']['width'], 1920);
      expect(e.applyLayoutPreset(reels), isTrue);
      Json picture(Json state) => {
        'layout': state['layout'],
        'clips': state['clips'],
        'tracks': [
          for (final t in state['tracks']) {...t as Json}..remove('id'),
        ],
      };
      expect(picture(preset), picture(e.edit));

      // Webcam commands reach the camera track's frame.
      final sized = run({'action': 'set_webcam_size', 'width': 400});
      final camera = sized['tracks'].firstWhere(
        (t) => t['suggestedRole'] == 'camera',
      );
      expect(camera['frame']['width'], 400);
    });

    test('the frame box always describes the clip in the picture', () {
      final e = EditorController(_FakeMultiClipApi(), _emptyV2Project());
      addTearDown(e.dispose);
      final first = e.addClipFromAsset(_makeAsset(
        id: _assetCamOnly, kind: 'camera_only', label: 'Intro', channels: 0,
        durationMs: 10010,
      ))!;
      e.seek(0);
      e.addClipFromAsset(
        _makeAsset(id: _assetScreenCam, kind: 'screen_camera', label: 'Demo'),
        append: true,
      );
      final second = e.clips.firstWhere(
        (c) => c['assetId'] == _assetScreenCam && c['sourceRole'] == 'camera',
      )['id'] as String;

      // Placing a take after the playhead brings the picture to it.
      expect(e.position, greaterThanOrEqualTo(10010));
      expect(e.effectivePreviewLayout['camera']['width'], 262);
      expect(e.canvasBoxes['screen']['visible'], isTrue);

      // Scrubbing back shows, and edits, the first clip while the second stays selected.
      e.seek(2000);
      expect(e.selectedClipIds, contains(second));
      expect(e.effectivePreviewLayout['camera']['width'], 1920);
      expect(e.canvasBoxes['screen']['visible'], isFalse);
      final untouched = clone(e.clipById(second)!);
      e.changeLayout((layout) => layout['camera']['width'] = 900.0);
      expect(e.clipById(first)!['layerOverride']['width'], 900);
      expect(e.clipById(second), untouched);

      // Selecting inside the picture or from a drag leaves the playhead alone.
      e.selectClip(first);
      expect(e.position, 2000);
      e.selectClip(second, show: false);
      expect(e.position, 2000);
      e.selectClip(second);
      expect(e.position, inInclusiveRange(10010, 10043));

      // The end of the timeline still shows the last clip.
      e.seek(e.duration);
      expect(e.effectivePreviewLayout['camera']['width'], 262);
    });

    test('detectGroupFrameConflicts ignores cross-track diffs and flags same-track diffs', () {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final screenAsset = _makeAsset(
        id: _assetScreenOnly,
        kind: 'screen_only',
        label: 'Screen A',
        durationMs: 5000,
        channels: 0,
      );
      final camAsset = _makeAsset(
        id: _assetCamOnly,
        kind: 'camera_only',
        label: 'Cam A',
        durationMs: 5000,
        channels: 0,
      );
      e.addClipFromAsset(screenAsset, startMs: 0);
      final screenId = e.clips.last['id'] as String;
      e.addClipFromAsset(camAsset, startMs: 0);
      final cam1Id = e.clips.last['id'] as String;
      e.addClipFromAsset(camAsset, startMs: 5000);
      final cam2Id = e.clips.last['id'] as String;

      // Cross-track (screen + camera) must NOT conflict.
      expect(e.detectGroupFrameConflicts([screenId, cam1Id]), isEmpty);

      // Give cam2 a different frame position -> same-track conflict!
      e.selectClip(cam2Id);
      e.changeLayout((layout) {
        layout['camera']['x'] = 1424.0;
        layout['camera']['y'] = 24.0;
        layout['camera']['width'] = 472.0;
        layout['camera']['height'] = 1032.0;
      });
      final conflicts = e.detectGroupFrameConflicts([cam1Id, cam2Id]);
      expect(conflicts.length, 1);
      expect(conflicts.first.track, e.clipById(cam1Id)!['trackId']);
      expect(conflicts.first.trackName, 'Camera');
      expect(conflicts.first.options.length, 2);

      // Resolving with option 1 applies that frame to both clips in 1 undo step.
      final winner = conflicts.first.options[1].style;
      final groupId = e.groupSelectedClips(
        clipIds: [cam1Id, cam2Id],
        resolvedTrackLayouts: {conflicts.first.track: winner},
      );
      expect(groupId, isNotNull);
      expect(e.clipById(cam1Id)!['layerOverride']['x'], 1424.0);
      expect(e.clipById(cam2Id)!['layerOverride']['x'], 1424.0);
      e.undo(false);
      expect(e.groups, isEmpty);
      expect(e.effectiveClipLayerStyle(e.clipById(cam1Id)!)['width'], 1920.0);
    });

    testWidgets('groupClipsWithConflictCheck opens conflict dialog and applies chosen framing', (tester) async {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final camAsset = _makeAsset(
        id: _assetCamOnly,
        kind: 'camera_only',
        label: 'Cam',
        durationMs: 5000,
        channels: 0,
      );
      e.addClipFromAsset(camAsset, startMs: 0);
      final cam1Id = e.clips.last['id'] as String;
      e.updateClipProps(cam1Id, (c) => c['label'] = 'Cam PiP');
      e.addClipFromAsset(camAsset, startMs: 5000);
      final cam2Id = e.clips.last['id'] as String;
      e.updateClipProps(cam2Id, (c) => c['label'] = 'Cam Tall');

      e.selectClip(cam2Id);
      e.changeLayout((layout) {
        layout['camera']['x'] = 1424.0;
        layout['camera']['y'] = 24.0;
        layout['camera']['width'] = 472.0;
        layout['camera']['height'] = 1032.0;
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => groupClipsWithConflictCheck(
                  context,
                  e,
                  clipIds: [cam1Id, cam2Id],
                ),
                child: const Text('Group now'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Group now'));
      await tester.pumpAndSettle();

      expect(find.text('Resolve Frame Position Conflict'), findsOneWidget);
      expect(find.text('Cam PiP'), findsOneWidget);
      expect(find.text('Cam Tall'), findsOneWidget);
      expect(find.text("Keep each clip's own position"), findsOneWidget);

      // Choose Cam Tall and apply.
      await tester.tap(find.text('Cam Tall'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply & Group'));
      await tester.pumpAndSettle();

      expect(e.groups.length, 1);
      expect(e.clipById(cam1Id)!['layerOverride']['x'], 1424.0);
      expect(e.clipById(cam2Id)!['layerOverride']['x'], 1424.0);
    });

    testWidgets('image asset drops as a 5s muted static clip with IMG badge and stretches', (tester) async {
      final api = _FakeMultiClipApi();
      final e = EditorController(api, _emptyV2Project());
      addTearDown(e.dispose);

      final imgAsset = {
        'id': _assetImported,
        'kind': 'image',
        'label': 'Topic 1 Card',
        'relativeMediaPath': 'Media/Assets/$_assetImported.png',
        'mediaDurationMs': 300000,
        'width': 1920,
        'height': 1080,
        'fps': 30.0,
        'audioRate': 0.0,
        'channels': 0,
        'tracks': <String, dynamic>{},
        'createdAt': 1700000000.0,
        'origin': 'imported',
      };
      final clipId = e.addClipFromAsset(imgAsset, startMs: 0)!;
      final clip = e.clipById(clipId)!;
      expect(clip['sourceRole'], 'video');
      expect(clip['timelineEndMs'], 5000);
      expect(clip['muted'], isTrue);
      expect(clip['volume'], 0.0);

      // Can stretch the static topic card to 12 seconds smoothly.
      e.trimClip(clipId, newTimelineEndMs: 12000);
      expect(e.clipById(clipId)!['timelineEndMs'], 12000);
      expect(e.duration, 12000);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 280,
              child: ListenableBuilder(
                listenable: e,
                builder: (_, _) => TimelineView(e),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Topic 1 Card'), findsOneWidget);
      expect(find.text('IMG'), findsOneWidget);
      expect(
        api.thumbnailCalls.any((c) => c.$2 == _assetImported),
        isTrue,
      );
    });
  });
}
