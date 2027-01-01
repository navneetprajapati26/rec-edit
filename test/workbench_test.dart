import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/editor/application/inspection.dart';
import 'package:recedit/features/editor/domain/commands.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/editor/presentation/widgets/layout_controls.dart';
import 'package:recedit/features/mcp/application/integration.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'workspace_helpers.dart';

class _Store extends ProjectApi {
  bool fail = false;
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
  Future<void> setPreferences(String json) async {}
  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {
    if (fail) throw StateError('Unavailable');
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
  Future<String> editorStatus() async => '{}';
  @override
  Future<List<double>> waveform(String id) async => [.1, .3, .8];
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
    final r = ui.PictureRecorder();
    Canvas(r).drawColor(Colors.blue, BlendMode.src);
    final picture = r.endRecording();
    final image = await picture.toImage(40, 24);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    return [
      for (final t in times)
        FrameSample(
          image: data!.buffer.asUint8List(),
          width: 40,
          height: 24,
          actualMs: t,
          change: .004,
        ),
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Panel persistence, safe dimensions and coordinate units', () {
    final v = Workbench()
      ..left = 260
      ..height = 196
      ..browser = false;
    expect((Workbench()..restore(v.json)).json, v.json);
    final layout = builtins()[tutorial]!;
    patchLayout(layout, {
      'webcam': {
        'unit': 'percent',
        'width': 25,
        'alignment': 'bottomRight',
        'margin': 24,
        'shape': 'circle',
      },
    });
    expect(layout['camera']['width'], 480);
    expect(layout['camera']['y'], 576);
    expect(
      () => patchLayout(layout, {
        'screen': {
          'crop': [.5, 0, .6, 0],
        },
      }),
      throwsFormatException,
    );
    expect(
      editedCuts(
        Timeline([
          [0, 1000],
          [3000, 5000],
        ]),
        [
          [700, 3500],
        ],
        true,
        5000,
      ),
      [
        [700, 1000],
        [1000, 1500],
      ],
    );
  });
  testWidgets('Drag a layer and a corner at fitted scale', (tester) async {
    final l = builtins()[tutorial]!;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 640,
            height: 360,
            child: StatefulBuilder(
              builder: (_, setState) => LayerCanvas(
                layout: l,
                selected: 'camera',
                editable: true,
                select: (_) {},
                change: (f) => setState(() => f(l)),
                begin: () {},
                end: () {},
                child: const ColoredBox(color: Colors.black),
              ),
            ),
          ),
        ),
      ),
    );
    final box = tester.getRect(find.byType(LayerCanvas));
    await tester.dragFrom(
      box.bottomRight - const Offset(48, 48),
      const Offset(-90, -60),
    );
    await tester.pump();
    expect(l['camera']['x'], lessThan(1646));
    final f = l['camera'];
    final handle =
        box.topLeft +
        Offset((f['x'] + f['width']) / 3 - 4, (f['y'] + f['height']) / 3 - 4);
    await tester.dragFrom(handle, const Offset(-40, -40));
    await tester.pump();
    expect(l['camera']['width'], lessThan(262));
  });
  test('Plans, snapshots, image rendering, permission checks and revision conflicts', () async {
    final store = _Store();
    final m = workspaceContainer(store).read(mcpProvider.notifier).service;
    m.notifier.state = m.access.copyWith(automatic: true);
    final e = EditorController(store, {
      'id': 'p',
      'name': 'Demo',
      'duration': 10000,
      'channels': 1,
      'fps': 30,
      'flattened': false,
      'edit': {
        'layout': builtins()[tutorial],
        'ranges': [
          [0, 10000],
        ],
        'volume': 1.0,
        'muted': false,
      },
    });
    addTearDown(e.dispose);
    m.editor = e;
    Future<Json> call(String n, [Json? args]) =>
        m.invoke('test', n, {'projectId': 'p', ...?args});
    m.notifier.state = m.access.copyWith(ask: {});
    await expectLater(
      call('get_video_frame', {'timestampMs': 0}),
      throwsFormatException,
    );
    m.notifier.state = m.access.copyWith(allowed: {...m.access.allowed, 4, 6, 7, 8, 9, 10, 11, 13, 14, 17});
    final snap = await call('create_project_snapshot', {'name': 'Start'});
    final plan = await call('execute_edit_plan', {
      'commands': [
        {'action': 'trim_start', 'durationMs': 1000},
        {'action': 'trim_end', 'durationMs': 500},
        {
          'action': 'update_layout',
          'changes': {
            'webcam': {
              'scale': 1.25,
              'shape': 'circle',
              'alignment': 'bottomRight',
              'margin': 24,
              'borderWidth': 4,
              'borderColor': '#ffffff',
            },
          },
        },
      ],
    });
    expect(e.duration, 10000);
    expect(plan['afterMs'], 8500);
    await call('apply_edit_plan', {'proposalId': plan['proposalId']});
    expect(e.duration, 8500);
    expect(e.history.undoStack.length, 1);
    expect(e.layout['camera']['border'], 4);
    await expectLater(
      call('apply_edit_plan', {'proposalId': plan['proposalId']}),
      throwsFormatException,
    );
    await call('restore_project_snapshot', {
      'snapshotId': snap['id'],
      'previewOnly': false,
    });
    expect(e.duration, 10000);
    expect((await call('get_export_estimate'))['widthPx'], 1920);
    await expectLater(
      call('execute_edit_plan', {
        'commands': [
          {'action': 'trim_end', 'durationMs': 500},
          {'action': 'unknown'},
        ],
      }),
      throwsFormatException,
    );
    expect(e.duration, 10000);
    store.fail = true;
    await expectLater(
      call('trim_start', {'durationMs': 100, 'previewOnly': false}),
      throwsStateError,
    );
    expect(e.duration, 10000);
    final first = call('get_video_contact_sheet', {
      'columns': 2,
      'rows': 2,
      'imageFormat': 'png',
    });
    // A call made meanwhile waits for its turn instead of failing.
    final layout = call('get_current_layout');
    final sheet = await first;
    expect((await layout)['layout'], isNotNull);
    expect(sheet['timestamps'].length, 4);
    expect(base64Decode(sheet['_images'][0]['data']).first, 137);
    final graph = await Inspection(
      e,
      e.edit,
      {},
    ).graph('get_timeline_screenshot');
    expect(graph['tracks'].length, 3);
    expect(graph['_images'].first['mimeType'], 'image/png');
  });
}
