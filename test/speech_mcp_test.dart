import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/domain/speech.dart';
import 'package:recedit/features/editor/presentation/screens/editor_screen.dart';
import 'package:recedit/features/mcp/application/integration.dart';
import 'package:recedit/features/mcp/domain/tools.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'workspace_helpers.dart';

class _FakeSpeechApi extends ProjectApi {
  final List<String> updatedScripts = [];
  final List<String> cancelledSpeechOps = [];
  SpeechRequest? lastSpeechRequest;
  Completer<SpeechResult>? pendingSpeech;
  SpeechResult speechResult = SpeechResult(
    available: true,
    locale: 'en-US',
    segments: [
      SpeechSegment(
        start: 200,
        end: 1800,
        text: 'Welcome to RECedit tutorial',
        confidence: 0.95,
        energyPeak: -12.4,
      ),
      SpeechSegment(
        start: 2500,
        end: 4200,
        text: 'This part was cut out',
        confidence: 0.88,
        energyPeak: -18.0,
      ),
      SpeechSegment(
        start: 5600,
        end: 7400,
        text: 'Now let us export the video',
        confidence: 0.92,
        energyPeak: -10.5,
      ),
    ],
  );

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
  Future<void> previewRanges(String id, String? editJson) async {}

  @override
  Future<String> editorStatus() async => '{}';

  @override
  Future<List<double>> waveform(String id) async => [];

  @override
  Future<String> thumbnail(String id, int timeMs, int generation) async =>
      throw StateError('No image');

  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {}

  @override
  Future<void> updateScript(String id, String scriptText) async {
    updatedScripts.add(scriptText);
  }

  @override
  Future<SpeechResult> analyzeSpeech(SpeechRequest request) async {
    lastSpeechRequest = request;
    if (pendingSpeech != null) {
      final result = await pendingSpeech!.future;
      pendingSpeech = null;
      return result;
    }
    return speechResult;
  }

  @override
  Future<double> speechProgress(String operation) async => 0.5;

  @override
  Future<void> cancelSpeech(String operation) async {
    cancelledSpeechOps.add(operation);
  }

  @override
  Future<String> speechAvailability() async =>
      '{"available":true,"supportsOnDevice":true,"authorizationStatus":"authorized"}';

  @override
  Future<List<QuietSection>> analyzeAudio(AudioRequest request) async => [
    QuietSection(
      start: 500,
      end: 1200,
      duration: 700,
      dbfs: -60,
      cutStart: 600,
      cutEnd: 1100,
    ),
  ];

  @override
  Future<double> analysisProgress(String operation) async => 0.5;

  @override
  Future<void> cancelAnalysis(String operation) async {}
}

void main() {
  test(
    'mapSpeechSegmentsToTimeline handles removed middle cuts and partial overlaps',
    () {
      final timeline = Timeline([
        [0, 2000],
        [5000, 8000],
      ]);
      final segments = [
        SpeechSegment(
          start: 100,
          end: 900,
          text: 'fully retained',
          confidence: 0.9,
          energyPeak: -14.0,
        ),
        SpeechSegment(
          start: 1500,
          end: 3000,
          text: 'trailing overlap',
          confidence: 0.85,
          energyPeak: -16.5,
        ),
        SpeechSegment(
          start: 2200,
          end: 4800,
          text: 'completely cut',
          confidence: 0.7,
          energyPeak: -22.0,
        ),
        SpeechSegment(
          start: 4000,
          end: 6000,
          text: 'leading overlap',
          confidence: 0.8,
          energyPeak: -15.0,
        ),
        SpeechSegment(
          start: 1800,
          end: 5500,
          text: 'spans cut',
          confidence: 0.95,
          energyPeak: -11.0,
        ),
      ];

      final mapped = mapSpeechSegmentsToTimeline(segments, timeline);
      expect(mapped.length, 5);

      expect(mapped[0]['editedStartMs'], 100);
      expect(mapped[0]['editedEndMs'], 900);
      expect(mapped[0]['inEditedTimeline'], true);
      expect(mapped[0]['text'], 'fully retained');
      expect(mapped[0]['confidence'], 0.9);
      expect(mapped[0]['energyPeak'], -14.0);

      expect(mapped[1]['editedStartMs'], 1500);
      expect(mapped[1]['editedEndMs'], 2000);
      expect(mapped[1]['inEditedTimeline'], true);

      expect(mapped[2]['editedStartMs'], isNull);
      expect(mapped[2]['editedEndMs'], isNull);
      expect(mapped[2]['inEditedTimeline'], false);

      expect(mapped[3]['editedStartMs'], 2000);
      expect(mapped[3]['editedEndMs'], 3000);
      expect(mapped[3]['inEditedTimeline'], true);

      expect(mapped[4]['editedStartMs'], 1800);
      expect(mapped[4]['editedEndMs'], 2500);
      expect(mapped[4]['inEditedTimeline'], true);
    },
  );

  test(
    'alignScriptToSegments and buildNarrationBeats compute alignment, pauses, energy and webcam hints',
    () {
      final mapped = [
        {
          'sourceStartMs': 500,
          'sourceEndMs': 2500,
          'editedStartMs': 500,
          'editedEndMs': 2500,
          'inEditedTimeline': true,
          'text': 'Welcome to the RECedit tutorial.',
          'confidence': 0.96,
          'energyPeak': -9.5,
        },
        {
          'sourceStartMs': 3300,
          'sourceEndMs': 5300,
          'editedStartMs': 3300,
          'editedEndMs': 5300,
          'inEditedTimeline': true,
          'text': 'Export your video as MP4 when ready.',
          'confidence': 0.91,
          'energyPeak': -12.0,
        },
      ];
      const script = '''
Welcome to the RECedit tutorial today!
Here is an unused talking point about bananas.
Export your video as MP4.
''';

      final aligned = alignScriptToSegments(script, mapped);
      expect(mapped[0].containsKey('scriptBeatIndex'), false);
      expect(aligned[0]['scriptBeatIndex'], 0);
      expect(aligned[0]['scriptText'], 'Welcome to the RECedit tutorial today!');
      expect((aligned[0]['matchScore'] as double), greaterThan(0.7));
      expect(aligned[1]['scriptBeatIndex'], 2);
      expect(aligned[1]['scriptText'], 'Export your video as MP4.');
      expect((aligned[1]['matchScore'] as double), greaterThan(0.7));

      final beats = buildNarrationBeats(mapped, scriptText: script);
      expect(beats.length, 2);
      expect(beats[0]['index'], 0);
      expect(beats[0]['durationMs'], 2000);
      expect(beats[0]['pauseBeforeMs'], 500);
      expect(beats[0]['pauseAfterMs'], 800);
      expect(beats[0]['energyPeak'], -9.5);
      expect(beats[0]['scriptLine'], 'Welcome to the RECedit tutorial today!');
      expect(beats[0]['webcamSampleHint'], {
        'tool': 'get_video_frame',
        'source': 'webcam',
        'timelineMode': 'edited',
        'timestampMs': 1500,
      });

      expect(beats[1]['index'], 1);
      expect(beats[1]['pauseBeforeMs'], 800);
      expect(beats[1]['pauseAfterMs'], 0);
      expect(beats[1]['energyPeak'], -12.0);
      expect(beats[1]['webcamSampleHint'], {
        'tool': 'get_video_frame',
        'source': 'webcam',
        'timelineMode': 'edited',
        'timestampMs': 4300,
      });
    },
  );

  test(
    'validate honors custom maxLength and minLength without weakening default string caps',
    () {
      final scriptSchema = schema('set_project_script');
      expect(
        () => validate({'projectId': 'p1', 'text': ''}, scriptSchema),
        returnsNormally,
      );
      expect(
        () => validate({'projectId': 'p1', 'text': 'a' * 20000}, scriptSchema),
        returnsNormally,
      );
      expect(
        () => validate({'projectId': 'p1', 'text': 'a' * 40000}, scriptSchema),
        returnsNormally,
      );
      expect(
        () => validate({'projectId': 'p1', 'text': 'a' * 40001}, scriptSchema),
        throwsFormatException,
      );

      // Ordinary string fields remain capped at 128 and non-empty.
      expect(
        () => validate({'projectId': '', 'text': 'ok'}, scriptSchema),
        throwsFormatException,
      );
      expect(
        () => validate({'projectId': 'p' * 129, 'text': 'ok'}, scriptSchema),
        throwsFormatException,
      );
      expect(
        () => validate(
          {'projectId': 'p1', 'locale': 'x' * 129},
          schema('analyze_speech'),
        ),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'MCP script, permissions, revision check, speech operation tracking, transcript and narration beats',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _FakeSpeechApi();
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
                'name': 'Speech Demo',
                'flattened': false,
                'fps': 30,
                'duration': 8000,
                'channels': 1,
                'script': {
                  'text': 'Welcome to RECedit.\nNow export the video.',
                  'updatedAt': 1700000000.0,
                  'version': 1,
                },
                'edit': {
                  'ranges': [
                    [0, 2000],
                    [5000, 8000],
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
      expect(rights[19], 'Edit project script');
      expect(rights[20], 'Analyze speech and transcripts');
      expect(m.access.allowed.contains(19), false);
      expect(m.access.allowed.contains(20), false);
      expect(m.access.ask.contains(19), true);
      expect(m.access.ask.contains(20), true);

      Future<Json> call(String tool, [Json? args]) =>
          m.invoke('test', tool, {'projectId': 'p', ...?args});

      // get_project_script requires only read access (0).
      final initialScript = await call('get_project_script');
      expect(initialScript['hasScript'], true);
      expect(initialScript['wordCount'], 7);
      expect(initialScript['revision'], 0);
      expect(
        initialScript['script']['text'],
        'Welcome to RECedit.\nNow export the video.',
      );

      // set_project_script defaults to previewOnly: true (requires only right 2).
      final preview = await call('set_project_script', {
        'text': 'Updated script line one.\nLine two.',
      });
      expect(preview['preview'], true);
      expect(
        preview['previousText'],
        'Welcome to RECedit.\nNow export the video.',
      );
      expect(preview['proposedText'], 'Updated script line one.\nLine two.');
      expect(api.updatedScripts, isEmpty);

      // Applying without right 19 prompts in Ask mode; Reject denies it.
      final deniedExpect = expectLater(
        call('set_project_script', {
          'text': 'Should not apply',
          'previewOnly': false,
        }),
        throwsFormatException,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Allow set_project_script?'), findsOneWidget);
      await tester.tap(find.text('Reject'));
      await tester.pump();
      await deniedExpect;
      expect(api.updatedScripts, isEmpty);

      // Stale revision rejected even with right 19 allowed.
      m.notifier.state = m.access.copyWith(allowed: {...m.access.allowed, 19});
      await expectLater(
        call('set_project_script', {
          'text': 'Stale write',
          'previewOnly': false,
          'revision': 99,
        }),
        throwsFormatException,
      );
      expect(api.updatedScripts, isEmpty);

      // Apply flow succeeds with valid revision and preserves one-step undo.
      final applied = await call('set_project_script', {
        'text': 'Welcome to RECedit tutorial.\nNow let us export the video.',
        'previewOnly': false,
        'revision': 0,
      });
      expect(applied['preview'], false);
      expect(
        applied['proposedText'],
        'Welcome to RECedit tutorial.\nNow let us export the video.',
      );
      expect(api.updatedScripts.length, 1);
      expect(
        m.editor!.project['script']['text'],
        'Welcome to RECedit tutorial.\nNow let us export the video.',
      );
      expect(m.editor!.canUndoScript, true);

      // analyze_speech and get_transcript require right 20 (Ask prompt).
      final speechDeniedExpect = expectLater(
        call('analyze_speech'),
        throwsFormatException,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Allow analyze_speech?'), findsOneWidget);
      await tester.tap(find.text('Reject'));
      await tester.pump();
      await speechDeniedExpect;

      // Allow right 20 and test analyze_speech -> cancel_operation first.
      m.notifier.state = m.access.copyWith(allowed: {...m.access.allowed, 20});
      api.pendingSpeech = Completer<SpeechResult>();
      final running = await call('analyze_speech', {'locale': 'en-US'});
      expect(running['state'], 'running');
      expect(running['kind'], 'speech');
      final cancelled = await call('cancel_operation', {
        'operationId': running['operationId'],
      });
      expect(cancelled['state'], 'cancelled');
      expect(api.cancelledSpeechOps, contains(running['operationId']));
      api.pendingSpeech!.complete(api.speechResult);
      await tester.pump();

      // Run analyze_speech to completion -> get_operation_status -> get_transcript -> get_narration_segments.
      final started = await call('analyze_speech', {'locale': 'en-US'});
      await tester.pump();
      final opStatus = await call('get_operation_status', {
        'operationId': started['operationId'],
      });
      expect(opStatus['state'], 'completed');
      expect(opStatus['kind'], 'speech');
      expect(opStatus['result']['available'], true);
      expect(opStatus['result']['count'], 3);

      // get_transcript defaults includeCut: false.
      final transcript = await call('get_transcript');
      final retainedSegs = List<Json>.from(transcript['segments']);
      expect(retainedSegs.length, 2);
      expect(retainedSegs[0]['editedStartMs'], 200);
      expect(retainedSegs[0]['editedEndMs'], 1800);
      expect(retainedSegs[1]['editedStartMs'], 2600);
      expect(retainedSegs[1]['editedEndMs'], 4400);

      final withCut = await call('get_transcript', {'includeCut': true});
      final allSegs = List<Json>.from(withCut['segments']);
      expect(allSegs.length, 3);
      expect(allSegs[1]['editedStartMs'], isNull);
      expect(allSegs[1]['inEditedTimeline'], false);

      // get_narration_segments with script alignment and energy.
      final narrationRes = await call('get_narration_segments');
      final beats = List<Json>.from(narrationRes['beats']);
      expect(beats.length, 2);
      expect(beats[0]['scriptLine'], 'Welcome to RECedit tutorial.');
      expect(beats[0]['energyPeak'], -12.4);
      expect(beats[0]['webcamSampleHint']['tool'], 'get_video_frame');
      expect(beats[0]['webcamSampleHint']['source'], 'webcam');
      expect(beats[0]['webcamSampleHint']['timestampMs'], 1000);
      expect(beats[1]['pauseBeforeMs'], 800);
      expect(beats[1]['scriptLine'], 'Now let us export the video.');

      // Omitting energy and alignment works cleanly.
      final leanRes = await call('get_narration_segments', {
        'includeScriptAlignment': false,
        'includeEnergy': false,
      });
      final leanBeats = List<Json>.from(leanRes['beats']);
      expect(leanBeats[0].containsKey('energyPeak'), false);
      expect(leanBeats[0].containsKey('scriptLine'), false);

      // Silence operations still work seamlessly with get_operation_status under right 1.
      final silenceOp = await call('suggest_silence_cuts', {'minimum': 500});
      await tester.pump();
      final silenceStatus = await call('get_operation_status', {
        'operationId': silenceOp['operationId'],
      });
      expect(silenceStatus['state'], 'completed');

      // Cache invalidates if project['id'] changes.
      m.editor!.project['id'] = 'other';
      expect(m.editor!.cachedTranscript, isNull);
      m.editor!.project['id'] = 'p';

      // Undo script restores previous text.
      await m.editor!.undoProjectScript();
      expect(
        m.editor!.project['script']['text'],
        'Welcome to RECedit.\nNow export the video.',
      );

      await tester.pumpWidget(const SizedBox());
    },
  );
}
