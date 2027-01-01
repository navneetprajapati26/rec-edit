import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recedit/core/workspace/workspace.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/mcp/application/integration.dart';
import 'package:recedit/features/mcp/application/permissions.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'workspace_helpers.dart';

class _Api implements ProjectApi {
  _Api([this.stored = const {}]);
  Json stored;
  List<Json> list = [
    {'id': 'p', 'name': 'Demo', 'trash': false},
  ];

  /// Hold an answer or a save back until they complete.
  Completer<void>? prefsGate, projectsGate, saveGate;
  Object? projectsError, saveError;
  int loads = 0;
  final saves = <Json>[];

  @override
  Future<String> preferences() async {
    loads++;
    // What is stored when the read starts, as an app that answers late.
    final answer = jsonEncode(stored);
    await prefsGate?.future;
    return answer;
  }

  @override
  Future<String> storage(FolderAction action) async => '{"path":"/Movies"}';

  @override
  Future<List<String>> projects() async {
    await projectsGate?.future;
    if (projectsError case final error?) throw error;
    return [for (final item in list) jsonEncode(item)];
  }

  @override
  Future<void> setPreferences(String json) async {
    saves.add(jsonDecode(json) as Json);
    if (saveError case final error?) throw error;
    await saveGate?.future;
    stored = jsonDecode(json) as Json;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A container whose workspace loads by itself, as in the app.
ProviderContainer _app(_Api api) => ProviderContainer.test(
  overrides: [
    workspaceProvider.overrideWith(() => WorkspaceNotifier(api: api)),
  ],
);

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  test('the first state is loading, and the first load runs', () async {
    final api = _Api({'appearance': 'dark'});
    final container = _app(api);
    final states = <WorkspaceState>[];
    final first = container.read(workspaceProvider);
    container.listen(workspaceProvider, (_, next) => states.add(next));
    expect(first.loading, isTrue);
    expect(first.prefs, isEmpty);
    // Asked for while loading: the load that is running answers it.
    await container.read(workspaceProvider.notifier).reload();
    await _settle();
    expect(api.loads, 1);

    // Listeners hear of the three answers once.
    final state = states.single;
    expect(state, same(container.read(workspaceProvider)));
    expect(state.loading, isFalse);
    expect(state.error, isNull);
    expect(state.prefs, {'appearance': 'dark'});
    expect(state.storage, {'path': '/Movies'});
    expect(state.projects.single['id'], 'p');
    expect(first.prefs, isEmpty, reason: 'an old state never changes');
  });

  test('a failed project list keeps the preferences and MCP access', () async {
    final api = _Api({
      'appearance': 'light',
      'mcpAccess': {
        'rights': {'Analyze audio': 'off', 'Export video': 'allow'},
      },
    })..projectsGate = Completer();
    api.projectsError = StateError('Disk offline');
    final container = _app(api);
    // Only read: no widget needs to watch it for the access to come back.
    final mcp = container.read(mcpProvider.notifier).service;
    var notified = 0;
    container.listen(mcpProvider, (_, _) => notified++);
    final epoch = mcp.epoch;
    await _settle();
    // The preferences are here, but loading has not finished.
    expect(container.read(workspaceProvider).prefs, contains('mcpAccess'));
    expect(container.read(workspaceProvider).loading, isTrue);
    expect(mcp.access.accessOf(1), McpAccess.allow);
    expect((notified, mcp.epoch), (0, epoch));

    // No moment in which loading is done and the old access still counts.
    McpAccess? atTheEnd;
    container.listen(
      workspaceProvider,
      (_, next) => atTheEnd = next.loading ? null : mcp.access.accessOf(1),
    );
    api.projectsGate!.complete();
    await _settle();
    final state = container.read(workspaceProvider);
    expect(state.loading, isFalse);
    expect(state.error, contains('Disk offline'));
    expect(state.prefs['appearance'], 'light');
    expect(state.storage['path'], '/Movies');
    expect(state.projects, isEmpty);
    expect(atTheEnd, McpAccess.off);
    expect(mcp.access.accessOf(14), McpAccess.allow);
    expect((notified, mcp.epoch), (1, epoch + 1));
    expect(api.saves, isEmpty);
  });

  test('MCP access is restored once', () async {
    final api = _Api({
      'mcpAccess': {
        'rights': {'Export video': 'allow'},
      },
    });
    final container = _app(api);
    final mcp = container.read(mcpProvider.notifier).service;
    await _settle();
    expect(mcp.access.accessOf(14), McpAccess.allow);
    api.stored = {
      'mcpAccess': {
        'rights': {'Recording devices': 'allow'},
      },
    };
    await container.read(workspaceProvider.notifier).reload();
    expect(mcp.access.accessOf(15), isNot(McpAccess.allow));
    expect(container.read(mcpProvider.notifier).service, same(mcp));
  });

  test('a failed reload keeps what was loaded, then clears the error', () async {
    final api = _Api({'height': 720});
    final container = workspaceContainer(api);
    final notifier = container.read(workspaceProvider.notifier);
    expect(container.read(workspaceProvider).loading, isFalse);
    expect(api.loads, 0);
    await notifier.reload();
    api.projectsError = StateError('Gone');
    await notifier.reload();
    expect(container.read(workspaceProvider).error, contains('Gone'));
    expect(container.read(workspaceProvider).projects, hasLength(1));
    api.projectsError = null;
    final again = notifier.reload();
    expect(container.read(workspaceProvider).loading, isTrue);
    expect(container.read(workspaceProvider).error, isNull);
    await again;
    expect(container.read(workspaceProvider).error, isNull);
  });

  test('a failed save shows the error and keeps the value', () async {
    final api = _Api()..saveError = StateError('Read-only');
    final container = workspaceContainer(api);
    final saving = container
        .read(workspaceProvider.notifier)
        .setting('codec', 'HEVC');
    expect(container.read(workspaceProvider).prefs['codec'], 'HEVC');
    expect(container.read(workspaceProvider).error, isNull);
    await saving;
    expect(container.read(workspaceProvider).prefs['codec'], 'HEVC');
    expect(container.read(workspaceProvider).error, contains('Read-only'));
  });

  test('two quick settings are both saved', () async {
    final api = _Api();
    final container = workspaceContainer(api);
    final notifier = container.read(workspaceProvider.notifier);
    final states = <WorkspaceState>[];
    container.listen(workspaceProvider, (_, next) => states.add(next));
    await Future.wait([
      notifier.setting('codec', 'HEVC'),
      notifier.star('p', true),
    ]);
    expect(api.saves.last, {
      'codec': 'HEVC',
      'favorites': ['p'],
    });
    expect(container.read(workspaceProvider).favorite('p'), isTrue);
    // The state the first change reported is still what it was.
    expect(states.first.prefs, {'codec': 'HEVC'});
    expect(() => states.first.prefs['codec'] = 'x', throwsUnsupportedError);
    expect(() => states.first.projects.clear(), throwsUnsupportedError);
  });

  test('a setting changed during a reload stays', () async {
    final api = _Api({'height': 720, 'codec': 'H264'});
    final container = workspaceContainer(api);
    final notifier = container.read(workspaceProvider.notifier);
    await notifier.reload();
    final loading = notifier.reload();
    await notifier.setting('height', 2160);
    await loading;
    expect(container.read(workspaceProvider).prefs['height'], 2160);
    // The next save does not bring the older value back.
    await notifier.setting('codec', 'HEVC');
    expect(api.stored, {'height': 2160, 'codec': 'HEVC'});
  });

  test('a save that is still running when a reload starts stays', () async {
    final api = _Api({'height': 720})..saveGate = Completer();
    final container = workspaceContainer(api);
    final notifier = container.read(workspaceProvider.notifier);
    await notifier.reload();
    final saving = notifier.setting('height', 2160);
    await notifier.reload();
    expect(container.read(workspaceProvider).prefs['height'], 2160);
    api.saveGate!.complete();
    await saving;

    // A change that is saved does not hide what a later reload finds.
    api.stored = {'height': 1080};
    await notifier.reload();
    expect(container.read(workspaceProvider).prefs['height'], 1080);
  });

  test('a change before the first load keeps the other settings', () async {
    final custom = builtins()[tutorial]!;
    final api = _Api({
      'codec': 'HEVC',
      'favorites': ['a'],
      'preset': 'Mine',
      'presets': {'Mine': custom, 'Other': custom},
    })..prefsGate = Completer();
    final container = _app(api);
    final notifier = container.read(workspaceProvider.notifier);
    final changes = [
      notifier.setting('appearance', 'dark'),
      notifier.star('b', true),
      notifier.preset('Mine', null),
    ];
    expect(container.read(workspaceProvider).prefs['appearance'], 'dark');
    await _settle();
    expect(api.saves, isEmpty, reason: 'the other settings are not known yet');
    api.prefsGate!.complete();
    await Future.wait(changes);
    await _settle();
    for (final prefs in [api.stored, container.read(workspaceProvider).prefs]) {
      expect(prefs['codec'], 'HEVC');
      expect(prefs['appearance'], 'dark');
      expect(prefs['favorites'], ['a', 'b']);
      expect((prefs['presets'] as Map).keys, ['Other']);
      expect(prefs['preset'], tutorial);
    }
  });

  test('a change is saved when the first load fails', () async {
    final api = _Api()..prefsGate = Completer();
    final container = _app(api);
    final saving = container
        .read(workspaceProvider.notifier)
        .setting('codec', 'HEVC');
    await _settle();
    api.prefsGate!.completeError(StateError('Unreadable'));
    await saving;
    expect(api.stored, {'codec': 'HEVC'});
    expect(container.read(workspaceProvider).error, contains('Unreadable'));
  });

  test('MCP access taken away during a reload stays away', () async {
    final api = _Api({
      'mcpAccess': {
        'rights': {'Export video': 'allow'},
      },
    });
    final container = _app(api);
    final mcp = container.read(mcpProvider.notifier);
    await _settle();
    expect(mcp.service.access.accessOf(14), McpAccess.allow);
    final notifier = container.read(workspaceProvider.notifier);
    final loading = notifier.reload();
    mcp.setAccess([14], McpAccess.off);
    await loading;
    await notifier.setting('appearance', 'dark');

    // As after a restart of the app.
    final next = _app(api);
    final restarted = next.read(mcpProvider.notifier).service;
    await _settle();
    expect(restarted.access.accessOf(14), McpAccess.off);
  });

  test('renaming or removing a preset moves the default in one save', () async {
    final custom = builtins()[tutorial]!;
    final api = _Api({
      'preset': 'Mine',
      'presets': {'Mine': custom},
    });
    final container = workspaceContainer(api);
    final notifier = container.read(workspaceProvider.notifier);
    await notifier.reload();
    final before = container.read(workspaceProvider);
    final states = <WorkspaceState>[];
    container.listen(workspaceProvider, (_, next) => states.add(next));

    await notifier.preset('Yours', custom, previous: 'Mine');
    expect(states, hasLength(1));
    expect(api.saves, hasLength(1));
    expect(api.saves.single['preset'], 'Yours');
    expect((api.saves.single['presets'] as Map).keys, ['Yours']);
    expect(states.single.defaultPreset, 'Yours');
    expect(before.defaultPreset, 'Mine');
    expect(before.presets, contains('Mine'));

    // What a caller does with a preset does not reach the saved one.
    states.single.presets['Yours']!['width'] = 64;
    custom['width'] = 64;
    expect(states.single.presets['Yours']!['width'], isNot(64));

    await notifier.preset('Yours', null);
    expect(api.saves, hasLength(2));
    expect(api.saves.last['preset'], tutorial);
    expect(container.read(workspaceProvider).defaultPreset, tutorial);
  });

  test('work that ends after the container is gone does nothing', () async {
    final api = _Api()..projectsGate = Completer();
    final container = ProviderContainer(
      overrides: [
        workspaceProvider.overrideWith(() => WorkspaceNotifier(api: api)),
      ],
    );
    final notifier = container.read(workspaceProvider.notifier);
    await _settle();
    container.dispose();
    api.projectsGate!.complete();
    await _settle();
    expect(notifier.api, same(api));
  });

  testWidgets('a new theme rebuilds only what watches it', (tester) async {
    final container = workspaceContainer(_Api());
    final themes = <Object?>[], folders = <Object?>[];
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Column(
          children: [
            Consumer(
              builder: (_, ref, _) {
                themes.add(
                  ref.watch(
                    workspaceProvider.select((w) => w.prefs['appearance']),
                  ),
                );
                return const SizedBox();
              },
            ),
            Consumer(
              builder: (_, ref, _) {
                folders.add(
                  ref.watch(workspaceProvider.select((w) => w.projects)),
                );
                return const SizedBox();
              },
            ),
          ],
        ),
      ),
    );
    final notifier = container.read(workspaceProvider.notifier);
    await notifier.setting('appearance', 'dark');
    await tester.pump();
    expect(themes, [null, 'dark']);
    expect(folders, hasLength(1));
    await notifier.setting('codec', 'HEVC');
    await tester.pump();
    expect(themes, hasLength(2));
  });
}
