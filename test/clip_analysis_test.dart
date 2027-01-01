import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:recedit/features/editor/application/inspection.dart';
import 'package:recedit/features/editor/domain/commands.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/domain/track_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/generated/recorder.g.dart';

String _id(int n) =>
    '22222222-2222-4222-8222-${n.toString().padLeft(12, '0')}';
final _take = _id(1), _music = _id(2), _still = _id(3);
final _screen = _id(11), _camera = _id(12), _mic = _id(13), _extra = _id(14);
final _group = _id(31);

Json _asset(
  String id,
  String kind,
  int duration, {
  String origin = 'recorded',
}) {
  final audio = kind == 'audio';
  final still = kind == 'image';
  return {
    'id': id,
    'kind': kind,
    'label': 'Asset $kind',
    'relativeMediaPath':
        'Media/Assets/$id.${audio
            ? 'm4a'
            : still
            ? 'png'
            : 'mov'}',
    'mediaDurationMs': duration,
    'width': audio ? 0 : 1920,
    'height': audio ? 0 : 1080,
    'fps': audio ? 0.0 : 30.0,
    'audioRate': still ? 0.0 : 48000.0,
    'channels': still ? 0 : 1,
    'tracks': {
      if (kind == 'screen_camera') ...{
        'screen': {'trackID': 1, 'offsetSec': 0.0},
        'camera': {'trackID': 2, 'offsetSec': 0.0},
      },
      if (!still) 'audio': {'trackID': 3, 'offsetSec': 0.0},
    },
    'createdAt': 1700000000.0,
    'origin': origin,
  };
}

Json _clip(
  int n,
  String track,
  String role,
  int start,
  int end, {
  String? asset,
  int source = 0,
  String? group,
}) => {
  'id': _id(n),
  'assetId': asset ?? _take,
  'trackId': track,
  'sourceRole': role,
  'sourceStartMs': source,
  'sourceEndMs': source + end - start,
  'timelineStartMs': start,
  'timelineEndMs': end,
  'label': null,
  'groupId': group,
  'muted': role != 'audio',
  'volume': role == 'audio' ? 1.0 : 0.0,
  'fitMode': 'fit',
  'layerOverride': null,
  'placeholder': false,
};

List<Json> _tracks() => [
  makeTrack(
    id: _camera,
    kind: 'video',
    name: 'Camera',
    suggestedRole: 'camera',
  ),
  makeTrack(
    id: _screen,
    kind: 'video',
    name: 'Screen',
    suggestedRole: 'screen',
  ),
  makeTrack(
    id: _mic,
    kind: 'audio',
    name: 'Microphone',
    suggestedRole: 'audio',
  ),
  makeTrack(id: _extra, kind: 'audio', name: 'Music'),
];

/// A 111 s screen, camera and microphone take, linked, without source ranges.
Json _project({List<Json>? clips, List<Json>? groups, List<Json>? assets}) => {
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
  'assets':
      assets ??
      [
        _asset(_take, 'screen_camera', 111000),
        _asset(_music, 'audio', 20000, origin: 'imported'),
        _asset(_still, 'image', 600000, origin: 'imported'),
      ],
  'tracks': _tracks(),
  'clips':
      clips ??
      [
        _clip(21, _screen, 'screen', 0, 111000, group: _group),
        _clip(22, _camera, 'camera', 0, 111000, group: _group),
        _clip(23, _mic, 'audio', 0, 111000, group: _group),
      ],
  'groups':
      groups ??
      (clips != null
          ? <Json>[]
          : [
              {
                'id': _group,
                'name': 'Take',
                'clipIds': [_id(21), _id(22), _id(23)],
                'color': null,
                'createdAt': 1700000000.0,
              },
            ]),
  'edit': {
    'ranges': <dynamic>[],
    'layout': builtins()[tutorial]!,
    'volume': 1.0,
    'muted': false,
  },
};

class _Api extends ProjectApi {
  final audio = <AudioRequest>[], speech = <SpeechRequest>[];
  final cancelled = <String>[], previews = <String?>[], edits = <String>[];
  final samples = <(Json, String, List<int>, int, int)>[];
  List<QuietSection> quiet = [];
  List<SpeechSegment> heard = [];
  bool speechAvailable = true;

  /// While set, analyses wait for it.
  Completer<void>? gate;
  Future<String?> Function(ExportOptions options)? onExport;
  String status = '{}';
  Uint8List? pixel;

  @override
  Future<List<QuietSection>> analyzeAudio(AudioRequest request) async {
    audio.add(request);
    await gate?.future;
    return quiet;
  }

  @override
  Future<SpeechResult> analyzeSpeech(SpeechRequest request) async {
    speech.add(request);
    await gate?.future;
    return SpeechResult(
      available: speechAvailable,
      locale: 'en-US',
      reason: speechAvailable ? null : 'Not allowed',
      segments: speechAvailable ? heard : [],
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
  Future<void> cancelSpeech(String operation) async =>
      cancelled.add(operation);
  @override
  Future<String> editorStatus() async => status;
  @override
  Future<void> editorCommand(EditorAction action, double value) async {}
  @override
  Future<List<double>> waveform(String id) async => [];
  @override
  Future<List<double>> getAssetWaveform(String id, String assetId) async => [
    .1,
    .5,
  ];
  @override
  Future<void> saveProject() async {}
  @override
  Future<void> updateEdit(String id, String editJson, int revision) async =>
      edits.add(editJson);
  @override
  Future<void> previewRanges(String id, String? editJson) async =>
      previews.add(editJson);
  @override
  Future<String?> exportMovie(ExportOptions options, String name) =>
      onExport!(options);
  @override
  Future<String> exportMetadata() async => '{"bytes": 5}';
  @override
  Future<String> createVoiceAsset(VoiceRequest request) async =>
      jsonEncode(_asset(_id(9), 'audio', 3000, origin: 'ai_generated'));
  @override
  Future<List<String>> importAssets(String projectId) async => [
    jsonEncode(_asset(_id(7), 'audio', 4000, origin: 'imported')),
    jsonEncode(_asset(_id(8), 'image', 5000, origin: 'imported')),
  ];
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
    samples.add((jsonDecode(editJson), source, times, width, height));
    return [
      for (final t in times)
        FrameSample(
          image: pixel ?? Uint8List(0),
          actualMs: t,
          width: width,
          height: height,
          change: 0,
        ),
    ];
  }
}

Future<Uint8List> _png() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawPaint(ui.Paint());
  final image = await recorder.endRecording().toImage(2, 2);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  return bytes!.buffer.asUint8List();
}

QuietSection _silence(int start, int end) => QuietSection(
  start: start,
  end: end,
  duration: end - start,
  dbfs: -60,
  cutStart: start,
  cutEnd: end,
);

SpeechSegment _said(int start, int end, String text) =>
    SpeechSegment(start: start, end: end, text: text);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Api api;
  EditorController open([Json? project]) {
    api = _Api();
    final e = EditorController(api, project ?? _project());
    addTearDown(e.dispose);
    return e;
  }

  Json run(Json state, Json command) {
    final next = clone(state);
    runEdit(next, command, 0, const {});
    expect(
      validateState(
        assets: assetsOf(next),
        tracks: tracksOf(next),
        clips: clipsOf(next),
        groups: groupsOf(next),
      ),
      isNull,
    );
    return next;
  }

  List<List<int>> times(Json state, String trackId) => [
    for (final c in clipsOf(state))
      if (c['trackId'] == trackId)
        [
          c['timelineStartMs'],
          c['timelineEndMs'],
          c['sourceStartMs'],
          c['sourceEndMs'],
        ],
  ];
  Matcher refuses(String text) => throwsA(
    isA<FormatException>().having((x) => x.message, 'message', contains(text)),
  );

  group('timeline commands on clips', () {
    test('trim_start and remove_ranges cut the start of a 111 s take', () {
      final e = open();
      expect(e.edit['ranges'], isEmpty);
      for (final command in [
        {'action': 'trim_start', 'durationMs': 1650},
        {
          'action': 'remove_ranges',
          'ranges': [
            {'start': 0, 'end': 1650},
          ],
        },
        {'action': 'remove_range', 'start': 0, 'end': 1650},
        {'action': 'trim_video', 'start': 1650, 'end': 111000},
      ]) {
        final next = run(e.edit, command);
        expect(editDuration(next), 109350, reason: '$command');
        for (final track in [_screen, _camera, _mic]) {
          expect(times(next, track), [
            [0, 109350, 1650, 111000],
          ]);
        }
        expect(next['groups'], hasLength(1));
        expect(next['ranges'], isEmpty);
      }
      expect(
        editDuration(run(e.edit, {'action': 'trim_end', 'durationMs': 1000})),
        110000,
      );
    });

    test('a cut in the middle ripples every track and divides the group', () {
      final clips = [
        ..._project()['clips'] as List<Json>,
        _clip(24, _extra, 'audio', 9000, 19000, asset: _music),
        _clip(25, _extra, 'audio', 30000, 40000, asset: _music),
      ];
      final e = open(_project(clips: clips, groups: _project()['groups']));
      final next = run(e.edit, {
        'action': 'remove_ranges',
        'ranges': [
          {'start': 10000, 'end': 12000},
          {'start': 50000, 'end': 51000},
        ],
      });
      expect(times(next, _mic), [
        [0, 10000, 0, 10000],
        [10000, 48000, 12000, 50000],
        [48000, 108000, 51000, 111000],
      ]);
      expect(times(next, _screen), times(next, _mic));
      expect(times(next, _extra), [
        [9000, 10000, 0, 1000],
        [10000, 17000, 3000, 10000],
        [28000, 38000, 0, 10000],
      ]);
      expect(
        [for (final g in groupsOf(next)) g['name']],
        ['Take', 'Take (2)', 'Take (3)'],
      );
      expect(
        [for (final g in groupsOf(next)) (g['clipIds'] as List).length],
        [3, 3, 3],
      );
    });

    test('keep_only_ranges, split, images and slivers', () {
      final e = open(
        _project(
          clips: [
            _clip(21, _screen, 'screen', 0, 5000),
            _clip(24, _screen, 'video', 5000, 10000, asset: _still),
            _clip(23, _mic, 'audio', 0, 4040),
          ],
        ),
      );
      final kept = run(e.edit, {
        'action': 'keep_only_ranges',
        'ranges': [
          {'start': 4000, 'end': 6000},
          {'start': 9000, 'end': 10000},
        ],
      });
      expect(times(kept, _screen), [
        [0, 1000, 4000, 5000],
        [1000, 2000, 0, 1000],
        [2000, 3000, 4000, 5000],
      ]);
      // Only 40 ms of the microphone were left.
      expect(times(kept, _mic), isEmpty);

      final split = run(e.edit, {
        'action': 'split_at_timestamp',
        'timestampMs': 4000,
      });
      expect(times(split, _screen).take(2), [
        [0, 4000, 0, 4000],
        [4000, 5000, 4000, 5000],
      ]);
      // Too close to its end, so it stays whole.
      expect(times(split, _mic), [
        [0, 4040, 0, 4040],
      ]);
      expect(editDuration(split), 10000);
    });

    test('a locked track in the way is named, one before the cut is not', () {
      final project = _project(
        clips: [
          _clip(23, _mic, 'audio', 0, 9000),
          _clip(24, _extra, 'audio', 0, 3000, asset: _music),
        ],
      );
      (project['tracks'] as List).last['locked'] = true;
      final e = open(project);
      expect(
        () => run(e.edit, {'action': 'trim_start', 'durationMs': 1650}),
        refuses('Track "Music" is locked'),
      );
      expect(
        editDuration(
          run(e.edit, {'action': 'remove_range', 'start': 4000, 'end': 5000}),
        ),
        8000,
      );
    });

    test('original time maps through the recording, or says why not', () {
      final e = open(
        _project(
          clips: [
            _clip(23, _mic, 'audio', 0, 5000, source: 2000),
            _clip(24, _extra, 'audio', 0, 5000, asset: _music),
          ],
        ),
      );
      final next = run(e.edit, {
        'action': 'remove_range',
        'start': 3000,
        'end': 4000,
        'timelineMode': 'original',
      });
      expect(times(next, _mic), [
        [0, 1000, 2000, 3000],
        [1000, 4000, 4000, 7000],
      ]);
      expect(
        () => run(e.edit, {
          'action': 'split_at_timestamp',
          'timestampMs': 100,
          'timelineMode': 'original',
        }),
        refuses('not on the timeline'),
      );

      final several = open(
        _project(
          assets: [
            _asset(_music, 'audio', 20000, origin: 'imported'),
            _asset(_id(6), 'audio', 20000, origin: 'imported'),
          ],
          clips: [
            _clip(23, _mic, 'audio', 0, 5000, asset: _id(6)),
            _clip(24, _extra, 'audio', 0, 5000, asset: _music),
          ],
        ),
      );
      final command = {
        'action': 'remove_range',
        'start': 0,
        'end': 1000,
        'timelineMode': 'original',
      };
      expect(() => run(several.edit, command), refuses('Pass assetId'));
      expect(
        editDuration(run(several.edit, {...command, 'assetId': _music})),
        4000,
      );
    });

    test('markers use timeline time and move with a cut', () {
      final e = open();
      var state = run(e.edit, {'action': 'add_marker', 'timestampMs': 500});
      state = run(state, {
        'action': 'add_marker',
        'timestampMs': 5000,
        'label': 'Later',
      });
      state = run(state, {'action': 'trim_start', 'durationMs': 1650});
      expect(state['markers'], hasLength(1));
      expect(state['markers'].single['sourceMs'], 3350);
      e.markAt(700);
      expect(e.markerMs(e.edit['markers'].single), 700);
    });

    test('commands that only fit source ranges are refused', () {
      final e = open();
      for (final command in [
        {'action': 'reset_timeline_edits'},
        {'action': 'restore_removed_range', 'start': 0, 'end': 10},
      ]) {
        expect(() => run(e.edit, command), refuses('undo'));
      }
      expect(
        () => run(e.edit, {'action': 'trim_end', 'durationMs': 111000}),
        refuses('complete recording'),
      );
    });
  });

  group('silence on clips', () {
    test('analyzes the microphone, previews and accepts in one step', () async {
      final e = open();
      api.quiet = [_silence(0, 1650), _silence(20000, 23000)];
      final job = e.analyze({'minimum': 1000});
      await pumpEventQueue();
      expect(job.state, 'completed', reason: job.error);
      expect(api.audio.single.assetId, _take);
      expect(api.audio.single.spans.single.end, 111000);
      expect(job.result!['assetId'], _take);
      expect(e.jobById(job.id), job);

      final p = e.proposal!;
      expect(p.cuts, [
        [0, 1650],
        [20000, 23000],
      ]);
      expect(p.json['rangesTimebase'], 'edited milliseconds');
      expect(p.json['cuts'][1]['source'], [
        [20000, 23000],
      ]);

      final before = jsonEncode(e.edit);
      await e.preview(p);
      expect(e.duration, 106350);
      expect(e.clips.length, 6);
      expect(editDuration(jsonDecode(api.previews.last!)), 106350);
      expect(jsonEncode(e.edit), before);
      await e.preview(null);
      expect(e.duration, 111000);
      expect(api.edits, isEmpty);

      await e.accept(p);
      expect(e.duration, 106350);
      expect(e.history.undoStack, hasLength(1));
      e.undo(false);
      expect(jsonEncode(e.edit), before);
    });

    test('maps every use of the asset and stops at clip edges', () async {
      final e = open(
        _project(
          clips: [
            _clip(23, _mic, 'audio', 0, 4000, source: 1000),
            _clip(24, _mic, 'audio', 6000, 12000, source: 3000),
            _clip(25, _extra, 'audio', 0, 12000, asset: _music),
          ],
        ),
      );
      api.quiet = [_silence(2000, 4000), _silence(8500, 9000)];
      final job = e.analyze({});
      await pumpEventQueue();
      expect(job.state, 'completed', reason: job.error);
      expect(
        [for (final s in api.audio.single.spans) (s.start, s.end)],
        [(1000, 9000)],
      );
      expect(
        [for (final r in job.result!['sections']) r['editedCut']],
        [
          [1000, 3000],
          [6000, 7000],
          [11500, 12000],
        ],
      );
      expect(job.result!['otherAudibleAssets'], [_music]);

      final other = e.analyze({'assetId': _music, 'start': 0, 'end': 5000});
      await pumpEventQueue();
      expect(other.result!['assetId'], _music);
      expect(api.audio.last.assetId, _music);
      expect(api.audio.last.spans.single.end, 5000);
      expect(() => e.analyze({'assetId': _still}), refuses('not heard'));
    });

    test('a cut through a locked track is refused and changes nothing', () async {
      final project = _project();
      (project['tracks'] as List).first['locked'] = true;
      final e = open(project);
      api.quiet = [_silence(5000, 8000)];
      e.analyze({});
      await pumpEventQueue();
      await expectLater(e.accept(e.proposal!), refuses('Track "Camera"'));
      expect(e.duration, 111000);
      expect(e.history.undoStack, isEmpty);
    });
  });

  group('analysis queue', () {
    test('runs in order, one at a time, and can cancel a waiting job', () async {
      final e = open();
      api.gate = Completer();
      final first = e.analyzeSpeech({'start': 0, 'end': 1000});
      final second = e.analyzeSpeech({'start': 1000, 'end': 2000});
      final third = e.analyze({});
      expect([first.state, second.state, third.state], [
        'running',
        'queued',
        'queued',
      ]);
      expect(e.speechOperation, first);
      expect(e.cancelJob(second.id), isTrue);
      expect(e.cancelJob(second.id), isFalse);
      expect(api.cancelled, isEmpty);
      api.gate!.complete();
      api.gate = null;
      await pumpEventQueue();
      expect([first.state, second.state, third.state], [
        'completed',
        'cancelled',
        'completed',
      ]);
      expect(api.speech, hasLength(1));
      expect(e.operation, third);
      expect(e.jobById(second.id)!.status['state'], 'cancelled');
    });

    test('the next job waits until a cancelled one has really stopped', () async {
      final e = open();
      api.gate = Completer();
      final first = e.analyzeSpeech({'start': 0, 'end': 1000});
      final second = e.analyzeSpeech({'start': 1000, 'end': 2000});
      e.cancelJob(first.id);
      await pumpEventQueue();
      expect([first.state, second.state], ['cancelled', 'queued']);
      expect(api.speech, hasLength(1));
      api.gate!.complete();
      api.gate = null;
      await pumpEventQueue();
      expect([first.state, second.state], ['cancelled', 'completed']);
      expect(api.speech, hasLength(2));
    });

    test('a waiting silence job leaves a preview alone', () async {
      final e = open();
      api.quiet = [_silence(2000, 5000)];
      e.analyze({});
      await pumpEventQueue();
      final shown = e.proposal!;
      api.gate = Completer();
      e.analyzeSpeech({});
      final waiting = e.analyze({});
      await e.preview(shown);
      api.gate!.complete();
      api.gate = null;
      await pumpEventQueue();
      expect(waiting.state, 'failed');
      expect(e.proposal, shown);
      expect(e.previewEdit, shown);
    });

    test('validates at once, limits what waits and keeps 50 results', () async {
      final e = open();
      expect(() => e.analyzeSpeech({'end': 111001}), refuses('Invalid'));
      api.gate = Completer();
      final jobs = [
        for (var i = 0; i <= maxQueuedJobs; i++) e.analyzeSpeech({}),
      ];
      expect(() => e.analyze({}), refuses('already waiting'));
      api.gate!.complete();
      api.gate = null;
      await pumpEventQueue();
      expect(jobs.every((j) => j.state == 'completed'), isTrue);
      for (var i = 0; i < 40; i++) {
        jobs.add(e.analyzeSpeech({'start': i, 'end': i + 500}));
        await pumpEventQueue();
      }
      expect(e.jobById(jobs.first.id), isNull);
      expect(jobs.where((j) => e.jobById(j.id) != null), hasLength(50));
    });

    test('after an edit speech reads the new timeline, silence fails', () async {
      final e = open();
      api.gate = Completer();
      e.analyzeSpeech({'start': 0, 'end': 1000});
      final speech = e.analyzeSpeech({});
      final silence = e.analyze({});
      e.change(
        (s) => runEdit(
          s,
          {'action': 'trim_start', 'durationMs': 1650},
          0,
          const {},
        ),
      );
      api.gate!.complete();
      api.gate = null;
      await pumpEventQueue();
      expect(speech.state, 'completed', reason: speech.error);
      expect(api.speech.last.spans.single.start, 1650);
      expect(speech.result!['revision'], e.revision);
      expect(silence.state, 'failed');
      expect(silence.error, contains('Timeline changed'));
      expect(api.audio, isEmpty);
    });

    test('closing the project cancels everything', () {
      api = _Api()..gate = Completer();
      final e = EditorController(api, _project());
      final jobs = [e.analyzeSpeech({}), e.analyze({})];
      e.dispose();
      expect(jobs.map((j) => j.state), everyElement('cancelled'));
      expect(api.cancelled, [jobs.first.id]);
      expect(api.audio, isEmpty);
    });
  });

  group('speech on clips', () {
    test('times follow a trim and every use of the asset', () async {
      final e = open();
      e.change(
        (s) => runEdit(
          s,
          {'action': 'trim_start', 'durationMs': 1650},
          0,
          const {},
        ),
      );
      final rows = e.mapSpeech([
        _said(200, 900, 'cut'),
        _said(1000, 3000, 'half'),
        _said(5000, 6000, 'kept'),
      ]);
      expect(
        [for (final r in rows) (r['text'], r['editedStartMs'], r['editedEndMs'])],
        [('half', 0, 1350), ('kept', 3350, 4350), ('cut', null, null)],
      );
      expect(rows.last['inEditedTimeline'], isFalse);
      expect(e.editedAtSource(5000), 3350);
      expect(e.editedAtSource(100), isNull);
      expect(e.editedTimeline.ranges, [
        [0, 109350],
      ]);

      final twice = open(
        _project(
          clips: [
            _clip(23, _mic, 'audio', 0, 4000),
            _clip(24, _mic, 'audio', 9000, 13000),
          ],
        ),
      );
      expect(
        [
          for (final r in twice.mapSpeech([_said(1000, 2000, 'again')]))
            r['editedStartMs'],
        ],
        [1000, 10000],
      );
    });

    test('a second pass replaces its range and keeps the rest', () async {
      final e = open(
        _project(
          clips: [
            _clip(23, _mic, 'audio', 0, 30000),
            _clip(24, _extra, 'audio', 0, 20000, asset: _music),
          ],
        ),
      );
      api.heard = [
        _said(1000, 2000, 'one'),
        _said(11000, 12000, 'two'),
        _said(25000, 26000, 'three'),
      ];
      final job = e.analyzeSpeech({});
      await pumpEventQueue();
      expect(job.result!['requestedMs'], 30000);
      expect(job.result!['coveredMs'], 3000);
      expect(job.result!['reason'], isNull);
      expect(e.cachedTranscript!['partial'], isFalse);

      api.heard = [_said(11100, 12000, 'two again')];
      e.analyzeSpeech({'start': 10000, 'end': 20000});
      await pumpEventQueue();
      List<String> words({String? of}) => [
        for (final s in e.cachedSpeechSegments(assetId: of)) s.text,
      ];
      expect(words(), ['one', 'two again', 'three']);
      expect(e.cachedTranscript!['partial'], isFalse);

      api.heard = [_said(1000, 2000, 'sung')];
      e.analyzeSpeech({'assetId': _music});
      await pumpEventQueue();
      expect(words(of: _take), ['one', 'two again', 'three']);
      expect(words(of: _music), ['sung']);
      expect(
        {for (final r in e.mapSpeech(e.cachedSpeechSegments())) r['assetId']},
        {_take, _music},
      );

      api.speechAvailable = false;
      final denied = e.analyzeSpeech({});
      await pumpEventQueue();
      expect(denied.result!['reason'], 'Not allowed');
      expect(words(), hasLength(4));
    });
  });

  group('inspection of clips', () {
    test('frames tell the asset and source time, or null in a gap', () async {
      final e = open(
        _project(
          clips: [
            _clip(21, _screen, 'screen', 0, 5000, source: 1650),
            _clip(24, _screen, 'video', 7000, 9000, asset: _still),
          ],
        ),
      );
      final frames = (await Inspection(e, e.edit, {}).images([
        500,
        6000,
        7100,
      ]))['frames'];
      expect([for (final f in frames) f['sourceMs']], [2150, null, 100]);
      expect([for (final f in frames) f['assetId']], [_take, null, _still]);
      expect(e.sourceAtEdited(500), (assetId: _take, sourceMs: 2150));
      expect(e.sourceAtEdited(6000), isNull);

      // One source shows only its own clips, at the same timeline time.
      await Inspection(e, e.edit, {'source': 'screen'}).images([500]);
      final (state, source, times, _, _) = api.samples.last;
      expect((source, times.single), ('composite', 500));
      expect(
        [for (final c in clipsOf(state)) c['layerOverride']['visible']],
        [true, false],
      );
      await expectLater(
        Inspection(e, e.edit, {'source': 'webcam'}).images([500]),
        refuses('No webcam clip'),
      );
    });

    testWidgets('a contact sheet fits the size asked for', (tester) async {
      await tester.runAsync(() async {
        final e = open();
        api.pixel = await _png();
        final normal = await Inspection(e, e.edit, {}).sheet();
        expect((normal['width'], normal['height']), (960, 606));
        final sheet = await Inspection(e, e.edit, {
          'columns': 4,
          'rows': 3,
          'maximumWidth': 1280,
        }).sheet();
        expect((sheet['width'], sheet['height']), (1280, 606));
        expect((sheet['cellWidth'], sheet['cellHeight']), (320, 180));
        final low = await Inspection(e, e.edit, {
          'maximumWidth': 1280,
          'maximumHeight': 400,
        }).sheet();
        expect(low['height'], lessThanOrEqualTo(400));
        expect(low['width'], lessThanOrEqualTo(1280));
        await expectLater(
          Inspection(e, e.edit, {'columns': 8, 'maximumWidth': 100}).sheet(),
          refuses('too small'),
        );
      });
    });

    testWidgets('the waveform works without a project length', (tester) async {
      await tester.runAsync(() async {
        final e = open(
          _project(clips: [_clip(23, _mic, 'audio', 0, 4000)])
            ..remove('duration'),
        );
        final wave = await Inspection(
          e,
          e.edit,
          {},
        ).graph('get_waveform_image');
        expect(wave['tracks'], ['A1 Sound']);
        final all = await Inspection(
          e,
          e.edit,
          {},
        ).graph('get_timeline_screenshot');
        expect(all['tracks'], ['A1 Sound']);

        final silent = open(
          _project(clips: [_clip(24, _screen, 'video', 0, 4000, asset: _still)]),
        );
        await expectLater(
          Inspection(silent, silent.edit, {}).graph('get_waveform_image'),
          refuses('no sound'),
        );
      });
    });
  });

  group('export', () {
    test('ends at 1.0 and passes loudness and folder', () async {
      final e = open();
      ExportOptions? used;
      api.onExport = (options) async {
        used = options;
        expect(e.exportStatus['state'], 'saving');
        expect(e.exportStatus['progress'], 0);
        return '/tmp/a.mp4';
      };
      e.exportConfig.addAll({'targetLufs': -14, 'toExportFolder': true});
      await e.exportJob();
      expect(used!.targetLufs, -14.0);
      expect(used!.toExportFolder, isTrue);
      expect(e.exportStatus['state'], 'completed');
      expect(e.exportStatus['progress'], 1.0);
      expect(e.exportStatus['bytes'], 5);
    });

    test('keeps the reason of a failure', () async {
      final e = open();
      api.onExport = (_) async =>
          throw PlatformException(code: 'export', message: 'Disk is full.');
      await e.exportJob();
      expect(e.exportStatus['state'], 'failed');
      expect(e.exportStatus['error'], 'Disk is full.');
      expect(e.externalBusy, isFalse);
    });
  });

  group('audio assets', () {
    test('placed sound never overlaps other sound on a track', () async {
      final project = _project();
      (project['tracks'] as List).removeLast();
      final e = open(project);
      final voice = await e.createVoice('Hello');
      expect(e.assetById(voice['id'])!['kind'], 'audio');
      expect(e.history.undoStack, isEmpty);

      final clip = e.placeAudio(voice, startMs: 5000, trackName: 'Voice');
      expect(clip['timelineEndMs'], 8000);
      expect(e.trackOf(clip)!['name'], 'Voice');
      expect(e.history.undoStack, hasLength(1));

      final next = e.placeAudio(voice, startMs: 8000, trackName: 'Voice');
      expect(next['trackId'], clip['trackId']);
      final over = e.placeAudio(voice, startMs: 6000, volume: .3);
      expect(over['trackId'], isNot(anyOf(clip['trackId'], _mic)));
      expect(over['volume'], .3);
      expect(
        validateState(
          assets: e.assets,
          tracks: e.tracks,
          clips: e.clips,
          groups: e.groups,
        ),
        isNull,
      );
      expect(
        () => e.placeAudio(voice, startMs: 6000, trackId: _mic),
        refuses('Overlapping'),
      );
      expect(
        () => e.placeAudio(e.assetById(_still)!, startMs: 0),
        refuses('no sound'),
      );
    });

    test('several files are added at once', () async {
      final e = open();
      final added = await e.importMediaAssets();
      expect(added.map((a) => a['kind']), ['audio', 'image']);
      expect(e.assets, hasLength(5));
      final id = e.addClipFromAsset(added.first, startMs: 1000)!;
      expect(e.clipById(id)!['timelineStartMs'], 1000);
      expect(e.clipById(id)!['trackId'], _extra);
    });

    test('an audio asset has no picture', () {
      final e = open();
      String? check(Json asset, {List<Json> clips = const []}) => validateState(
        assets: [asset],
        tracks: e.tracks,
        clips: clips,
        groups: const [],
      );
      final sound = _asset(_music, 'audio', 20000, origin: 'imported');
      expect(check(sound), isNull);
      expect(check({...sound, 'width': 100}), isNotNull);
      expect(
        check({...sound, 'relativeMediaPath': 'Media/Assets/a.mov'}),
        isNotNull,
      );
      expect(
        check(
          sound,
          clips: [_clip(21, _screen, 'video', 0, 1000, asset: _music)],
        ),
        contains('only use the sound'),
      );
    });
  });
}
