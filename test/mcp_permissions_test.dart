import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/theme/desktop.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/features/mcp/application/integration.dart';
import 'package:recedit/features/mcp/application/permissions.dart';
import 'package:recedit/features/mcp/domain/tools.dart';
import 'package:recedit/features/mcp/presentation/widgets/permissions_dialog.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'workspace_helpers.dart';

class _Api extends ProjectApi {
  @override
  Future<void> setPreferences(String json) async {}
  @override
  Future<void> saveProject() async {}
  @override
  Future<List<double>> waveform(String id) async => [0.2, 0.5];
}

dynamic _example(String key, Map rule) {
  if (rule['type'] is List) return null;
  if (rule['enum'] != null) return rule['enum'].first;
  if (key == 'commands') {
    return [
      {'action': 'trim_start', 'durationMs': 500},
      {'action': 'reset_layout'},
      {'action': 'mute_audio'},
      {'action': 'remove_silence'},
    ];
  }
  if (key == 'dataBase64') return 'AAAA';
  if (key == 'color') return '#101828';
  if (key == 'changes') return <String, dynamic>{};
  if (key == 'timestamps') return [0, 1000];
  return switch (rule['type']) {
    'object' => <String, dynamic>{
      for (final k in rule['required']) k: _example(k, rule['properties'][k]),
    },
    'array' => [
      for (var i = 0; i < (rule['minItems'] ?? 1); i++)
        _example('', rule['items']),
    ],
    'boolean' => true,
    'integer' || 'number' => rule['minimum'],
    _ => 'example',
  };
}

/// Tools whose other permissions need more than example arguments: a stored
/// snapshot, preset, proposal or running operation, or either of two permissions.
const _notReached = {
  'get_snapshot_preview',
  'get_layout_preset_preview',
  'restore_project_snapshot',
  'apply_edit_plan',
  'get_operation_status',
  'cancel_operation',
  'begin_visual_upload',
  'append_visual_chunk',
  'abort_visual_upload',
  'begin_thumbnail_upload',
  'append_thumbnail_chunk',
  'commit_thumbnail_upload',
  'abort_thumbnail_upload',
  'set_project_thumbnail',
  'set_thumbnail_from_asset',
  'clear_project_thumbnail',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Every permission is in one group, explained, and has tools', () {
    expect(
      [for (final g in permissionGroups) ...g.rights]..sort(),
      [for (final (i, _) in rights.indexed) i],
    );
    expect(permissionHints.length, rights.length);
    for (final (i, name) in rights.indexed) {
      expect(toolsByRight[i], isNotEmpty, reason: name);
    }
    expect({
      for (final tools in toolsByRight.values) ...tools,
    }, descriptions.keys.toSet());
  });

  test('The tools listed for a permission match what the app asks for', () async {
    final wrong = <String>[], unreached = <String>[];
    for (final tool in descriptions.keys) {
      final container = workspaceContainer(_Api());
      final m = container.read(mcpProvider.notifier).service;
      final e = EditorController(_Api(), {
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
      m.editor = e;
      m.notifier.state = m.access.copyWith(library: true, ask: {}, allowed: {0});
      final rule = schema(tool);
      final Map props = rule['properties'];
      final args = <String, dynamic>{
        ..._example('', rule) as Map<String, dynamic>,
        if (props.containsKey('projectId')) 'projectId': 'p',
        // Optional, and asks for one more permission.
        if (props.containsKey('placeAtMs')) 'placeAtMs': 0,
        if (props.containsKey('timelineMode') && props.containsKey('source'))
          'timelineMode': 'original',
      };
      final asked = <int>{};
      for (final preview in [true, false]) {
        if (props.containsKey('previewOnly')) args['previewOnly'] = preview;
        for (;;) {
          String error = '';
          try {
            await m.invoke('test', tool, args);
          } catch (e) {
            error = '$e';
          }
          final right = rights.indexWhere(
            (r) => error.contains('Permission denied. $r is off'),
          );
          if (right < 0 || !asked.add(right)) break;
          m.notifier.state = m.access.copyWith(allowed: {...m.access.allowed, right});
        }
      }
      final listed = rightsFor(tool).difference({0});
      for (final right in asked.difference(listed)) {
        wrong.add('$tool: ${rights[right]}');
      }
      for (final right in listed.difference(asked)) {
        if (!_notReached.contains(tool)) unreached.add('$tool:$right');
      }
      container.dispose();
      e.dispose();
    }
    expect(wrong, isEmpty);
    expect(unreached, isEmpty);
  });

  group('Permissions dialog', () {
    late Integration m;

    Future<void> open(
      WidgetTester tester, {
      Size size = const Size(1080, 800),
      Brightness brightness = Brightness.dark,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: [unloadedWorkspace(_Api())],
      );
      addTearDown(container.dispose);
      m = container.read(mcpProvider.notifier).service;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: desktopTheme(brightness),
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showMcpPermissionsDialog(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    Future<void> set(WidgetTester tester, String label, McpAccess access) async {
      final button = find.byKey(ValueKey('$label/${access.name}'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    testWidgets('changes everything, one group, or one permission', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('4 allowed · 17 ask · 2 off'), findsOneWidget);
      expect(find.text('Edit layout'), findsNothing);

      await set(tester, 'Layout', McpAccess.allow);
      expect(m.access.allowed, {0, 1, 2, 3, 10, 16});

      await tester.tap(find.text('Layout'));
      await tester.pumpAndSettle();
      await set(tester, 'Manage presets', McpAccess.off);
      expect(m.access.accessOf(16), McpAccess.off);
      expect(m.access.accessOf(10), McpAccess.allow);

      await set(tester, 'All permissions', McpAccess.allow);
      expect(m.access.allPermissionsAllowed, isTrue);
      m.notifier.state = m.access.copyWith(automatic: true);
      await set(tester, 'All permissions', McpAccess.off);
      expect({...m.access.allowed, ...m.access.ask}, isEmpty);
      expect(m.access.automatic, isFalse);

      await tester.tap(find.text('Reset to default'));
      await tester.pumpAndSettle();
      expect(m.access.defaultPermissions, isTrue);
    });

    testWidgets('search finds a tool and hides the group controls', (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), 'export video');
      await tester.pumpAndSettle();
      expect(find.text('export_video'), findsOneWidget);
      expect(find.text('Projects'), findsNothing);
      expect(
        find.byKey(const ValueKey('Playback, recording and export/allow')),
        findsNothing,
      );
      await set(tester, 'Export video', McpAccess.allow);
      expect(m.access.accessOf(14), McpAccess.allow);
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('Nothing matches “zzz”.'), findsOneWidget);
    });

    testWidgets('fits a phone', (tester) async {
      await open(tester, size: const Size(360, 640));
      final list = find.byType(ListView);
      await tester.dragUntilVisible(
        find.text('Pictures'),
        list,
        const Offset(0, -80),
      );
      await tester.ensureVisible(find.text('Pictures'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pictures'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await set(tester, 'Webcam content', McpAccess.off);
      expect(m.access.accessOf(8), McpAccess.off);
    });
  });
}
