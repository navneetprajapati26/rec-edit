import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sr_tool/features/library/workspace.dart';
import 'package:sr_tool/features/editor/editor_screen.dart';
import 'package:sr_tool/features/editor/edit_model.dart';
import 'package:sr_tool/generated/recorder.g.dart';
import 'package:sr_tool/main.dart';

class TestProjects extends ProjectApi {
  @override
  Future<String> editorStatus() async => '{}';
  @override
  Future<List<double>> waveform(String id) async => [];
  @override
  Future<String> thumbnail(String id, int timeMs, int generation) async =>
      throw StateError('No file');
  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {}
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
        child: const FrameCastApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('FrameCast'), findsOneWidget);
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
