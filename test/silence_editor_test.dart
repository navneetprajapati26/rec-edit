import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/domain/track_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/editor/presentation/screens/editor_screen.dart';
import 'package:recedit/features/editor/presentation/widgets/timeline_view.dart';
import 'package:recedit/features/mcp/application/integration.dart';
import 'package:recedit/features/silence/presentation/widgets/panel.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'workspace_helpers.dart';

class _Fake extends ProjectApi {
  int saved = 0;
  String? preview;
  @override
  Future<String?> importVisualClip(String projectId) async => null;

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
  Future<void> saveProject() async {}
  @override
  Future<void> previewRanges(String id, String? editJson) async {
    preview = editJson;
  }

  @override
  Future<String> editorStatus() async => '{}';
  @override
  Future<List<double>> waveform(String id) async => [];
  @override
  Future<String> thumbnail(String id, int timeMs, int generation) async =>
      throw StateError('No image');
  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {
    saved++;
  }

  @override
  Future<void> updateScript(String id, String scriptText) async {}

  @override
  Future<SpeechResult> analyzeSpeech(SpeechRequest request) async =>
      SpeechResult(
        available: false,
        locale: request.locale ?? 'en-US',
        segments: const [],
        reason: 'On-device speech recognition is unavailable in tests.',
      );

  @override
  Future<double> speechProgress(String operation) async => 0.0;

  @override
  Future<void> cancelSpeech(String operation) async {}

  @override
  Future<String> speechAvailability() async =>
      '{"available":false,"supportsOnDevice":false,"authorizationStatus":"unsupported","reason":"On-device speech recognition is unavailable in tests."}';

  @override
  Future<List<QuietSection>> analyzeAudio(AudioRequest request) async {
    expect(request.spans.last.start, 4000);
    expect(request.minimum, 2000);
    return [
      QuietSection(
        start: 4200,
        end: 6700,
        duration: 2500,
        dbfs: -66,
        cutStart: 4450,
        cutEnd: 6500,
      ),
    ];
  }
}

/// Finds two pauses at source times 2 s and 5 s. Speech runs until [speech] ends.
class _ClipFake extends _Fake {
  final speech = Completer<SpeechResult>();
  @override
  Future<SpeechResult> analyzeSpeech(SpeechRequest request) => speech.future;
  @override
  Future<double> analysisProgress(String operation) async => 0;
  @override
  Future<void> cancelAnalysis(String operation) async {}
  @override
  Future<List<double>> getAssetWaveform(String p, String a) async => [];
  @override
  Future<List<QuietSection>> analyzeAudio(AudioRequest request) async => [
    for (final start in [2000, 5000])
      QuietSection(
        start: start,
        end: start + 1000,
        duration: 1000,
        dbfs: -60,
        cutStart: start,
        cutEnd: start + 1000,
      ),
  ];
}

const _clipAsset = '22222222-2222-4222-8222-222222222001';
const _clipTrack = '22222222-2222-4222-8222-222222222002';

/// One sound of 8 s that starts at 2 s, so timeline and source times differ.
Json _clipProject() => {
  'version': 3,
  'id': '11111111-1111-4111-8111-111111111111',
  'name': 'Clips',
  'media': '',
  'duration': 0,
  'flattened': false,
  'width': 1920,
  'height': 1080,
  'fps': 30,
  'channels': 0,
  'assets': [
    {
      'id': _clipAsset,
      'kind': 'audio',
      'label': 'Narration',
      'relativeMediaPath': 'Media/Assets/$_clipAsset.m4a',
      'mediaDurationMs': 8000,
      'width': 0,
      'height': 0,
      'fps': 0.0,
      'audioRate': 48000.0,
      'channels': 1,
      'tracks': {
        'audio': {'trackID': 1, 'offsetSec': 0.0},
      },
      'createdAt': 1.0,
      'origin': 'imported',
    },
  ],
  'tracks': [makeTrack(id: _clipTrack, kind: 'audio', name: 'Voice')],
  'clips': [
    {
      'id': '22222222-2222-4222-8222-222222222003',
      'assetId': _clipAsset,
      'trackId': _clipTrack,
      'sourceRole': 'audio',
      'sourceStartMs': 0,
      'sourceEndMs': 8000,
      'timelineStartMs': 2000,
      'timelineEndMs': 10000,
      'label': 'Narration',
      'groupId': null,
      'muted': false,
      'volume': 1.0,
      'fitMode': 'fit',
      'layerOverride': null,
      'placeholder': false,
    },
  ],
  'groups': <Json>[],
  'edit': {
    'ranges': <List<int>>[],
    'layout': builtins()[tutorial],
    'volume': 1.0,
    'muted': false,
  },
};

void main() {
  group('Projects with clips', () {
    Future<EditorController> show(
      WidgetTester tester,
      _ClipFake api,
      Widget Function(EditorController e) child,
    ) async {
      tester.view
        ..physicalSize = const Size(1000, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final e = EditorController(api, _clipProject());
      addTearDown(e.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(listenable: e, builder: (_, _) => child(e)),
          ),
        ),
      );
      await tester.pump();
      return e;
    }

    final cuts = find.byWidgetPredicate(
      (w) => '${w.key}'.contains('silence-cut-'),
    );

    testWidgets('the timeline shows selected cuts and markers in place', (
      tester,
    ) async {
      final e = await show(tester, _ClipFake(), TimelineView.new);
      expect(cuts, findsNothing);
      e.markAt(4000);
      e.analyze({});
      await tester.pumpAndSettle();
      expect(e.proposal!.cuts, [
        [4000, 5000],
        [7000, 8000],
      ]);
      final first = find.byKey(const ValueKey('silence-cut-4000'));
      final second = find.byKey(const ValueKey('silence-cut-7000'));
      final a = tester.getRect(first), b = tester.getRect(second);
      expect(b.left - a.left, closeTo(a.width * 3, 1), reason: '3 s apart');
      final marker = find.byIcon(Icons.bookmark_rounded);
      expect(tester.getCenter(marker).dx, closeTo(a.left, 1));

      await tester.tap(marker);
      await tester.pumpAndSettle();
      expect(e.position, 4000);

      e.proposal!.excluded.add(0);
      e.refresh();
      await tester.pump();
      expect(first, findsNothing);
      expect(second, findsOneWidget);

      // The preview shows the shorter timeline, where nothing is left to cut.
      e.proposal!.excluded
        ..clear()
        ..add(1);
      await e.preview(e.proposal);
      await tester.pumpAndSettle();
      expect(e.duration, 9000);
      expect(cuts, findsNothing);
      await e.preview(null);
      await tester.pumpAndSettle();
      expect(cuts, findsOneWidget);
    });

    testWidgets('the panel waits for a running analysis and can cancel', (
      tester,
    ) async {
      final api = _ClipFake();
      final e = await show(tester, api, SilencePanel.new);
      expect(find.textContaining('Listens to “Narration”'), findsOneWidget);
      e.analyzeSpeech({});
      await tester.pump();
      final analyze = find.text('Analyze audio');
      const waiting = 'Waiting for another analysis to finish';
      await tester.ensureVisible(analyze);
      await tester.tap(analyze);
      await tester.pump();
      expect(e.operation!.state, 'queued');
      expect(find.text(waiting), findsOneWidget);
      expect(analyze, findsNothing);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(e.operation!.state, 'cancelled');
      expect(find.text(waiting), findsNothing);
      expect(e.speechOperation!.state, 'running');

      await tester.ensureVisible(analyze);
      await tester.tap(analyze);
      await tester.pump();
      api.speech.complete(
        SpeechResult(available: true, locale: 'en-US', segments: const []),
      );
      await tester.pumpAndSettle();
      expect(find.text(waiting), findsNothing);
      expect(find.text('2 quiet cuts selected'), findsOneWidget);
      expect(find.text('00:00:04.000 – 00:00:05.000'), findsOneWidget);
      expect(find.text('00:00:10.000 → 00:00:08.000'), findsOneWidget);
    });
  });

  testWidgets(
    'MCP and Flutter share a reversible preview and approval-gated history',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _Fake();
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
                'id': 'p',
                'name': 'Tutorial',
                'flattened': false,
                'fps': 30,
                'duration': 7000,
                'channels': 2,
                'edit': {
                  'ranges': [
                    [0, 1000],
                    [4000, 7000],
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
      expect(m.access.running, false);
      await expectLater(
        m.invoke('test', 'get_project_details', {'projectId': 'unknown'}),
        throwsFormatException,
      );
      Future<Json> call(String tool, [Json? args]) =>
          m.invoke('test', tool, {'projectId': 'p', ...?args});
      final start = await call('suggest_silence_cuts', {'minimum': 2000});
      await tester.pump();
      final status = await call('get_operation_status', {
        'operationId': start['operationId'],
      });
      expect(status['state'], 'completed');
      final p = status['result']['proposal'];
      expect(p['cuts'][0]['edited'], [1450, 3500]);
      final args = {'proposalId': p['proposalId']};
      await call('preview_edits', args);
      await tester.pump();
      expect(api.preview, isNotNull);
      expect(m.editor!.duration, 1950);
      expect(api.saved, 0);
      await expectLater(call('apply_edits', args), throwsFormatException);
      m.notifier.state = m.access.copyWith(allowed: {...m.access.allowed, 4});
      final approval = call('apply_edits', args);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Approve'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await approval;
      expect(api.preview, isNull);
      expect(api.saved, 1);
      await expectLater(call('apply_edits', args), throwsFormatException);
      m.notifier.state = m.access.copyWith(automatic: true);
      await call('undo_edit');
      expect(m.editor!.duration, 4000);
      await call('redo_edit');
      expect(m.editor!.duration, 1950);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
