import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/editor/assets_panel.dart';
import 'package:recedit/features/editor/commands.dart';
import 'package:recedit/features/editor/edit_model.dart';
import 'package:recedit/features/editor/editor_controller.dart';
import 'package:recedit/features/editor/panels.dart';
import 'package:recedit/features/editor/timeline_view.dart';
import 'package:recedit/features/studio/recording_controller.dart';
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

Json _emptyV2Project({List<Json>? assets, List<Json>? clips, List<Json>? groups}) => {
  'version': 2,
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
      ), track: 'camera');
      e.addClipFromAsset(_makeAsset(
        id: _assetScreenCam, kind: 'screen_camera', label: 'Combined',
      ), track: 'screen', startMs: 1000);

      final take = e.clips.where((c) => c['assetId'] == _assetScreenCam);
      expect(take.map((c) => c['track']).toSet(), {'screen', 'camera', 'audio'});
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
      expect(e.clips.map((c) => c['track']).toSet(), {'screen', 'camera', 'audio'});
      expect(e.groups.length, 1);
      final group = e.groups.first;
      expect((group['clipIds'] as List).length, 3);
      expect(e.clips.every((c) => c['groupId'] == group['id']), isTrue);
      expect(validateV2State(assets: e.assets, clips: e.clips, groups: e.groups), isNull);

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
      // First imported video on empty timeline lands on 'main'.
      e.addClipFromAsset(imported, startMs: 0);
      expect(e.clips.single['track'], 'main');

      // Second imported video on non-empty timeline lands on 'overlay'.
      e.addClipFromAsset(imported, startMs: 500);
      expect(e.clips.last['track'], 'overlay');

      // Placeholder lands on 'overlay' with placeholder: true.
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
      expect(e.clips.last['track'], 'overlay');
      expect(e.clips.last['placeholder'], isTrue);
      expect(e.clips.last['timelineStartMs'], 3500);

      // screen_only + audio auto-groups screen & audio.
      final screenOnly = _makeAsset(
        id: _assetScreenOnly,
        kind: 'screen_only',
        label: 'Code Walkthrough',
        durationMs: 5000,
      );
      e.addClipFromAsset(screenOnly, append: true);
      expect(
        e.clips.where((c) => c['assetId'] == _assetScreenOnly).map((c) => c['track']).toSet(),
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
      expect(e.clips.last['track'], 'camera');

      // flattened_legacy lands on 'main'.
      final legacy = _makeAsset(
        id: _assetLegacy,
        kind: 'flattened_legacy',
        label: 'Legacy Movie',
        durationMs: 2000,
        channels: 2,
      );
      e.addClipFromAsset(legacy, append: true);
      expect(e.clips.last['track'], 'main');
      expect(validateV2State(assets: e.assets, clips: e.clips, groups: e.groups), isNull);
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
      final firstId = e.addClipFromAsset(a, startMs: 0, track: 'main')!;
      final secondId = e.addClipFromAsset(a, startMs: 6000, track: 'main')!;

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
      expect(validateV2State(assets: e.assets, clips: e.clips, groups: e.groups), isNull);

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
      final idA = e.addClipFromAsset(a, startMs: 0, track: 'main')!;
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
      expect(validateV2State(assets: e.assets, clips: e.clips, groups: e.groups), isNull);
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
      expect(validateV2State(assets: e.assets, clips: e.clips, groups: e.groups), isNull);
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

      expect(
        find.text(
          'Drop an asset here, record a screen/camera clip, or add an AI Clip Slot',
        ),
        findsOneWidget,
      );
      expect(find.text('Overlay'), findsOneWidget);
      expect(find.text('Main'), findsOneWidget);
      expect(find.text('Screen'), findsOneWidget);
      expect(find.text('Cam'), findsOneWidget);
      expect(find.text('Audio'), findsOneWidget);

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
      final backwardBtn = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.remove_rounded),
          matching: find.byType(IconButton),
        ),
      );
      expect(backwardBtn.onPressed, isNull);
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
      final screenClip = e.clips.firstWhere((c) => c['track'] == 'screen');
      final audioClip = e.clips.firstWhere((c) => c['track'] == 'audio');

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
      expect(e.clipById(clip2Id)!['layerOverride']['x'], 0.0);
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
      final combined = e.clips.firstWhere((c) => c['track'] == 'camera' && c['assetId'] == _assetScreenCam);
      expect(combined['layerOverride']['x'], 1646);
      final saved = clone(combined['layerOverride']);
      e.selectClip(first);
      e.applyClipPreset(builtins().values.firstWhere((p) => p['width'] != 1920 || p['height'] != 1080));
      expect(e.clipById(combined['id'])!['layerOverride'], saved);
      expect(e.layout['width'], 1920);
      expect(e.clipById(first)!['layerOverride']['width'], isNot(1920));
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
      Json frame(String assetId, String track) => e.clips.firstWhere(
        (c) => c['assetId'] == assetId && c['track'] == track,
      )['layerOverride'];
      final before = clone({'clips': e.clips});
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
      final scaled = clone({'clips': e.clips});
      e.changeLayout((layout) => layout['color'] = 'FFFFFF');
      expect(e.layout['color'], 'FFFFFF');
      expect({'clips': e.clips}, scaled);

      e.undo(false);
      e.undo(false);
      expect(e.layout['width'], 1920);
      expect({'clips': e.clips}, before);
    });

    test('MCP layout commands scale clip frames to the new canvas', () {
      final e = EditorController(_FakeMultiClipApi(), _emptyV2Project());
      addTearDown(e.dispose);
      e.addClipFromAsset(_makeAsset(
        id: _assetCamOnly, kind: 'camera_only', label: 'Intro', channels: 0,
      ));
      final presets = builtins();
      final reels = presets['Mobile Reels / Shorts (9:16)']!;
      for (final command in <Json>[
        {'action': 'update_layout', 'changes': {
          'canvas': {'width': 1080, 'height': 1920},
        }},
        {'action': 'apply_layout_preset', 'name': 'Mobile Reels / Shorts (9:16)'},
      ]) {
        final state = clone(e.edit)..['ranges'] = [[0, 10000]];
        runEdit(state, command, 10000, presets);
        final frame = state['clips'].first['layerOverride'];
        expect(frame['width'], reels['width'], reason: command['action']);
        expect(frame['height'], reels['height'], reason: command['action']);
      }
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
        (c) => c['assetId'] == _assetScreenCam && c['track'] == 'camera',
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
      expect(conflicts.first.track, 'camera');
      expect(conflicts.first.options.length, 2);

      // Resolving with option 1 applies that frame to both clips in 1 undo step.
      final winner = conflicts.first.options[1].style;
      final groupId = e.groupSelectedClips(
        clipIds: [cam1Id, cam2Id],
        resolvedTrackLayouts: {'camera': winner},
      );
      expect(groupId, isNotNull);
      expect(e.clipById(cam1Id)!['layerOverride']['x'], 1424.0);
      expect(e.clipById(cam2Id)!['layerOverride']['x'], 1424.0);
      e.undo(false);
      expect(e.groups, isEmpty);
      expect(e.clipById(cam1Id)!['layerOverride']['width'], 1920.0);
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
      expect(clip['track'], 'main');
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
