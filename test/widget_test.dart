import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/library/workspace.dart';
import 'package:recedit/features/editor/editor_screen.dart';
import 'package:recedit/features/editor/edit_model.dart';
import 'package:recedit/generated/recorder.g.dart';
import 'package:recedit/main.dart';

class TestProjects extends ProjectApi {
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
  Future<String> editorStatus() async => '{}';
  @override
  Future<List<double>> waveform(String id) async => [];
  @override
  Future<String> thumbnail(String id, int timeMs, int generation) async =>
      throw StateError('No file');
  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {}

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
}

void main() {
  testWidgets('Library opens by default and links to studio', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workspaceProvider.overrideWith((_) => Workspace(TestProjects())),
        ],
        child: const RECeditApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.bySemanticsLabel('RECedit'), findsOneWidget);
    expect(find.text('RECedit'), findsNothing);
    expect(find.text('All Recordings'), findsWidgets);
    await tester.tap(find.text('New Recording'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Layout & presets'), findsOneWidget);
    expect(find.textContaining('Choose sources'), findsOneWidget);
  });

  testWidgets('Layered project renders, can split, undo and change ratio', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = TestProjects();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [workspaceProvider.overrideWith((ref) => Workspace(api))],
        child: MaterialApp(
          home: EditorScreen({
            'texture': 1,
            'project': {
              'id': 'one',
              'name': 'Test tutorial',
              'flattened': false,
              'channels': 2,
              'duration': 6000,
              'fps': 30,
              'edit': {
                'ranges': [
                  [0, 6000],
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
    await tester.pump();
    await tester.tap(find.text('9:16'));
    await tester.pump();
    await tester.tap(find.byTooltip('Undo (⌘Z)'));
    await tester.pump();
    await tester.tap(find.byTooltip('Forward 5 seconds'));
    await tester.pump();
    await tester.tap(find.byTooltip('Split at playhead (⌘B)'));
    await tester.pump();
    await tester.tap(find.byTooltip('Zoom to frames'));
    await tester.pump();
    await tester.pump();
    expect(find.text('1×'), findsNothing);
    await tester.tap(find.byTooltip('Clear selection'));
    await tester.pump();
    await tester.tap(find.byTooltip('Mark in (I)'));
    await tester.tap(find.byTooltip('Next frame'));
    await tester.pump();
    await tester.tap(find.byTooltip('Mark out (O)'));
    await tester.pump();
    expect(find.textContaining('05.000 – 00:00:05.033'), findsOneWidget);
    await tester.tap(find.byTooltip('Keep selected range'));
    await tester.pump();
    await tester.tap(find.byTooltip('Undo (⌘Z)'));
    await tester.pump();
    await tester.tap(find.text('Camera'));
    await tester.pump();
    expect(find.text('Lock aspect ratio'), findsOneWidget);
    for (final size in [const Size(940, 640), const Size(1440, 900)]) {
      tester.view.physicalSize = size;
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
