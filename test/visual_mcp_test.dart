import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/presentation/screens/editor_screen.dart';
import 'package:recedit/features/mcp/application/integration.dart';
import 'package:recedit/features/mcp/domain/tools.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'workspace_helpers.dart';

const _clipUuid1 = '11111111-1111-4111-8111-111111111111';
const _clipUuid2 = '22222222-2222-4222-8222-222222222222';
const _clipUuid3 = '33333333-3333-4333-8333-333333333333';
const _clipUuid4 = '44444444-4444-4444-8444-444444444444';
const _clipUuid5 = '55555555-5555-4555-8555-555555555555';

class _FakeVisualApi extends ProjectApi {
  int _uploadCounter = 0;
  int _clipCounter = 0;
  final Map<String, BytesBuilder> _buffers = {};
  final Map<String, String> _labels = {};
  final Map<String, String> _uploadProjects = {};
  final List<String> abortedUploads = [];
  final List<String> updatedEdits = [];
  List<int> lastSampledTimes = [];
  String? lastSampledSource;
  bool failNextAppend = false;
  bool leakHostPathInCommit = false;

  final List<String> _uuids = [
    _clipUuid1,
    _clipUuid2,
    _clipUuid3,
    _clipUuid4,
    _clipUuid5,
  ];

  @override
  Future<String?> importVisualClip(String projectId) async => null;

  @override
  Future<void> saveProject() async {}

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
    updatedEdits.add(editJson);
  }

  @override
  Future<String> beginVisualUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
    String? label,
  ) async {
    final uploadId = 'upload-${++_uploadCounter}';
    _buffers[uploadId] = BytesBuilder();
    _uploadProjects[uploadId] = projectId;
    _labels[uploadId] = label ?? 'Generated visual';
    return uploadId;
  }

  @override
  Future<int> appendVisualChunk(
    String uploadId,
    int offset,
    Uint8List chunk,
  ) async {
    if (failNextAppend) {
      failNextAppend = false;
      throw StateError('Simulated chunk failure');
    }
    final buf = _buffers[uploadId];
    if (buf == null) throw StateError('Unknown uploadId');
    buf.add(chunk);
    return buf.length;
  }

  @override
  Future<String> commitVisualUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? transcriptRef,
  ) async {
    final buf = _buffers.remove(uploadId);
    if (buf == null) throw StateError('Unknown uploadId');
    final id = _uuids[_clipCounter++ % _uuids.length];
    final label = _labels.remove(uploadId) ?? 'Generated visual';
    _uploadProjects.remove(uploadId);
    return jsonEncode({
      'id': id,
      'label': label,
      'relativeMediaPath': 'Media/Visuals/$id.mp4',
      if (leakHostPathInCommit) 'absolutePath': '/Users/secret/raw/$id.mp4',
      'mediaDurationMs': 3000,
      'sourceStartMs': 0,
      'sourceEndMs': 3000,
      'timelineStartMs': 0,
      'timelineEndMs': 3000,
      'muted': true,
      'volume': 0.0,
      'fitMode': 'fit',
      'origin': origin,
      'prompt': ?prompt,
      'transcriptRef': ?transcriptRef,
    });
  }

  @override
  Future<void> abortVisualUpload(String uploadId) async {
    abortedUploads.add(uploadId);
    _buffers.remove(uploadId);
    _labels.remove(uploadId);
    _uploadProjects.remove(uploadId);
  }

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
    lastSampledSource = source;
    lastSampledTimes = List<int>.from(times);
    // Valid 1x1 PNG bytes (avoids ui.Picture.toImage deadlocking fakeAsync in testWidgets).
    final pngBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );
    return [
      for (final t in times)
        FrameSample(
          image: pngBytes,
          width: 64,
          height: 36,
          actualMs: t,
          change: 0.01,
        ),
    ];
  }
}

void main() {
  test(
    'visual upload & placement schemas honor strict bounds without weakening global caps',
    () {
      expect(
        () => validate({
          'projectId': 'p1',
          'uploadId': 'u1',
          'offset': 0,
          'dataBase64': 'A' * 87384,
        }, schema('append_visual_chunk')),
        returnsNormally,
      );
      expect(
        () => validate({
          'projectId': 'p1',
          'uploadId': 'u1',
          'offset': 0,
          'dataBase64': 'A' * 87385,
        }, schema('append_visual_chunk')),
        throwsFormatException,
      );
      expect(
        () => validate({
          'projectId': 'p1',
          'mimeType': 'video/mp4',
          'dataBase64': 'A' * 65536,
        }, schema('import_visual_clip')),
        returnsNormally,
      );
      expect(
        () => validate({
          'projectId': 'p1',
          'mimeType': 'video/mp4',
          'dataBase64': 'A' * 65537,
        }, schema('import_visual_clip')),
        throwsFormatException,
      );
      expect(
        () => validate({
          'projectId': 'p1',
          'mimeType': 'video/webm',
          'expectedBytes': 1024,
        }, schema('begin_visual_upload')),
        throwsFormatException,
      );
      expect(
        () => validate({
          'projectId': 'p1',
          'uploadId': 'u1',
          'prompt': 'p' * 2000,
        }, schema('commit_visual_upload')),
        returnsNormally,
      );
      expect(
        () => validate({
          'projectId': 'p1',
          'uploadId': 'u1',
          'prompt': 'p' * 2001,
        }, schema('commit_visual_upload')),
        throwsFormatException,
      );
      // Global string cap remains 128 on identifiers.
      expect(
        () => validate({
          'projectId': 'p' * 129,
          'mimeType': 'video/mp4',
          'expectedBytes': 1024,
        }, schema('begin_visual_upload')),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'MCP visual upload, cross-project isolation, placement, undo, atomic plan and sync preview',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _FakeVisualApi();
      final container = ProviderContainer(
        overrides: [unloadedWorkspace(api)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: EditorScreen({
              'texture': 1,
              'project': {
                'id': 'p1',
                'name': 'Camera Tutorial',
                'recordingMode': 'camera_only',
                'flattened': false,
                'fps': 30,
                'duration': 20000,
                'channels': 1,
                'edit': {
                  'ranges': [
                    [0, 10000],
                    [12000, 20000],
                  ],
                  'layout': builtins()[tutorial],
                  'volume': 1.0,
                  'muted': false,
                },
              },
            }),
          ),
        ),
      );

      final m = container.read(mcpProvider.notifier).service;
      expect(rights[21], 'Import & sync generated visual clips');
      expect(m.access.allowed.contains(21), false);
      expect(m.access.ask.contains(21), true);

      Future<Json> call(String tool, [Json? args]) =>
          m.invoke('test', tool, {'projectId': 'p1', ...?args});

      // Right 21 is off by default: Reject in Ask mode denies upload.
      final deniedUpload = expectLater(
        call('begin_visual_upload', {
          'mimeType': 'video/mp4',
          'expectedBytes': 8,
          'label': 'Intro',
        }),
        throwsFormatException,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Allow begin_visual_upload?'), findsOneWidget);
      await tester.tap(find.text('Reject'));
      await tester.pump();
      await deniedUpload;

      // Enable right 21 for upload & apply tests.
      m.notifier.state = m.access.copyWith(allowed: {...m.access.allowed, 21});

      // Chunked upload: begin -> append -> commit (verify host path stripped).
      api.leakHostPathInCommit = true;
      final begun = await call('begin_visual_upload', {
        'mimeType': 'video/mp4',
        'expectedBytes': 8,
        'label': 'Intro animation',
      });
      final uploadId = begun['uploadId'] as String;
      expect(begun['maxChunkBytes'], 65536);

      // Invalid base64 rejected.
      await expectLater(
        call('append_visual_chunk', {
          'uploadId': uploadId,
          'offset': 0,
          'dataBase64': '!!!not-base64!!!',
        }),
        throwsFormatException,
      );

      final chunk1 = base64Encode([1, 2, 3, 4]);
      final chunk2 = base64Encode([5, 6, 7, 8]);
      final r1 = await call('append_visual_chunk', {
        'uploadId': uploadId,
        'offset': 0,
        'dataBase64': chunk1,
      });
      expect(r1['bytesWritten'], 4);
      final r2 = await call('append_visual_chunk', {
        'uploadId': uploadId,
        'offset': 4,
        'dataBase64': chunk2,
      });
      expect(r2['bytesWritten'], 8);

      // Cross-project uploadId tampering strictly rejected.
      m.activeUploads['foreign-upload'] = 'other-project';
      await expectLater(
        call('append_visual_chunk', {
          'uploadId': 'foreign-upload',
          'offset': 0,
          'dataBase64': chunk1,
        }),
        throwsFormatException,
      );
      await expectLater(
        call('commit_visual_upload', {'uploadId': 'foreign-upload'}),
        throwsFormatException,
      );
      await expectLater(
        call('abort_visual_upload', {'uploadId': 'foreign-upload'}),
        throwsFormatException,
      );
      m.activeUploads.remove('foreign-upload');

      // Commit stages clip and never leaks absolutePath.
      final committed = await call('commit_visual_upload', {
        'uploadId': uploadId,
        'origin': 'ai_generated',
        'prompt': 'Minimalist architecture diagram',
        'transcriptRef': 'beat-0',
      });
      final clip1Id = committed['clipId'] as String;
      expect(committed['clip']['relativeMediaPath'], 'Media/Visuals/$clip1Id.mp4');
      expect(committed['clip'].containsKey('absolutePath'), false);

      // Abort upload cleans up activeUploads.
      final toAbort = await call('begin_visual_upload', {
        'mimeType': 'video/quicktime',
        'expectedBytes': 4,
      });
      final aborted = await call('abort_visual_upload', {
        'uploadId': toAbort['uploadId'],
      });
      expect(aborted['aborted'], true);
      expect(api.abortedUploads, contains(toAbort['uploadId']));
      expect(m.activeUploads.containsKey(toAbort['uploadId']), false);

      // import_visual_clip convenience single-call path + invalid base64 + abort on error.
      await expectLater(
        call('import_visual_clip', {
          'mimeType': 'video/mp4',
          'dataBase64': 'bad base64!!',
        }),
        throwsFormatException,
      );
      api.failNextAppend = true;
      await expectLater(
        call('import_visual_clip', {
          'mimeType': 'video/mp4',
          'dataBase64': base64Encode([9, 10, 11, 12]),
        }),
        throwsStateError,
      );
      expect(api.abortedUploads.length, 2);

      final imported2 = await call('import_visual_clip', {
        'mimeType': 'video/x-m4v',
        'dataBase64': base64Encode([1, 2, 3, 4, 5]),
        'label': 'Beat 2 diagram',
        'origin': 'ai_generated',
        'prompt': 'Timeline flow diagram',
        'transcriptRef': 'beat-1',
      });
      final clip2Id = imported2['clipId'] as String;

      // Cross-project staged clip cannot be placed.
      m.stagedVisualClips['other-project'] = {
        'foreign-clip': {
          'id': 'foreign-clip',
          'label': 'Other',
          'relativeMediaPath': 'Media/Visuals/$_clipUuid5.mp4',
          'mediaDurationMs': 1000,
          'sourceStartMs': 0,
          'sourceEndMs': 1000,
          'fitMode': 'fit',
          'origin': 'imported',
          'muted': true,
          'volume': 0.0,
        },
      };
      await expectLater(
        call('place_visual_clip', {
          'clipId': 'foreign-clip',
          'timelineStartMs': 0,
        }),
        throwsFormatException,
      );

      // list_visual_clips shows placed and staged clips with no host paths.
      final listed = await call('list_visual_clips');
      expect(listed['count'], 0);
      expect(listed['stagedCount'], 2);
      for (final c in List<Json>.from(listed['staged'])) {
        expect(c.containsKey('absolutePath'), false);
        expect(c['relativeMediaPath'], startsWith('Media/Visuals/'));
        expect(c['placed'], false);
      }

      // place_visual_clip defaults to previewOnly: true (does not mutate).
      final previewPlace = await call('place_visual_clip', {
        'clipId': clip1Id,
        'timelineStartMs': 1000,
        'timelineEndMs': 4000,
        'fitMode': 'fill',
      });
      expect(previewPlace['preview'], true);
      expect(previewPlace['proposalId'], isNotNull);
      expect(m.editor!.visualClips, isEmpty);
      expect(m.editor!.drafts.containsKey(previewPlace['proposalId']), true);

      // Stale revision rejected even with right 21 allowed.
      await expectLater(
        call('place_visual_clip', {
          'clipId': clip1Id,
          'timelineStartMs': 1000,
          'previewOnly': false,
          'revision': 999,
        }),
        throwsFormatException,
      );
      expect(m.editor!.visualClips, isEmpty);

      // Applying previewOnly: false commits in ONE undo step.
      final placed = await call('place_visual_clip', {
        'clipId': clip1Id,
        'timelineStartMs': 1000,
        'timelineEndMs': 4000,
        'fitMode': 'fill',
        'previewOnly': false,
        'revision': m.editor!.revision,
      });
      expect(placed['preview'], false);
      expect(m.editor!.visualClips.length, 1);
      expect(m.editor!.visualClips.first['id'], clip1Id);
      expect(m.editor!.visualClips.first['fitMode'], 'fill');

      // Single-step undo removes placement.
      m.editor!.undo(false);
      expect(m.editor!.visualClips, isEmpty);
      m.editor!.undo(true);
      expect(m.editor!.visualClips.length, 1);

      // list_visual_clips marks placed staged clips with placed: true without deleting staged entry.
      final listedAfterPlace = await call('list_visual_clips');
      final stagedAfterPlace = List<Json>.from(listedAfterPlace['staged']);
      expect(
        stagedAfterPlace.firstWhere((c) => c['id'] == clip1Id)['placed'],
        true,
      );
      expect(
        stagedAfterPlace.firstWhere((c) => c['id'] == clip2Id)['placed'],
        false,
      );

      // update_visual_clip preview default then apply + undo.
      final updatePreview = await call('update_visual_clip', {
        'clipId': clip1Id,
        'timelineStartMs': 2000,
        'timelineEndMs': 5000,
        'muted': false,
        'volume': 0.5,
        'label': 'Intro updated',
      });
      expect(updatePreview['preview'], true);
      expect(m.editor!.visualClips.first['timelineStartMs'], 1000);

      final updated = await call('update_visual_clip', {
        'clipId': clip1Id,
        'timelineStartMs': 2000,
        'timelineEndMs': 5000,
        'muted': false,
        'volume': 0.5,
        'label': 'Intro updated',
        'previewOnly': false,
        'revision': m.editor!.revision,
      });
      expect(updated['preview'], false);
      expect(m.editor!.visualClips.first['timelineStartMs'], 2000);
      expect(m.editor!.visualClips.first['muted'], false);
      expect(m.editor!.visualClips.first['volume'], 0.5);
      expect(m.editor!.visualClips.first['label'], 'Intro updated');

      m.editor!.undo(false);
      expect(m.editor!.visualClips.first['timelineStartMs'], 1000);
      expect(m.editor!.visualClips.first['muted'], true);

      // remove_visual_clip is non-destructive and undoable.
      final removePreview = await call('remove_visual_clip', {
        'clipId': clip1Id,
      });
      expect(removePreview['preview'], true);
      expect(m.editor!.visualClips.length, 1);

      await call('remove_visual_clip', {
        'clipId': clip1Id,
        'previewOnly': false,
        'revision': m.editor!.revision,
      });
      expect(m.editor!.visualClips, isEmpty);
      // Clip remains staged (media not deleted).
      expect(m.stagedVisualClips['p1']!.containsKey(clip1Id), true);
      m.editor!.undo(false);
      expect(m.editor!.visualClips.length, 1);

      // Reset to clean visual track via remove_visual_clip for atomic plan test.
      await call('remove_visual_clip', {
        'clipId': clip1Id,
        'previewOnly': false,
      });
      final revBeforeBadPlan = m.editor!.revision;
      final draftsBeforeBadPlan = m.editor!.drafts.length;

      // Atomic propose_visual_plan rejects overlap without mutating state or drafts.
      await expectLater(
        call('propose_visual_plan', {
          'clips': [
            {
              'clipId': clip1Id,
              'timelineStartMs': 1000,
              'timelineEndMs': 4000,
            },
            {
              'clipId': clip2Id,
              'timelineStartMs': 3500,
              'timelineEndMs': 6000,
            },
          ],
          'previewOnly': false,
        }),
        throwsFormatException,
      );
      expect(m.editor!.visualClips, isEmpty);
      expect(m.editor!.revision, revBeforeBadPlan);
      expect(m.editor!.drafts.length, draftsBeforeBadPlan);

      // Valid atomic propose_visual_plan previews cleanly and applies in ONE undo step.
      final planPreview = await call('propose_visual_plan', {
        'clips': [
          {
            'clipId': clip1Id,
            'timelineStartMs': 1000,
            'timelineEndMs': 4000,
            'fitMode': 'fit',
          },
          {
            'clipId': clip2Id,
            'timelineStartMs': 13000,
            'timelineEndMs': 16000,
            'fitMode': 'fill',
          },
        ],
        'replaceExisting': true,
        'previewOnly': true,
        'revision': m.editor!.revision,
      });
      expect(planPreview['preview'], true);
      expect(planPreview['count'], 2);
      expect(m.editor!.visualClips, isEmpty);

      final planApplied = await call('propose_visual_plan', {
        'clips': [
          {
            'clipId': clip1Id,
            'timelineStartMs': 1000,
            'timelineEndMs': 4000,
            'fitMode': 'fit',
          },
          {
            'clipId': clip2Id,
            'timelineStartMs': 13000,
            'timelineEndMs': 16000,
            'fitMode': 'fill',
          },
        ],
        'replaceExisting': true,
        'previewOnly': false,
        'revision': m.editor!.revision,
      });
      expect(planApplied['count'], 2);
      expect(m.editor!.visualClips.length, 2);

      // Single undo reverts entire batch.
      m.editor!.undo(false);
      expect(m.editor!.visualClips, isEmpty);
      m.editor!.undo(true);
      expect(m.editor!.visualClips.length, 2);

      // get_sync_preview asks for rights 6 & 8 when not allowed.
      final deniedSync = expectLater(
        call('get_sync_preview'),
        throwsFormatException,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Allow get_sync_preview?'), findsOneWidget);
      await tester.tap(find.text('Reject'));
      await tester.pump();
      await deniedSync;

      // Grant rights 6 & 8 and verify bounded frames mapped to edited ms.
      m.notifier.state = m.access.copyWith(allowed: {...m.access.allowed, 6, 8});
      final sync = await call('get_sync_preview', {
        'paddingMs': 250,
        'maximumWidth': 640,
      });
      final frames = List<Json>.from(sync['frames'] as List);
      final images = List<Json>.from(sync['_images'] as List);
      expect(frames.length, 6);
      expect(images.length, 6);
      expect(api.lastSampledSource, 'composite');
      // Clip 1: [1000, 4000] -> edited 750, 2500, 4250
      // Clip 2: [13000, 16000] after cut [10000, 12000] -> edited 10750, 12500, 14250
      expect(frames.map((f) => f['editedMs']).toList(), [
        750,
        2500,
        4250,
        10750,
        12500,
        14250,
      ]);
      expect(frames.map((f) => f['role']).toList(), [
        'before',
        'midpoint',
        'after',
        'before',
        'midpoint',
        'after',
      ]);

      // Verify max 12 frames cap even when 5 clips exist.
      m.editor!.change((edit) {
        edit['visualClips'] = [
          for (var i = 0; i < 5; i++)
            {
              'id': api._uuids[i],
              'label': 'Clip $i',
              'relativeMediaPath': 'Media/Visuals/${api._uuids[i]}.mp4',
              'mediaDurationMs': 1500,
              'sourceStartMs': 0,
              'sourceEndMs': 1500,
              'timelineStartMs': i * 2000,
              'timelineEndMs': i * 2000 + 1000,
              'muted': true,
              'volume': 0.0,
              'fitMode': 'fit',
              'origin': 'ai_generated',
            },
        ];
      });
      final capped = await call('get_sync_preview', {'paddingMs': 200});
      expect((capped['frames'] as List).length, lessThanOrEqualTo(12));
      expect((capped['_images'] as List).length, (capped['frames'] as List).length);

      // Single-clip filter works.
      final filtered = await call('get_sync_preview', {
        'clipId': _clipUuid2,
        'paddingMs': 200,
      });
      expect((filtered['frames'] as List).length, 3);
      for (final f in List<Json>.from(filtered['frames'] as List)) {
        expect(f['clipId'], _clipUuid2);
      }

      // H2: clearProjectState removes project-scoped staged clips and uploads,
      // and stop() clears activeUploads.
      m.activeUploads['u-p1'] = 'p1';
      m.activeUploads['u-other'] = 'other-project';
      m.clearProjectState('p1');
      expect(m.stagedVisualClips.containsKey('p1'), false);
      expect(m.activeUploads.containsKey('u-p1'), false);
      expect(m.activeUploads.containsKey('u-other'), true);
      expect(m.stagedVisualClips.containsKey('other-project'), true);

      await m.stop();
      expect(m.activeUploads, isEmpty);

      await tester.pumpWidget(const SizedBox());
    },
  );
}
