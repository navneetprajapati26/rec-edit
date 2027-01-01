import 'dart:convert';

import 'package:flutter/widgets.dart' as widgets;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/theme/desktop.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/editor/presentation/screens/editor_screen.dart';
import 'package:recedit/features/editor/presentation/widgets/timeline_view.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'workspace_helpers.dart';

class _Api extends ProjectApi {
  int position = 0;
  bool playing = false;

  @override
  Future<void> saveProject() async {}
  @override
  Future<String> preferences() async => '{}';
  @override
  Future<void> setPreferences(String json) async {}
  @override
  Future<String> storage(FolderAction action) async => '{}';
  @override
  Future<List<String>> projects() async => [];
  @override
  Future<String?> getAssetThumbnail(String p, String a, int t) async => null;
  @override
  Future<List<double>> getAssetWaveform(String p, String a) async => [];
  @override
  Future<List<double>> waveform(String id) async => [];
  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {}
  @override
  Future<void> editorCommand(EditorAction action, double value) async {}
  @override
  Future<String> editorStatus() async => jsonEncode({
    'position': position,
    'playing': playing,
    'saved': 0,
    'progress': 0.0,
    'saveError': '',
    'error': '',
  });
}

Json _project({bool legacy = false}) => {
  'version': legacy ? 1 : 3,
  'id': '11111111-1111-4111-8111-111111111111',
  'name': 'Demo',
  'media': '',
  'duration': legacy ? 20000 : 0,
  'editedDuration': legacy ? 20000 : 0,
  'flattened': legacy,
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
    'ranges': legacy
        ? [
            [0, 20000],
          ]
        : <dynamic>[],
    'layout': builtins()[tutorial]!,
    'volume': 1.0,
    'muted': false,
  },
};

final Json _asset = {
  'id': '22222222-2222-4222-8222-222222222001',
  'kind': 'imported_video',
  'label': 'Asset 1',
  'relativeMediaPath': 'Media/Assets/1.mov',
  'mediaDurationMs': 20000,
  'width': 1920,
  'height': 1080,
  'fps': 30.0,
  'audioRate': 48000.0,
  'channels': 2,
  'tracks': <String, dynamic>{},
  'createdAt': 1700000000.0,
  'origin': 'imported',
};

Future<(_Api, EditorController)> _show(
  WidgetTester tester, {
  bool legacy = false,
  bool still = false,
}) async {
  tester.view
    ..physicalSize = const Size(1000, 420)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final api = _Api();
  final e = EditorController(api, _project(legacy: legacy));
  addTearDown(e.dispose);
  if (!legacy) e.addClipFromAsset(_asset, startMs: 0);
  await tester.pumpWidget(
    MaterialApp(
      theme: desktopTheme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: child!,
      ),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: e,
          builder: (_, _) => TimelineView(e),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (api, e);
}

final _needle = find.byKey(const ValueKey('playhead-needle'));

double _x(WidgetTester tester) => tester.getTopLeft(_needle).dx;

/// Where [ms] is drawn on a timeline that is not zoomed in.
double _xOf(WidgetTester tester, EditorController e, int ms) {
  final box = tester.getRect(
    find.ancestor(of: _needle, matching: find.byType(RepaintBoundary)).first,
  );
  return box.left + 16 + ms / e.duration * (box.width - 32) - 1;
}

/// Moves the engine on by one poll.
Future<void> _poll(WidgetTester tester, _Api api, int position) async {
  api.position = position;
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  for (final legacy in [false, true]) {
    group(legacy ? 'without clips' : 'with clips', () {
      testWidgets('the needle moves between polls and never back', (
        tester,
      ) async {
        final (api, e) = await _show(tester, legacy: legacy);
        api.playing = true;
        await _poll(tester, api, 1000);
        expect(e.playing, isTrue);
        var last = _x(tester);
        var moves = 0;
        // The engine is a bit late and a bit early in turns.
        for (final ms in [1080, 1220, 1290, 1420]) {
          api.position = ms;
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 10));
            final x = _x(tester);
            expect(x, greaterThanOrEqualTo(last));
            if (x > last) moves++;
            last = x;
          }
        }
        expect(moves, greaterThan(25));
        expect(last, closeTo(_xOf(tester, e, e.position), 8));
      });

      testWidgets('playback only rebuilds the needle', (tester) async {
        final (api, _) = await _show(tester, legacy: legacy);
        api.playing = true;
        await _poll(tester, api, 1000);
        await tester.pump(const Duration(milliseconds: 16));
        final rebuilt = <Type>{};
        widgets.debugOnRebuildDirtyWidget = (element, _) =>
            rebuilt.add(element.widget.runtimeType);
        try {
          for (var ms = 1100; ms < 1600; ms += 100) {
            await _poll(tester, api, ms);
          }
        } finally {
          widgets.debugOnRebuildDirtyWidget = null;
        }
        expect(rebuilt, {ValueListenableBuilder<double>});
      });

      testWidgets('a pause is exact and leaves no frames scheduled', (
        tester,
      ) async {
        final (api, e) = await _show(tester, legacy: legacy);
        api.playing = true;
        await _poll(tester, api, 1000);
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.binding.transientCallbackCount, greaterThan(0));
        api.playing = false;
        await _poll(tester, api, 1040);
        await tester.pump();
        expect(e.position, 1040);
        expect(_x(tester), closeTo(_xOf(tester, e, 1040), 0.01));
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.binding.hasScheduledFrame, isFalse);
      });
    });
  }

  testWidgets('seeks and jumps snap', (tester) async {
    final (api, e) = await _show(tester);
    e.seek(5000);
    await tester.pump();
    expect(_x(tester), closeTo(_xOf(tester, e, 5000), 0.01));
    api.playing = true;
    await _poll(tester, api, 5100);
    // Moved back by the engine, as an agent can do during playback.
    await _poll(tester, api, 2000);
    expect(_x(tester), closeTo(_xOf(tester, e, 2000), 8));
    e.seek(9000);
    await tester.pump();
    expect(_x(tester), closeTo(_xOf(tester, e, 9000), 0.01));
  });

  testWidgets('the needle waits for a stalled engine', (tester) async {
    final (api, e) = await _show(tester);
    api.playing = true;
    await _poll(tester, api, 1000);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_x(tester), lessThanOrEqualTo(_xOf(tester, e, 1251)));
  });

  testWidgets('no animation follows the polls only', (tester) async {
    final (api, e) = await _show(tester, still: true);
    api.playing = true;
    await _poll(tester, api, 1000);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    expect(_x(tester), closeTo(_xOf(tester, e, 1000), 0.01));
    await _poll(tester, api, 1100);
    expect(_x(tester), closeTo(_xOf(tester, e, 1100), 0.01));
  });

  testWidgets('a zoomed timeline without clips follows playback', (
    tester,
  ) async {
    final (api, _) = await _show(tester, legacy: true);
    final state = tester.state(find.byType(TimelineView)) as dynamic;
    state.scale(8.0);
    await tester.pumpAndSettle();
    final scroll = state.scroll as ScrollController;
    expect(scroll.offset, 0);
    api.playing = true;
    await _poll(tester, api, 2300);
    await _poll(tester, api, 2600);
    await tester.pump(const Duration(milliseconds: 16));
    expect(scroll.offset, greaterThan(0));
    expect(_x(tester), inInclusiveRange(0, 1000));
  });

  testWidgets('closing the export dialog enables Export again', (tester) async {
    tester.view
      ..physicalSize = const Size(1280, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _Api();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [unloadedWorkspace(api)],
        child: MaterialApp(
          theme: desktopTheme(),
          home: EditorScreen({'texture': -1, 'project': _project()}),
        ),
      ),
    );
    await tester.pump();
    final e = tester.widget<TimelineView>(find.byType(TimelineView)).editor;
    e.addClipFromAsset(_asset, startMs: 0);
    await tester.pumpAndSettle();
    final button = find.ancestor(
      of: find.text('Export'),
      matching: find.bySubtype<FilledButton>(),
    );

    await tester.tap(button);
    await tester.pumpAndSettle();
    // Export progress redraws the screen behind the dialog.
    e.refresh();
    await tester.pump();
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
  });

  for (final size in const [Size(1280, 800), Size(600, 900)]) {
    testWidgets('the time label follows playback at ${size.width}', (
      tester,
    ) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _Api();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [unloadedWorkspace(api)],
          child: MaterialApp(
            theme: desktopTheme(),
            home: EditorScreen({'texture': -1, 'project': _project()}),
          ),
        ),
      );
      await tester.pump();
      final e = tester.widget<TimelineView>(find.byType(TimelineView)).editor;
      e.addClipFromAsset(_asset, startMs: 0);
      api.playing = true;
      await _poll(tester, api, 1000);
      await tester.pump();
      var notified = 0;
      e.addListener(() => notified++);
      await _poll(tester, api, 3000);
      await tester.pump();
      expect(notified, 0);
      final precise = size.width > 820;
      expect(
        find.textContaining('${timestamp(3000, precise: precise)}  /'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
}
