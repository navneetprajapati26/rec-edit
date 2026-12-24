import 'package:flutter_test/flutter_test.dart';
import 'package:sr_tool/features/editor/edit_model.dart';

void main() {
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
}
