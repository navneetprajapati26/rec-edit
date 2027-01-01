import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/theme/desktop.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/presentation/widgets/assets_panel.dart';
import 'package:recedit/features/editor/presentation/widgets/layout_controls.dart';

void main() {
  testWidgets('A rejected script save preserves the draft for retry', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return TextButton(
              onPressed: () => showScriptAssetDialog(
                context,
                asset: {'id': 'test', 'label': 'Script'},
                onSave: (_, text) => text == 'retry' ? null : 'Save failed',
              ),
              child: const Text('Open'),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'draft');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Save failed'), findsOneWidget);
    expect(find.text('draft'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'retry');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
  test('Absolute frame steps avoid drift and retain a one-frame cut', () {
    for (final rate in [24, 29.97, 30, 60]) {
      final grid = FrameGrid(rate);
      final frame = grid.index(900000);
      expect(grid.index(grid.time(frame)), frame);
      expect(grid.snap(grid.time(frame) + 1, 1000000), grid.time(frame));
      final t = Timeline([
        [0, 1000],
      ]);
      expect(t.remove(grid.time(1), 1000), [
        [0, grid.time(1)],
      ]);
    }
  });
  test('Cuts operate on the edited timeline across previous seams', () {
    final first = Timeline([
      [0, 10000],
    ]).remove(2000, 4000);
    final second = Timeline(first).remove(1000, 4000);
    expect(second, [
      [0, 1000],
      [6000, 10000],
    ]);
    final t = Timeline(second);
    expect(t.duration, 5000);
    expect(t.sourceAt(1000), 6000);
    expect(t.editedAt(6000), 1000);
    expect(t.editedAt(5000), isNull);
    expect(t.remove(0, 5000), second);
    expect(t.remove(250, 250), second);
    expect(t.remove(400, 100), second);
    expect(t.split(2500), [
      [0, 1000],
      [6000, 7500],
      [7500, 10000],
    ]);
    expect(t.slice(500, 1500), [
      [500, 1000],
      [6000, 6500],
    ]);
  });
  test('Preset snapshots preserve cuts and audio and group drags', () {
    final model = EditHistory({
      'ranges': [
        [50, 200],
      ],
      'volume': .4,
      'layout': builtins()[tutorial],
    });
    final template = builtins()['Circular Webcam Overlay']!;
    model.applyPreset(template);
    template['color'] = 'FFFFFF';
    expect(model.value['layout']['color'], '0D1721');
    model.begin();
    for (var i = 0; i < 150; i++) {
      model.change((edit) => edit['layout']['camera']['x'] = i);
    }
    model.end();
    expect(model.undoStack.length, 2);
    model.undo();
    expect(model.value['layout']['camera']['x'], 1590);
    model.redo();
    expect(model.value['layout']['camera']['x'], 149);
    expect(model.value['ranges'], [
      [50, 200],
    ]);
    expect(model.value['volume'], .4);
    for (var i = 0; i < 100; i++) {
      model.change((edit) => edit['volume'] = i / 100);
    }
    expect(model.undoStack.length, 80);
  });
  test('Canvas scaling keeps proportional coordinates', () {
    final layout = builtins()[tutorial]!;
    resizeCanvas(layout, 3840, 2160);
    expect(layout['screen']['width'], 3264);
    expect(layout['camera']['x'], 3292);
    expect(layout['camera']['radius'], 64);
  });

  testWidgets(
    'LayoutControls tolerates missing optional layer flags like mirror',
    (tester) async {
      final layout = builtins()[tutorial]!;
      final camera = layout['camera'] as Json;
      camera.remove('mirror');
      camera.remove('fill');
      camera.remove('shape');
      camera.remove('locked');
      camera.remove('visible');
      camera.remove('radius');
      camera.remove('border');
      camera.remove('padding');
      camera.remove('borderColor');
      camera.remove('matte');

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: desktopTheme(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: LayoutControls(
                  layout: layout,
                  change: (_) {},
                  selected: 'camera',
                  select: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Mirror horizontally'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
