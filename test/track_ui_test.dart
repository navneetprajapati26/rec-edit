import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/theme/desktop.dart';
import 'package:recedit/core/workspace/workspace.dart';
import 'package:recedit/features/editor/domain/commands.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/domain/track_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/editor/presentation/screens/editor_screen.dart';
import 'package:recedit/features/editor/presentation/widgets/export_dialog.dart';
import 'package:recedit/features/editor/presentation/widgets/layout_controls.dart';
import 'package:recedit/features/editor/presentation/widgets/panels.dart';
import 'package:recedit/features/editor/presentation/widgets/preset_dialog.dart';
import 'package:recedit/features/editor/presentation/widgets/timeline_view.dart';
import 'package:recedit/features/editor/presentation/widgets/track_header.dart';
import 'package:recedit/features/library/presentation/screens/settings.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'workspace_helpers.dart';

class _Api extends ProjectApi {
  ExportOptions? exported;
  @override
  Future<void> saveProject() async {}
  @override
  Future<String?> exportMovie(
    ExportOptions options,
    String suggestedName,
  ) async {
    exported = options;
    return null;
  }

  Json prefs = {};
  @override
  Future<String> preferences() async => jsonEncode(prefs);
  @override
  Future<String> storage(FolderAction action) async => '{}';
  @override
  Future<List<String>> projects() async => [];
  @override
  Future<void> setPreferences(String json) async => prefs = jsonDecode(json);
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

Json _asset(String kind, {int n = 1, int ms = 4000}) => {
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
  'origin': kind == 'imported_video' ? 'imported' : 'recorded',
};

EditorController _open() {
  final e = EditorController(_Api(), _project());
  addTearDown(e.dispose);
  return e;
}

Json _project() => {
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
};

List<Object?> _names(EditorController e) => [
  for (final t in e.tracks) t['name'],
];

String _id(EditorController e, String name) =>
    e.tracks.firstWhere((t) => t['name'] == name)['id'] as String;

Future<void> _show(
  WidgetTester tester,
  EditorController e, {
  Size size = const Size(1000, 420),
  Brightness brightness = Brightness.light,
  Widget? side,
}) async {
  tester.view
    ..physicalSize = Size(size.width, size.height + (side == null ? 0 : 60))
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: desktopTheme(brightness),
      home: Scaffold(
        body: Column(
          children: [
            ?side,
            Expanded(
              child: ListenableBuilder(
                listenable: e,
                builder: (_, _) => TimelineView(e),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder _header(EditorController e, String name) =>
    find.byKey(ValueKey('track-${_id(e, name)}'));
Finder _lane(EditorController e, String name) =>
    find.byKey(ValueKey('lane-${_id(e, name)}'));
Finder _clip(Json clip) => find.byKey(ValueKey('v2clip-${clip['id']}'));

Future<void> _menu(WidgetTester tester, String track, String item) async {
  await tester.tap(find.byTooltip('Options for $track'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(item));
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    // The square test font is wider than the app's and overflows other panels.
    final font = File('assets/fonts/Inter.ttf').readAsBytesSync();
    await (FontLoader(
      appFont,
    )..addFont(Future.value(ByteData.sublistView(font)))).load();
  });

  /// Four tracks, front to back: Zebra, Pip, Faces, then the audio track Hum.
  EditorController custom() {
    final e = _open();
    e.addTrack('audio', name: 'Hum');
    for (final name in ['Faces', 'Pip', 'Zebra']) {
      e.addTrack('video', name: name);
    }
    return e;
  }

  testWidgets('shows any tracks by name, in order, at their own heights', (
    tester,
  ) async {
    final e = custom();
    e.updateTrack(_id(e, 'Pip'), {'height': 80});
    await _show(tester, e);
    expect(_names(e), ['Zebra', 'Pip', 'Faces', 'Hum']);
    final tops = [
      for (final name in ['Zebra', 'Pip', 'Faces', 'Hum'])
        tester.getTopLeft(_header(e, name)).dy,
    ];
    expect(tops, [...tops]..sort());
    expect(tester.getSize(_header(e, 'Pip')).height, 80);
    for (final name in _names(e)) {
      expect(
        tester.getRect(_lane(e, '$name')).top,
        tester.getRect(_header(e, '$name')).top,
      );
    }
    for (final old in ['Overlay', 'Main', 'Cam']) {
      expect(find.text(old), findsNothing);
    }
  });

  testWidgets('many tracks scroll with their headers under a fixed ruler', (
    tester,
  ) async {
    final e = _open();
    for (var i = 1; i <= 12; i++) {
      e.addTrack('video', name: 'T$i');
    }
    await _show(tester, e, size: const Size(900, 260));
    final ruler = tester.getTopLeft(find.text('0'));
    final header = tester.getTopLeft(_header(e, 'T12')).dy;
    await tester.drag(_lane(e, 'T12'), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_header(e, 'T12')).dy, lessThan(header - 50));
    expect(
      tester.getTopLeft(_header(e, 'T12')).dy,
      tester.getTopLeft(_lane(e, 'T12')).dy,
    );
    expect(tester.getTopLeft(find.text('0')), ruler);
  });

  testWidgets('only clips near the visible part are built', (tester) async {
    final e = _open();
    for (var i = 0; i < 60; i++) {
      e.addClipFromAsset(_asset('imported_video'), append: true);
    }
    await _show(tester, e);
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.byTooltip('Zoom in'));
      await tester.pumpAndSettle();
    }
    final first = e.clips.first, last = e.clips.last;
    final controller = tester
        .widget<Scrollbar>(find.byType(Scrollbar))
        .controller!;
    controller.jumpTo(0);
    await tester.pumpAndSettle();
    expect(_clip(first), findsOneWidget);
    expect(_clip(last), findsNothing);
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(_clip(first), findsNothing);
    expect(_clip(last), findsOneWidget);
  });

  testWidgets('moves a track from the menu, within its kind', (tester) async {
    final e = custom();
    await _show(tester, e);
    await _menu(tester, 'Zebra', 'Move down');
    expect(_names(e), ['Pip', 'Zebra', 'Faces', 'Hum']);
    e.undo(false);
    expect(_names(e), ['Zebra', 'Pip', 'Faces', 'Hum']);
    await tester.pump();

    await tester.tap(find.byTooltip('Options for Faces'));
    await tester.pumpAndSettle();
    final down = tester.widget<PopupMenuItem<String>>(
      find.widgetWithText(PopupMenuItem<String>, 'Move down'),
    );
    expect(down.enabled, isFalse);
  });

  testWidgets('drags a track to a new place in one undo step', (tester) async {
    final e = custom();
    await _show(tester, e);
    final steps = e.history.undoStack.length;
    final gesture = await tester.startGesture(
      tester.getCenter(find.byTooltip('Drag to reorder Zebra')),
    );
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump();
    // Below the audio track is not a place for a video track.
    await gesture.moveBy(const Offset(0, 220));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('track-insertion-line')),
      findsNWidgets(2),
    );
    expect(_names(e).first, 'Zebra');
    await gesture.up();
    await tester.pump();
    expect(_names(e), ['Pip', 'Faces', 'Zebra', 'Hum']);
    expect(e.history.undoStack.length, steps + 1);
    expect(find.byKey(const ValueKey('track-insertion-line')), findsNothing);
    e.undo(false);
    expect(_names(e), ['Zebra', 'Pip', 'Faces', 'Hum']);
  });

  testWidgets('Escape cancels a track drag', (tester) async {
    final e = custom();
    await _show(tester, e);
    final steps = e.history.undoStack.length;
    final gesture = await tester.startGesture(
      tester.getCenter(find.byTooltip('Drag to reorder Zebra')),
    );
    await gesture.moveBy(const Offset(0, 30));
    await gesture.moveBy(const Offset(0, 90));
    await tester.pump();
    expect(e.draggingTrack, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await gesture.moveBy(const Offset(0, 10));
    await gesture.up();
    await tester.pump();
    expect(_names(e), ['Zebra', 'Pip', 'Faces', 'Hum']);
    expect(e.history.undoStack.length, steps);
    expect(e.draggingTrack, isFalse);
  });

  testWidgets('dragging the lower edge sets the height once', (tester) async {
    final e = custom();
    await _show(tester, e);
    final steps = e.history.undoStack.length;
    final edge = find.byKey(ValueKey('track-resize-${_id(e, 'Pip')}'));
    final gesture = await tester.startGesture(tester.getCenter(edge));
    await gesture.moveBy(const Offset(0, 25));
    await gesture.moveBy(const Offset(0, 300));
    await tester.pump();
    expect(e.tracks[1]['height'], 56);
    await gesture.up();
    await tester.pump();
    expect(e.tracks[1]['height'], 160);
    expect(e.history.undoStack.length, steps + 1);
    e.undo(false);
    expect(e.tracks[1]['height'], 56);
  });

  testWidgets('renames in place; Escape and a blank name change nothing', (
    tester,
  ) async {
    final e = custom();
    await _show(tester, e);
    Future<void> edit() async {
      final name = find.descendant(
        of: _header(e, '${e.tracks[1]['name']}'),
        matching: find.text('${e.tracks[1]['name']}'),
      );
      await tester.tap(name);
      await tester.pump(kDoubleTapMinTime);
      await tester.tap(name);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
    }

    await edit();
    expect(e.selectedTrack!['name'], 'Pip');
    await tester.enterText(find.byType(TextField), 'Guest');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(_names(e), ['Zebra', 'Guest', 'Faces', 'Hum']);

    await edit();
    await tester.enterText(find.byType(TextField), 'Nope');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(_names(e)[1], 'Guest');

    await _menu(tester, 'Guest', 'Rename');
    await tester.enterText(find.byType(TextField), '  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(e.error, 'Track name cannot be empty.');
    expect(find.byType(TextField), findsOneWidget);
    expect(_names(e)[1], 'Guest');
  });

  testWidgets('switches, colour, duplicate and beside-actions', (tester) async {
    final e = custom();
    await _show(tester, e);
    for (final (before, after, flag) in [
      ('Hide Pip', 'Show Pip', 'hidden'),
      ('Mute Pip', 'Unmute Pip', 'muted'),
      ('Solo Pip', 'Turn solo off for Pip', 'solo'),
      ('Lock Pip', 'Unlock Pip', 'locked'),
    ]) {
      await tester.tap(find.byTooltip(before));
      await tester.pumpAndSettle();
      expect(e.tracks[1][flag], isTrue);
      await tester.tap(find.byTooltip(after));
      await tester.pumpAndSettle();
      expect(e.tracks[1][flag], isFalse);
    }
    expect(find.byTooltip('Hide Hum'), findsNothing);

    await tester.tap(find.byTooltip('Options for Pip'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Teal colour'));
    await tester.pumpAndSettle();
    expect(e.tracks[1]['color'], '14B8A6');

    await _menu(tester, 'Pip', 'Add track below');
    expect(_names(e), ['Zebra', 'Pip', 'Video', 'Faces', 'Hum']);
    expect(e.selectedTrack!['name'], 'Video');
    await _menu(tester, 'Pip', 'Duplicate track');
    expect(_names(e).take(3), ['Zebra', 'Pip 2', 'Pip']);
    await _menu(tester, 'Pip', 'Delete empty tracks');
    expect(e.tracks, isEmpty);
    expect(find.text('Choose a layout or add a track'), findsOneWidget);
  });

  testWidgets('says when no more tracks fit', (tester) async {
    final e = _open();
    for (var i = 0; i < 50; i++) {
      e.addTrack('video');
    }
    await _show(tester, e);
    await tester.tap(find.byTooltip('Add audio track'));
    expect(e.tracks, hasLength(50));
    expect(e.error, contains('Too many tracks'));
  });

  testWidgets('a locked track holds its clips', (tester) async {
    final e = _open();
    e.addClipFromAsset(_asset('imported_video'), startMs: 0);
    e.clearClipSelection();
    await _show(tester, e);
    int start() => e.clips.single['timelineStartMs'] as int;
    final handles = find.descendant(
      of: _clip(e.clips.single),
      matching: find.byWidgetPredicate(
        (w) =>
            w is MouseRegion && w.cursor == SystemMouseCursors.resizeLeftRight,
      ),
    );
    expect(handles, findsNWidgets(2));
    await tester.drag(_clip(e.clips.single), const Offset(150, 0));
    await tester.pump();
    final moved = start();
    expect(moved, greaterThan(0));

    e.updateTrack(e.tracks.single['id'] as String, {'locked': true});
    await tester.pump();
    expect(handles, findsNothing);
    final steps = e.history.undoStack.length;
    await tester.drag(_clip(e.clips.single), const Offset(150, 0));
    await tester.pump();
    expect(start(), moved);
    expect(e.history.undoStack.length, steps);
  });

  testWidgets('a group with a member on a locked track does not move', (
    tester,
  ) async {
    final e = _open();
    e.addClipFromAsset(_asset('screen_camera'), startMs: 0);
    e.updateTrack(_id(e, 'Microphone'), {'locked': true});
    await _show(tester, e);
    final screen = e.clips.firstWhere((c) => c['sourceRole'] == 'screen');
    await tester.drag(_clip(screen), const Offset(150, 0));
    await tester.pump();
    expect(e.clips.map((c) => c['timelineStartMs']).toSet(), {0});
    expect(e.error, 'Track "Microphone" is locked.');
  });

  testWidgets('deleting a track with clips asks first', (tester) async {
    final e = _open();
    e.addClipFromAsset(_asset('imported_video'), startMs: 0);
    e.addTrack('video', name: 'Spare');
    await _show(tester, e);
    await _menu(tester, 'Spare', 'Delete track');
    expect(_names(e), ['Video']);

    await _menu(tester, 'Video', 'Delete track');
    expect(find.textContaining('1 clip will be removed'), findsOneWidget);
    expect(find.textContaining('stays in Assets'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(e.clips, hasLength(1));

    await _menu(tester, 'Video', 'Delete track');
    await tester.tap(find.widgetWithText(FilledButton, 'Delete track'));
    await tester.pumpAndSettle();
    expect(e.tracks, isEmpty);
    expect(e.assets, hasLength(1));
  });

  testWidgets('an asset lands on the track and time it is dropped on', (
    tester,
  ) async {
    final e = custom();
    e.view.snap = false;
    final asset = _asset('imported_video');
    await _show(
      tester,
      e,
      side: Draggable<Json>(
        data: asset,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: const SizedBox(width: 10, height: 10),
        child: const SizedBox(width: 60, height: 60, child: Text('asset')),
      ),
    );
    Future<void> drop(String track) async {
      final lane = tester.getRect(_lane(e, track));
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('asset')),
      );
      await gesture.moveBy(const Offset(0, 30));
      await gesture.moveTo(Offset(lane.left + lane.width / 2, lane.center.dy));
      await tester.pump();
      await gesture.up();
      await tester.pump();
    }

    await drop('Faces');
    expect(e.clips.single['trackId'], _id(e, 'Faces'));
    // Halfway along the 10 s shown for a short timeline.
    expect(e.clips.single['timelineStartMs'], closeTo(5000, 30));

    // The same spot is taken now, so the next free place is used.
    final end = e.clips.single['timelineEndMs'];
    await drop('Faces');
    expect(e.clips.last['trackId'], _id(e, 'Faces'));
    expect(e.clips.last['timelineStartMs'], end);

    e.updateTrack(_id(e, 'Pip'), {'locked': true});
    await tester.pump();
    await drop('Pip');
    expect(e.error, 'Track "Pip" is locked.');
    await drop('Hum');
    expect(e.error, 'Track "Hum" does not take this asset.');
    expect(e.clips, hasLength(2));
  });

  test('Fill also changes a clip that has its own frame', () {
    final e = _open();
    e.addClipFromAsset(_asset('screen_camera'), startMs: 0);
    final id = e.clips.firstWhere((c) => c['sourceRole'] == 'screen')['id'];
    e.updateClipProps(id, (c) {
      c['fitMode'] = 'fit';
      c['layerOverride'] = {...clone(e.layout['screen']), 'fill': false};
    });
    e.updateClipProps(id, (c) => c['fitMode'] = 'fill');
    final clip = e.clips.firstWhere((c) => c['id'] == id);
    expect(clip['layerOverride']['fill'], isTrue);
  });

  test('a selected export is sent in timeline time', () async {
    final e = _open();
    e.addClipFromAsset(_asset('screen_camera'), startMs: 0);
    e.addClipFromAsset(_asset('screen_camera', n: 2), startMs: 4000);
    e.markIn = 3000;
    e.markOut = 6000;
    await e.render({
      'height': 1080,
      'fps': 30,
      'codec': 'H.264',
      'mbps': 12,
      'selected': true,
      'omitAudio': false,
      'filename': 'x',
    });
    expect(jsonDecode((e.api as _Api).exported!.rangeJson!), [
      [3000, 6000],
    ]);
  });

  group('presets', () {
    testWidgets('the empty prompt sets up a layout at once', (tester) async {
      final e = _open();
      await _show(tester, e);
      expect(find.text('Choose a layout or add a track'), findsOneWidget);
      await tester.ensureVisible(find.text(tutorial));
      await tester.tap(find.text(tutorial));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(_names(e), ['Camera', 'Screen', 'Microphone']);
      expect(matchingPreset(e.currentPreset(), builtins()), tutorial);
      e.undo(false);
      await tester.pump();
      await tester.ensureVisible(find.text('Add video track'));
      await tester.tap(find.text('Add video track'));
      await tester.pump();
      expect(_names(e), ['Video']);
      expect(find.byType(TrackHeader), findsOneWidget);
    });

    testWidgets('with clips it asks, and keeps clips and canvas', (
      tester,
    ) async {
      final e = _open();
      e.addClipFromAsset(_asset('screen_camera'), startMs: 0);
      final camera = e.clips.firstWhere((c) => c['sourceRole'] == 'camera');
      e.selectClip(camera['id'] as String);
      e.changeLayout((l) => l['camera']['x'] = 10.0);
      final reels = builtins()['Mobile Reels / Shorts (9:16)']!;
      await _show(
        tester,
        e,
        side: Builder(
          builder: (context) => TextButton(
            onPressed: () => choosePreset(context, e, 'Reels', reels),
            child: const Text('apply it'),
          ),
        ),
      );
      Future<void> ask() async {
        await tester.tap(find.text('apply it'));
        await tester.pumpAndSettle();
        expect(find.text('Apply Reels?'), findsOneWidget);
      }

      final before = clone(e.edit);
      await ask();
      final boxes = tester.widgetList<CheckboxListTile>(
        find.byType(CheckboxListTile),
      );
      expect(boxes.map((b) => b.value), [false, false]);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(e.edit, before);

      await ask();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(e.clips, before['clips']);
      expect(e.layout['width'], 1920);
      expect(e.tracks, isNot(before['tracks']));

      await ask();
      await tester.tap(find.text('Also reset frames I set on clips (1)'));
      await tester.tap(find.text('Change the canvas to 1080 × 1920'));
      await tester.pump();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(e.layout['width'], 1080);
      expect(e.clipsWithOwnFrame, 0);
      expect(e.clips, hasLength(3));
      expect(
        matchingPreset(e.currentPreset(), builtins()),
        'Mobile Reels / Shorts (9:16)',
      );

      // Same size and no clip frames: nothing left to ask about.
      await ask();
      expect(find.byType(CheckboxListTile), findsNothing);
    });

    test('a locked empty track survives a preset on an empty timeline', () {
      final e = _open();
      final id = e.addTrack('video', name: 'Titles')!;
      e.updateTrack(id, {'locked': true});
      expect(e.applyLayoutPreset(builtins()[tutorial]!), isTrue);
      expect(
        _names(e),
        containsAll(['Titles', 'Camera', 'Screen', 'Microphone']),
      );
      expect(e.tracks.firstWhere((t) => t['id'] == id)['locked'], isTrue);
    });

    test('a layout command moves the track frame before there are clips', () {
      final e = _open();
      e.applyLayoutPreset(builtins()[tutorial]!);
      final next = clone(e.edit);
      runEdit(
        next,
        {
          'action': 'update_layout',
          'changes': {
            'webcam': {'x': 100, 'y': 120},
          },
        },
        0,
        builtins(),
      );
      final camera = tracksOf(next)
          .firstWhere((t) => t['suggestedRole'] == 'camera');
      expect(camera['frame']['x'], 100);
    });

    test('a preset is recognised by its frames, not by extra tracks', () {
      final e = _open();
      e.applyLayoutPreset(builtins()['Screen Only']!);
      expect(matchingPreset(e.currentPreset(), builtins()), 'Screen Only');
      e.addTrack('video', name: 'Titles');
      expect(matchingPreset(e.currentPreset(), builtins()), 'Screen Only');
      e.changeLayout((l) => l['screen']['x'] = 40.0);
      expect(matchingPreset(e.currentPreset(), builtins()), isNull);
      expect(matchingPreset(builtins()[tutorial]!, builtins()), tutorial);
    });

    testWidgets('saved slots are listed, applied and tolerated when broken', (
      tester,
    ) async {
      final api = _Api();
      final e = custom();
      final good = clone(e.currentPreset());
      final broken = clone(builtins()[tutorial]!)
        ..['slots'] = [
          'nonsense',
          {'name': 'Ok', 'kind': 'video', 'suggestedRole': null, 'frame': null},
          {'name': 'Bad', 'kind': 'text'},
        ];
      api.prefs = {
        'presets': {
          'Mine': good,
          'Broken': broken,
          'Junk': 'text',
          'Tiny': {'width': 'x'},
          'Old': builtins()['Webcam Only'],
        },
      };
      final container = workspaceContainer(api);
      await container.read(workspaceProvider.notifier).reload();
      final workspace = container.read(workspaceProvider);
      expect(workspace.presets.keys, containsAll(['Mine', 'Broken', 'Old']));
      expect(workspace.presets.containsKey('Junk'), isFalse);
      expect(workspace.presets.containsKey('Tiny'), isFalse);
      expect(workspace.presets['Broken']!['slots'], hasLength(1));
      expect(api.prefs['presets'], contains('Junk'));
      expect(presetLayout(good).containsKey('slots'), isFalse);

      tester.view
        ..physicalSize = const Size(700, 2400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? chosen;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: desktopTheme(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    LayoutControls(
                      layout: e.effectivePreviewLayout,
                      current: e.currentPreset(),
                      change: e.changeLayout,
                      applyPreset: (name, _) => chosen = name,
                      selected: 'layout',
                      select: (_) {},
                    ),
                    const PresetsSection(),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byType(DropdownButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Broken').last);
      await tester.pumpAndSettle();
      expect(chosen, 'Broken');
    });
  });

  testWidgets('the inspector moves the track and manages frames', (
    tester,
  ) async {
    final e = _open();
    e.addClipFromAsset(_asset('screen_camera'), startMs: 0);
    final camera =
        e.clips.firstWhere((c) => c['sourceRole'] == 'camera')['id'] as String;
    e.selectClip(camera);
    e.changeLayout((l) => l['camera']['x'] = 10.0);
    await tester.pumpWidget(
      MaterialApp(
        theme: desktopTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: e,
                builder: (_, _) => ClipInspector(
                  editor: e,
                  clip: e.clipById(camera)!,
                  onCopyAiPrompt: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Camera'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Move track down'));
    await tester.tap(find.byTooltip('Move track down'));
    await tester.pumpAndSettle();
    expect(_names(e), ['Screen', 'Camera', 'Microphone']);

    await tester.ensureVisible(find.text('Apply frame to track'));
    await tester.tap(find.text('Apply frame to track'));
    await tester.pumpAndSettle();
    expect(e.tracks[1]['frame']['x'], 10);
    expect(e.clipById(camera)!['layerOverride'], isNull);
    expect(find.text('Use track frame'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('track guides are drawn but never take a tap', (tester) async {
    final e = _open();
    e.applyLayoutPreset(builtins()['Screen Only']!);
    var selected = '';
    await tester.pumpWidget(
      MaterialApp(
        theme: desktopTheme(),
        home: Scaffold(
          body: LayerCanvas(
            layout: e.canvasBoxes,
            trackFrames: e.emptyTrackFrames,
            selected: 'layout',
            select: (k) => selected = k,
            change: e.changeLayout,
            begin: () {},
            end: () {},
            editable: false,
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );
    expect(find.text('Screen'), findsOneWidget);
    await tester.tap(find.text('Screen'), warnIfMissed: false);
    expect(selected, 'layout');
  });

  for (final brightness in Brightness.values) {
    for (final width in [1200.0, 700.0, 390.0]) {
      testWidgets('fits $width px, ${brightness.name}', (tester) async {
        final semantics = tester.ensureSemantics();
        final e = _open();
        await _show(tester, e, size: Size(width, 200), brightness: brightness);
        expect(tester.takeException(), isNull);
        e.addClipFromAsset(_asset('screen_camera'), startMs: 0);
        e.renameTrack(_id(e, 'Screen'), 'A very long name for a track');
        e.updateTrack(_id(e, 'Camera'), {
          'locked': true,
          'hidden': true,
          'height': 32,
        });
        e.selectTrack(_id(e, 'Camera'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byTooltip('Unlock Camera'), findsOneWidget);
        expect(find.byTooltip('Show Camera'), findsOneWidget);
        await tester.tap(find.byTooltip('Options for Camera'));
        await tester.pumpAndSettle();
        // What does not fit in the header is in its menu.
        expect(find.text('Solo'), width < 600 ? findsOneWidget : findsNothing);
        expect(tester.takeException(), isNull);
        semantics.dispose();
      });
    }
  }

  testWidgets(
    'the editor opens an empty project and moves tracks by keyboard',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1280, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [unloadedWorkspace(_Api())],
          child: MaterialApp(
            theme: desktopTheme(),
            home: EditorScreen({'texture': -1, 'project': _project()}),
          ),
        ),
      );
      await tester.pump();
      final e = tester.widget<TimelineView>(find.byType(TimelineView)).editor;
      e.applyLayoutPreset(builtins()[tutorial]!);
      await tester.pump();
      // The layout list names the preset, and the canvas outlines its tracks.
      expect(find.text(tutorial), findsWidgets);
      expect(find.text('Camera'), findsNWidgets(3));

      Future<void> alt(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.alt);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.alt);
        await tester.pump();
      }

      await alt(LogicalKeyboardKey.arrowDown);
      expect(_names(e), ['Camera', 'Screen', 'Microphone']);
      e.selectTrack(_id(e, 'Camera'));
      await alt(LogicalKeyboardKey.arrowDown);
      expect(_names(e), ['Screen', 'Camera', 'Microphone']);
      await alt(LogicalKeyboardKey.arrowDown);
      expect(_names(e), ['Screen', 'Camera', 'Microphone']);
      await alt(LogicalKeyboardKey.arrowUp);
      expect(_names(e), ['Camera', 'Screen', 'Microphone']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('export says when solo or hidden tracks count', (tester) async {
    tester.view
      ..physicalSize = const Size(1280, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final e = _open();
    e.addClipFromAsset(_asset('screen_camera'), startMs: 0);
    Future<void> show() => tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: desktopTheme(),
        home: Material(child: ExportDialog(e, 1)),
      ),
    );
    final notice = find.text('Soloed or hidden tracks affect this export.');
    await show();
    expect(notice, findsNothing);
    e.updateTrack(_id(e, 'Camera'), {'hidden': true});
    await show();
    expect(notice, findsOneWidget);
  });
}
