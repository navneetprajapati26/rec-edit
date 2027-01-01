import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/theme/desktop.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/editor/presentation/widgets/timeline_view.dart';
import 'package:recedit/generated/recorder.g.dart';

class _Api extends ProjectApi {
  @override
  Future<void> saveProject() async {}
  @override
  Future<String?> getAssetThumbnail(String p, String a, int t) async => null;
  @override
  Future<List<double>> getAssetWaveform(String p, String a) async => [];
  @override
  Future<List<double>> waveform(String id) async => [];
  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {}
  @override
  Future<String> editorStatus() async => jsonEncode({
    'position': 0,
    'playing': false,
    'saved': 0,
    'progress': 0.0,
    'saveError': '',
    'error': '',
  });
}

Json _clip(String id, int start, int end, {String track = 'v', String? group}) =>
    {
      'id': id,
      'trackId': track,
      'timelineStartMs': start,
      'timelineEndMs': end,
      'groupId': group,
    };

Map<String, int>? _starts(List<Json>? clips) => clips == null
    ? null
    : {for (final c in clips) c['id'] as String: c['timelineStartMs'] as int};

Json _asset(int n, int ms, {String kind = 'imported_video'}) => {
  'id': '22222222-2222-4222-8222-22222222200$n',
  'kind': kind,
  'label': 'Asset $n',
  'relativeMediaPath': 'Media/Assets/$n.mov',
  'mediaDurationMs': ms,
  'width': 1920,
  'height': 1080,
  'fps': 30.0,
  'audioRate': 48000.0,
  'channels': 2,
  'tracks': <String, dynamic>{},
  'createdAt': 1700000000.0,
  'origin': 'imported',
};

EditorController _open() {
  final e = EditorController(_Api(), {
    'version': 3,
    'id': '11111111-1111-4111-8111-111111111111',
    'name': 'Demo',
    'media': '',
    'duration': 0,
    'editedDuration': 0,
    'flattened': false,
    'width': 1920,
    'height': 1080,
    'fps': 30,
    'audioRate': 48000,
    'channels': 2,
    'assets': <Json>[],
    'tracks': <Json>[],
    'clips': <Json>[],
    'groups': <Json>[],
    'edit': {
      'ranges': <dynamic>[],
      'layout': builtins()[tutorial]!,
      'volume': 1.0,
      'muted': false,
    },
  });
  addTearDown(e.dispose);
  return e;
}

Future<void> _show(WidgetTester tester, EditorController e) async {
  tester.view
    ..physicalSize = const Size(1000, 420)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: desktopTheme(Brightness.light),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: e,
          builder: (_, _) => TimelineView(e),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('moveClipsPast', () {
    final row = [
      _clip('a', 0, 4000),
      _clip('b', 4000, 10000),
      _clip('c', 10000, 12000),
    ];

    test('a free place moves only the clip, also past the end', () {
      expect(_starts(moveClipsPast(row, {'c'}, 9000)), {
        'a': 0,
        'b': 4000,
        'c': 19000,
      });
      expect(_starts(moveClipsPast(row, {'a'}, 13500)), {
        'a': 13500,
        'b': 4000,
        'c': 10000,
      });
    });

    test('clips change sides once the middle is passed', () {
      // The end of a (6900) is not yet past the middle of b (7000).
      expect(_starts(moveClipsPast(row, {'a'}, 2900)), {
        'a': 2900,
        'b': 6900,
        'c': 12900,
      });
      // Past it, b takes the free place, and a waits until b fits.
      expect(_starts(moveClipsPast(row, {'a'}, 3100)), {
        'a': 6000,
        'b': 0,
        'c': 10000,
      });
    });

    test('works to the left, and never goes below zero', () {
      expect(_starts(moveClipsPast(row, {'c'}, -10000)), {
        'a': 2000,
        'b': 6000,
        'c': 0,
      });
      expect(_starts(moveClipsPast(row, {'c'}, -99999))!['c'], 0);
    });

    test('linked clips shift together on every track', () {
      final clips = [
        _clip('a', 0, 4000),
        _clip('screen', 4000, 8000, group: 'g'),
        _clip('mic', 4000, 8000, track: 's', group: 'g'),
        _clip('music', 8000, 9000, track: 's'),
      ];
      expect(_starts(moveClipsPast(clips, {'a'}, 1000)), {
        'a': 1000,
        'screen': 5000,
        'mic': 5000,
        'music': 9000,
      });
    });

    test('a locked track holds what is on it, but can be passed', () {
      final clips = [
        _clip('a', 0, 4000),
        _clip('screen', 4000, 8000, group: 'g'),
        _clip('mic', 4000, 8000, track: 's', group: 'g'),
      ];
      List<Json>? move(int by) =>
          moveClipsPast(clips, {'a'}, by, lockedTrackIds: {'s'});
      expect(move(1000), isNull);
      expect(_starts(move(8000)), {'a': 8000, 'screen': 4000, 'mic': 4000});
    });

    test('never overlaps, for any distance', () {
      final clips = [
        for (var i = 0; i < 8; i++) ...[
          _clip('v$i', i * 3000, i * 3000 + 2000 + i * 100, group: 'g$i'),
          _clip('a$i', i * 3000, i * 3000 + 1500, track: 's', group: 'g$i'),
        ],
      ];
      for (var by = -12000; by < 20000; by += 137) {
        final placed = moveClipsPast(clips, {'v3', 'a3'}, by);
        expect(placed, isNotNull, reason: '$by');
        expect(hasSameTrackOverlap(placed!), isFalse, reason: '$by');
        final at = _starts(placed)!;
        for (var i = 0; i < 8; i++) {
          expect(at['v$i'], at['a$i'], reason: '$by');
        }
      }
    });
  });

  Finder pill(Json clip) => find.byKey(ValueKey('v2clip-${clip['id']}'));

  testWidgets('dragging past the end follows the pointer and extends', (
    tester,
  ) async {
    final e = _open();
    e.addClipFromAsset(_asset(1, 20000), startMs: 0);
    e.clearClipSelection();
    await _show(tester, e);
    final steps = e.history.undoStack.length;
    final clip = pill(e.clips.single);
    final before = tester.getRect(clip);

    final drag = await tester.startGesture(before.center);
    await drag.moveBy(const Offset(40, 0)); // Starts the drag.
    await tester.pump();
    final from = tester.getRect(clip).left;
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(15, 0));
      await tester.pump();
    }
    expect(tester.getRect(clip).left - from, closeTo(150, 1));
    expect(tester.getRect(clip).width, closeTo(before.width, 1));
    expect(find.byKey(const ValueKey('clip-drag-time')), findsOneWidget);
    final held = tester.getRect(clip);
    await drag.up();
    await tester.pumpAndSettle();

    final start = e.clips.single['timelineStartMs'] as int;
    expect(start, greaterThan(3000));
    expect(e.duration, start + 20000);
    // It stays where it was dropped.
    expect(tester.getRect(clip).left, closeTo(held.left, 1));
    expect(tester.getRect(clip).width, closeTo(before.width, 1));
    expect(e.history.undoStack.length, steps + 1);
    e.undo(false);
    expect(e.clips.single['timelineStartMs'], 0);
    await tester.pumpAndSettle();
  });

  testWidgets('holding at the edge scrolls on and keeps extending', (
    tester,
  ) async {
    final e = _open();
    e.addClipFromAsset(_asset(1, 20000), startMs: 0);
    await _show(tester, e);
    final drag = await tester.startGesture(
      tester.getCenter(pill(e.clips.single)),
    );
    await drag.moveBy(const Offset(40, 0));
    await drag.moveTo(const Offset(980, 100));
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect(e.duration, greaterThan(45000));
  });

  testWidgets('a passed clip slides to the other side', (tester) async {
    final e = _open();
    e.addClipFromAsset(_asset(1, 5000), startMs: 0);
    e.addClipFromAsset(
      _asset(2, 5000),
      startMs: 5000,
      trackId: e.clips.first['trackId'] as String,
    );
    e.clearClipSelection();
    await _show(tester, e);
    Json at(int n) =>
        e.clips.firstWhere((c) => '${c['assetId']}'.endsWith('$n'));
    expect(at(1)['trackId'], at(2)['trackId']);
    final second = pill(at(2));
    final home = tester.getRect(second).left;
    final target = tester.getRect(pill(at(1))).left;

    final drag = await tester.startGesture(tester.getCenter(pill(at(1))));
    await drag.moveBy(const Offset(40, 0));
    await drag.moveBy(const Offset(260, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    // Halfway there, not jumped.
    final half = tester.getRect(second).left;
    expect(half, lessThan(home));
    expect(half, greaterThan(target));
    await tester.pumpAndSettle();
    expect(tester.getRect(second).left, closeTo(target, 1));
    expect(at(2)['timelineStartMs'], 5000); // Only shown until the drop.
    await drag.up();
    await tester.pumpAndSettle();
    expect(at(2)['timelineStartMs'], 0);
    expect(at(1)['timelineStartMs'], 5000);
    e.undo(false);
    expect(at(1)['timelineStartMs'], 0);
    await tester.pumpAndSettle();
  });

  testWidgets('trimming the last clip keeps the edge under the pointer', (
    tester,
  ) async {
    final e = _open();
    e.addClipFromAsset(_asset(1, 20000), startMs: 0);
    await _show(tester, e);
    final clip = pill(e.clips.single);
    final box = tester.getRect(clip);
    final drag = await tester.startGesture(
      Offset(box.right - 4, box.center.dy),
    );
    await drag.moveBy(const Offset(-40, 0));
    await tester.pump();
    final from = tester.getRect(clip).right;
    await drag.moveBy(const Offset(-200, 0));
    await tester.pump();
    expect(tester.getRect(clip).right - from, closeTo(-200, 1));
    await drag.up();
    await tester.pumpAndSettle();
    expect(e.duration, lessThan(16000));
  });

  testWidgets('an undo during a drag drops the move', (tester) async {
    final e = _open();
    e.addClipFromAsset(_asset(1, 20000), startMs: 0);
    e.moveClip(e.clips.single['id'] as String, 2000);
    await _show(tester, e);
    final drag = await tester.startGesture(
      tester.getCenter(pill(e.clips.single)),
    );
    await drag.moveBy(const Offset(40, 0));
    await drag.moveBy(const Offset(100, 0));
    await tester.pump();
    e.undo(false);
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(e.clips.single['timelineStartMs'], 0);
  });
}
