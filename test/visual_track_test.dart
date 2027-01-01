import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/editor/presentation/widgets/layout_controls.dart';
import 'package:recedit/generated/recorder.g.dart';

const _uuid1 = '550e8400-e29b-41d4-a716-446655440001';
const _uuid2 = '550E8400-E29B-41D4-A716-446655440002';
const _uuid3 = '550e8400-e29b-41d4-a716-446655440003';

String _uuidFor(int index) =>
    '550e8400-e29b-41d4-a716-${index.toString().padLeft(12, '0')}';

Json _clip({
  String id = _uuid1,
  String label = 'Diagram',
  String? relativeMediaPath,
  String origin = 'imported',
  int timelineStartMs = 0,
  int timelineEndMs = 3000,
  int sourceStartMs = 0,
  int sourceEndMs = 3000,
  int mediaDurationMs = 5000,
  String fitMode = 'fit',
  bool muted = false,
  double volume = 1.0,
  String? prompt,
  String? transcriptRef,
}) => {
  'id': id,
  'label': label,
  'relativeMediaPath': relativeMediaPath ?? 'Media/Visuals/$id.mp4',
  'origin': origin,
  'timelineStartMs': timelineStartMs,
  'timelineEndMs': timelineEndMs,
  'sourceStartMs': sourceStartMs,
  'sourceEndMs': sourceEndMs,
  'mediaDurationMs': mediaDurationMs,
  'fitMode': fitMode,
  'muted': muted,
  'volume': volume,
  'prompt': ?prompt,
  'transcriptRef': ?transcriptRef,
};

class _FakeVisualApi extends ProjectApi {
  String? nextImportJson;
  int updateCount = 0;

  @override
  Future<String?> importVisualClip(String projectId) async => nextImportJson;

  @override
  Future<String> beginVisualUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
    String? label,
  ) async => throw UnsupportedError('Staged visual upload is unavailable in tests.');

  @override
  Future<int> appendVisualChunk(
    String uploadId,
    int offset,
    Uint8List chunk,
  ) async => throw UnsupportedError('Staged visual upload is unavailable in tests.');

  @override
  Future<String> commitVisualUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? transcriptRef,
  ) async => throw UnsupportedError('Staged visual upload is unavailable in tests.');

  @override
  Future<void> abortVisualUpload(String uploadId) async {}

  @override
  Future<String> editorStatus() async => '{}';

  @override
  Future<List<double>> waveform(String id) async => [];

  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {
    updateCount++;
  }

  @override
  Future<void> saveProject() async {}
}

Json _project({
  int duration = 10000,
  List<List<int>>? ranges,
  List<Json>? visualClips,
  String? recordingMode,
}) => {
  'id': 'p1',
  'name': 'Demo',
  'flattened': false,
  'fps': 30,
  'duration': duration,
  'channels': 2,
  'recordingMode': ?recordingMode,
  'edit': {
    'ranges': ranges ??
        [
          [0, duration],
        ],
    'layout': builtins()[tutorial],
    'volume': 1.0,
    'muted': false,
    'visualClips': ?visualClips,
  },
};

void main() {
  group('isValidVisualRelativePath', () {
    test('accepts valid UUID paths with mp4, mov, m4v', () {
      expect(isValidVisualRelativePath('Media/Visuals/$_uuid1.mp4'), isTrue);
      expect(isValidVisualRelativePath('Media/Visuals/$_uuid2.mov'), isTrue);
      expect(isValidVisualRelativePath('Media/Visuals/$_uuid3.m4v'), isTrue);
    });

    test('rejects traversal, wrong segments, bad extension, and non-UUID', () {
      expect(isValidVisualRelativePath('Media/Visuals/../secret.mp4'), isFalse);
      expect(
        isValidVisualRelativePath('Media/Visuals/sub/$_uuid1.mp4'),
        isFalse,
      );
      expect(isValidVisualRelativePath('Other/Visuals/$_uuid1.mp4'), isFalse);
      expect(isValidVisualRelativePath('Media/Visuals/$_uuid1.avi'), isFalse);
      expect(isValidVisualRelativePath('Media/Visuals/$_uuid1.webm'), isFalse);
      expect(isValidVisualRelativePath('Media/Visuals/not-a-uuid.mp4'), isFalse);
      expect(isValidVisualRelativePath('/Media/Visuals/$_uuid1.mp4'), isFalse);
    });
  });

  group('validateVisualClips', () {
    test('accepts empty list and adjacent non-overlapping clips', () {
      expect(validateVisualClips([], 10000), isNull);
      final clips = [
        _clip(id: _uuid1, timelineStartMs: 0, timelineEndMs: 3000),
        _clip(
          id: _uuid2,
          relativeMediaPath: 'Media/Visuals/${_uuid2.toLowerCase()}.mov',
          timelineStartMs: 3000,
          timelineEndMs: 6000,
        ),
      ];
      expect(validateVisualClips(clips, 10000), isNull);
    });

    test('rejects overlapping timeline ranges', () {
      final clips = [
        _clip(id: _uuid1, timelineStartMs: 0, timelineEndMs: 3000),
        _clip(
          id: _uuid2,
          relativeMediaPath: 'Media/Visuals/$_uuid2.mp4',
          timelineStartMs: 2999,
          timelineEndMs: 5000,
        ),
      ];
      expect(validateVisualClips(clips, 10000), contains('overlap'));
    });

    test('rejects duplicate ids and invalid fields', () {
      expect(
        validateVisualClips([
          _clip(id: _uuid1),
          _clip(
            id: _uuid1.toUpperCase(),
            relativeMediaPath: 'Media/Visuals/$_uuid1.mp4',
            timelineStartMs: 4000,
            timelineEndMs: 6000,
          ),
        ], 10000),
        contains('Duplicate'),
      );

      expect(
        validateVisualClips([_clip(id: 'not-a-uuid')], 10000),
        contains('id'),
      );

      expect(
        validateVisualClips([
          _clip(id: _uuid1, relativeMediaPath: 'Media/Visuals/$_uuid2.mp4'),
        ], 10000),
        contains('stem'),
      );

      expect(
        validateVisualClips([
          _clip(relativeMediaPath: 'Media/Visuals/../evil.mp4'),
        ], 10000),
        contains('path'),
      );

      expect(
        validateVisualClips([_clip(label: '')], 10000),
        contains('label'),
      );

      expect(
        validateVisualClips([_clip(label: 'a' * 501)], 10000),
        contains('label'),
      );

      expect(
        validateVisualClips([_clip(label: 'é' * 251)], 10000),
        contains('label'),
      );

      expect(
        validateVisualClips([_clip(prompt: 'p' * 8001)], 10000),
        contains('prompt'),
      );

      expect(
        validateVisualClips([_clip(transcriptRef: 't' * 513)], 10000),
        contains('transcriptRef'),
      );

      expect(
        validateVisualClips([
          _clip(
            sourceStartMs: 0,
            sourceEndMs: 2000,
            timelineStartMs: 0,
            timelineEndMs: 3000,
          ),
        ], 10000),
        contains('source duration'),
      );

      expect(
        validateVisualClips([
          for (var i = 0; i < 201; i++)
            _clip(
              id: _uuidFor(i),
              timelineStartMs: i * 10,
              timelineEndMs: i * 10 + 10,
              sourceStartMs: 0,
              sourceEndMs: 10,
              mediaDurationMs: 100,
            ),
        ], 10000),
        contains('200'),
      );

      expect(
        validateVisualClips([_clip(sourceStartMs: 3000, sourceEndMs: 3000)], 10000),
        contains('source'),
      );

      expect(
        validateVisualClips([_clip(sourceEndMs: 6000, mediaDurationMs: 5000)], 10000),
        contains('source'),
      );

      expect(
        validateVisualClips([_clip(timelineStartMs: 8000, timelineEndMs: 11000)], 10000),
        contains('bounds'),
      );

      expect(
        validateVisualClips([_clip(volume: 1.5)], 10000),
        contains('volume'),
      );

      expect(
        validateVisualClips([_clip(volume: -0.1)], 10000),
        contains('volume'),
      );

      expect(
        validateVisualClips([_clip(fitMode: 'stretch')], 10000),
        contains('fitMode'),
      );

      expect(
        validateVisualClips([_clip(origin: 'unknown')], 10000),
        contains('origin'),
      );
    });
  });

  group('visualClipsOverlappingEditedRange', () {
    test('maps clips across middle cuts and skips fully cut clips', () {
      final timeline = Timeline([
        [0, 3000],
        [5000, 10000],
      ]);
      final clips = [
        _clip(id: _uuid1, timelineStartMs: 2000, timelineEndMs: 7000),
        _clip(
          id: _uuid2,
          relativeMediaPath: 'Media/Visuals/$_uuid2.mp4',
          timelineStartMs: 3200,
          timelineEndMs: 4800,
        ),
        _clip(
          id: _uuid3,
          relativeMediaPath: 'Media/Visuals/$_uuid3.m4v',
          timelineStartMs: 8000,
          timelineEndMs: 9500,
        ),
      ];

      final mapped = visualClipsOverlappingEditedRange(clips, timeline);
      expect(mapped.length, 3);

      expect(mapped[0]['id'], _uuid1);
      expect(mapped[0]['segmentSourceStartMs'], 2000);
      expect(mapped[0]['segmentSourceEndMs'], 3000);
      expect(mapped[0]['editedStartMs'], 2000);
      expect(mapped[0]['editedEndMs'], 3000);

      expect(mapped[1]['id'], _uuid1);
      expect(mapped[1]['segmentSourceStartMs'], 5000);
      expect(mapped[1]['segmentSourceEndMs'], 7000);
      expect(mapped[1]['editedStartMs'], 3000);
      expect(mapped[1]['editedEndMs'], 5000);

      expect(mapped[2]['id'], _uuid3);
      expect(mapped[2]['editedStartMs'], 6000);
      expect(mapped[2]['editedEndMs'], 7500);
    });
  });

  group('nextVisualClipStartMs', () {
    test('finds preferred slot, next gap, earlier gap, or -1', () {
      final clips = [
        _clip(id: _uuid1, timelineStartMs: 2000, timelineEndMs: 5000),
        _clip(
          id: _uuid2,
          relativeMediaPath: 'Media/Visuals/$_uuid2.mp4',
          timelineStartMs: 7000,
          timelineEndMs: 10000,
        ),
      ];

      // Preferred fits in [0, 2000)
      expect(nextVisualClipStartMs(clips, 0, 1500, 10000), 0);
      // Preferred overlaps clip 1, fits right after at 5000
      expect(nextVisualClipStartMs(clips, 3000, 2000, 10000), 5000);
      // Preferred near end, no space after 5000; falls back to [0, 2000)
      expect(nextVisualClipStartMs(clips, 8000, 2000, 10000), 0);
      // No gap >= 2500
      expect(nextVisualClipStartMs(clips, 0, 2500, 10000), -1);
      // Empty timeline clamps preferred to projectDuration - clipDurationMs
      expect(nextVisualClipStartMs([], 9500, 2000, 10000), 8000);
      // Clip longer than project returns -1
      expect(nextVisualClipStartMs([], 0, 12000, 10000), -1);
    });
  });

  group('EditorController visual clip operations', () {
    test('import, update, remove, validation, and single-step undo/redo', () async {
      final api = _FakeVisualApi();
      final controller = EditorController(api, _project());
      addTearDown(controller.dispose);

      // Cancelled import does nothing
      api.nextImportJson = null;
      await controller.importVisualClip();
      expect(controller.visualClips, isEmpty);
      expect(controller.history.undoStack, isEmpty);

      // Import first clip at playhead (2000ms)
      controller.seek(2000);
      api.nextImportJson = jsonEncode(
        _clip(
          id: _uuid1,
          label: 'Intro Card',
          origin: 'ai_generated',
          prompt: 'Clean diagram of capture pipeline',
          transcriptRef: '00:02 - 00:05',
          mediaDurationMs: 3000,
          sourceStartMs: 0,
          sourceEndMs: 3000,
        ),
      );
      await controller.importVisualClip();
      expect(controller.visualClips.length, 1);
      expect(controller.selected, 'visualClip');
      expect(controller.selectedVisualClipId, _uuid1);
      expect(controller.visualClips.first['timelineStartMs'], 2000);
      expect(controller.visualClips.first['timelineEndMs'], 5000);
      expect(controller.history.undoStack.length, 1);

      // Import second clip at playhead (still 2000ms); placed after first clip at 5000ms
      api.nextImportJson = jsonEncode(
        _clip(
          id: _uuid2,
          label: 'Demo Clip',
          relativeMediaPath: 'Media/Visuals/$_uuid2.mov',
          mediaDurationMs: 4000,
          sourceStartMs: 0,
          sourceEndMs: 4000,
        ),
      );
      await controller.importVisualClip();
      expect(controller.visualClips.length, 2);
      expect(controller.visualClips[1]['timelineStartMs'], 5000);
      expect(controller.visualClips[1]['timelineEndMs'], 9000);
      expect(controller.history.undoStack.length, 2);

      // Invalid overlapping update is rejected without corrupting state
      controller.updateVisualClip(_uuid2, (c) {
        c['timelineStartMs'] = 4000;
        c['timelineEndMs'] = 8000;
      });
      expect(controller.error, contains('overlap'));
      expect(controller.visualClips[1]['timelineStartMs'], 5000);

      // Grouped drag update produces exactly ONE undo step
      controller.history.begin();
      controller.updateVisualClip(_uuid2, (c) {
        c['timelineStartMs'] = 5200;
        c['timelineEndMs'] = 9200;
      });
      controller.updateVisualClip(_uuid2, (c) {
        c['timelineStartMs'] = 5500;
        c['timelineEndMs'] = 9500;
      });
      controller.history.end();
      expect(controller.history.undoStack.length, 3);
      expect(controller.visualClips[1]['timelineStartMs'], 5500);

      // Undo drag reverts cleanly in one step
      controller.undo(false);
      expect(controller.visualClips[1]['timelineStartMs'], 5000);
      controller.undo(true);
      expect(controller.visualClips[1]['timelineStartMs'], 5500);

      // Remove clip is non-destructive and undoable
      controller.removeVisualClip(_uuid2);
      expect(controller.visualClips.length, 1);
      expect(controller.selectedVisualClipId, isNull);
      expect(controller.selected, 'layout');

      controller.undo(false);
      expect(controller.visualClips.length, 2);
    });

    test('import clamps duration when full clip does not fit in any single gap', () async {
      final api = _FakeVisualApi();
      final controller = EditorController(
        api,
        _project(
          duration: 10000,
          visualClips: [
            _clip(
              id: _uuid1,
              timelineStartMs: 0,
              timelineEndMs: 7000,
              sourceStartMs: 0,
              sourceEndMs: 7000,
              mediaDurationMs: 7000,
            ),
          ],
        ),
      );
      addTearDown(controller.dispose);

      controller.seek(7000);
      api.nextImportJson = jsonEncode(
        _clip(
          id: _uuid2,
          relativeMediaPath: 'Media/Visuals/$_uuid2.mp4',
          mediaDurationMs: 6000,
          sourceStartMs: 0,
          sourceEndMs: 6000,
        ),
      );
      await controller.importVisualClip();
      expect(controller.visualClips.length, 2);
      final added = controller.visualClips.last;
      expect(added['id'], _uuid2);
      expect(added['timelineStartMs'], 7000);
      expect(added['timelineEndMs'], 10000);
      expect(added['sourceEndMs'], 3000);
    });
  });

  testWidgets('VisualClipInspector renders metadata, controls, and actions', (
    tester,
  ) async {
    var removed = false;
    var clip = _clip(
      id: _uuid1,
      label: 'Architecture Slide',
      origin: 'ai_generated',
      prompt: 'Minimal architecture flow diagram',
      transcriptRef: 'Segment 4 (00:12)',
      muted: true,
      volume: 0.5,
      fitMode: 'fit',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: SingleChildScrollView(
              child: VisualClipInspector(
                clip: clip,
                timeline: Timeline([
                  [0, 10000],
                ]),
                onUpdate: (mutate) => mutate(clip),
                onRemove: () => removed = true,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Architecture Slide'), findsOneWidget);
    expect(find.text('AI generated'), findsOneWidget);
    expect(find.text('Minimal architecture flow diagram'), findsOneWidget);
    expect(find.text('Segment 4 (00:12)'), findsOneWidget);
    expect(find.text('Fit'), findsOneWidget);
    expect(find.text('Fill'), findsOneWidget);

    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.onChanged, isNull); // disabled when muted

    await tester.tap(find.text('Fill'));
    expect(clip['fitMode'], 'fill');

    await tester.tap(find.text('Remove Clip'));
    expect(removed, isTrue);
  });
}
