import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/workspace/workspace.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/presentation/screens/editor_screen.dart';
import 'package:recedit/features/mcp/application/integration.dart';
import 'package:recedit/features/mcp/application/permissions.dart';
import 'package:recedit/features/mcp/presentation/widgets/settings.dart';
import 'package:recedit/generated/recorder.g.dart';

import 'workspace_helpers.dart';

class _Api extends ProjectApi {
  _Api([Json? access])
    : stored = jsonEncode({'height': 720, 'mcpAccess': ?access});
  String stored;
  Object? preferencesError;
  final saves = <Json>[];

  /// While set, pictures of the recording wait for it.
  Completer<void>? gate;

  @override
  Future<String> preferences() async {
    if (preferencesError case final error?) throw error;
    return stored;
  }

  @override
  Future<void> setPreferences(String json) async =>
      saves.add(jsonDecode(json) as Json);
  @override
  Future<String> storage(FolderAction action) async => '{}';
  @override
  Future<List<String>> projects() async => [
    jsonEncode({'id': 'other', 'name': 'Other', 'trash': false}),
  ];
  @override
  Future<String> mcpCredential(bool rotate) async =>
      throw StateError('No Keychain in tests');
  @override
  Future<void> saveProject() async {}
  @override
  Future<void> closeProject() async {}
  @override
  Future<void> editorCommand(EditorAction action, double value) async {}
  @override
  Future<String> editorStatus() async => '{}';
  @override
  Future<List<double>> waveform(String id) async => [0.2, 0.5];
  @override
  Future<String> thumbnail(String id, int timeMs, int generation) async =>
      throw StateError('No image');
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
    await gate?.future;
    return [
      for (final t in times)
        FrameSample(
          image: base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
          ),
          width: 64,
          height: 36,
          actualMs: t,
          change: 0,
        ),
    ];
  }
}

Json _project() => {
  'id': 'p',
  'name': 'Demo',
  'duration': 10000,
  'width': 1920,
  'height': 1080,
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
};

const _devices = 'get_available_displays';
const _stopServer = 'dev.flutter.pigeon.recedit.McpLifecycle.stopServer';

Matcher _refuses(String text) => throwsA(
  isA<FormatException>().having((e) => e.message, 'message', contains(text)),
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  /// What the Mac app does when it quits. Null when nobody receives it.
  Future<bool> quit() async {
    final reply = Completer<bool>();
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      _stopServer,
      McpLifecycle.pigeonChannelCodec.encodeMessage(null),
      (data) => reply.complete(data != null),
    );
    return reply.future;
  }

  group('A call in progress', () {
    late ProviderContainer container;
    late McpNotifier mcp;
    late Integration service;
    late Completer<Json> devices;
    late List<String> started;

    setUp(() {
      container = workspaceContainer(_Api());
      mcp = container.read(mcpProvider.notifier);
      service = mcp.service;
      mcp.setAccess([15], McpAccess.allow);
      devices = Completer();
      started = [];
      service.recorder = (name, _) {
        started.add(name);
        return devices.future;
      };
    });

    Future<Json> call([String name = _devices]) =>
        service.invoke('test', name, {});

    final changes = <String, void Function(McpNotifier)>{
      'its permission is off': (m) => m.setAccess([15], McpAccess.off),
      'its permission asks': (m) => m.setAccess([15], McpAccess.ask),
      'another permission is off': (m) => m.setAccess([14], McpAccess.off),
      'everything is reset': (m) => m.resetPermissions(),
      'everything is allowed': (m) => m.allowAllPermissions(),
      'automatic changes': (m) => m.setAutomatic(true),
      'the library is shared': (m) => m.setLibrary(true),
      'the open project is not shared': (m) => m.setActiveScope(false),
      'a project is picked': (m) => m.setAuthorized('p', true),
      'the port changes': (m) => m.setPort(9000),
      'clients are disconnected': (m) => m.service.disconnectClients(),
      'the server starts': (m) => unawaited(m.service.start()),
      'the server stops': (m) => unawaited(m.service.stop()),
    };
    for (final MapEntry(key: name, value: change) in changes.entries) {
      test('is rejected when $name', () async {
        final result = expectLater(
          call(),
          _refuses('Access changed during operation'),
        );
        await pumpEventQueue();
        expect(started, [_devices]);
        final epoch = service.epoch;
        change(mcp);
        expect(service.epoch, epoch + 1, reason: 'in the same step');
        devices.complete({'devices': <Json>[]});
        await result;
        expect(container.read(mcpProvider).activity.first, contains('Rejected'));
      });
    }

    test('goes on when access only becomes wider', () async {
      final result = call();
      await pumpEventQueue();
      final epoch = service.epoch;
      mcp.setShowAllTools(true);
      expect(service.epoch, epoch);
      devices.complete({'devices': <Json>[]});
      expect(await result, {'devices': <Json>[]});
      expect(container.read(mcpProvider).activity.first, contains(' OK '));
    });

    test('lets the next one wait, which uses the access of then', () async {
      final first = expectLater(call(), _refuses('Access changed'));
      final second = expectLater(
        call('get_available_cameras'),
        _refuses('Permission denied. Recording devices is off'),
      );
      await pumpEventQueue();
      mcp.setAccess([15], McpAccess.off);
      devices.complete({'devices': <Json>[]});
      await first;
      await second;
      expect(started, [_devices]);
    });

    for (final (name, stop, reason) in [
      ('stop', (Integration s) => s.stop(), 'The RECedit MCP server stopped.'),
      (
        'restart',
        (Integration s) => s.start(),
        'The RECedit MCP server restarted.',
      ),
    ]) {
      test('and the waiting ones are rejected by a $name', () async {
        final first = expectLater(call(), _refuses('Access changed'));
        final second = expectLater(call(), _refuses(reason));
        await pumpEventQueue();
        await stop(service);
        await second;
        devices.complete({'devices': <Json>[]});
        await first;
        expect(started, [_devices]);
      });
    }

    test('ends when the app closes, and late events do nothing', () async {
      final heard = <McpState>[];
      container.listen(mcpProvider, (_, next) => heard.add(next));
      final bridge = service.bridge;
      final first = expectLater(call(), _refuses('Access changed'));
      final second = expectLater(
        call(),
        _refuses('The RECedit MCP server stopped.'),
      );
      await pumpEventQueue();
      expect(await quit(), isTrue);
      await second;
      final epoch = service.epoch;
      final third = expectLater(call(), _refuses('RECedit closed.'));
      await pumpEventQueue();
      heard.clear();

      container.dispose();
      expect(service.epoch, epoch + 1);
      expect(await quit(), isFalse, reason: 'nobody receives it any more');
      await third;
      devices.complete({'devices': <Json>[]});
      await first;
      bridge.onChanged!();
      mcp.allowAllPermissions();
      await service.start();
      expect(heard, isEmpty);
      expect(service.access.allowed, isEmpty);
      expect(service.access.running, isFalse);
      expect(service.permits('p'), isFalse);
      await expectLater(call(), _refuses('Permission denied'));
    });
  });

  group('Saved access', () {
    test('returns in the step that ends loading, without a listener', () async {
      final container = workspaceContainer(
        _Api({
          'rights': {'Analyze audio': 'off', 'Export video': 'allow'},
        }),
      );
      final mcp = container.read(mcpProvider.notifier);
      // Only a hidden screen watches it: Riverpod pauses that, not the restore.
      container.listen(mcpProvider, (_, _) {}).pause();
      // Whoever hears that loading ended already finds the saved access.
      final atTheEnd = <McpAccess>[];
      container.listen(workspaceProvider, (_, next) {
        if (!next.loading) atTheEnd.add(mcp.current.accessOf(1));
      });
      final loading = container.read(workspaceProvider.notifier).reload();
      expect(mcp.current.accessOf(1), McpAccess.allow);
      expect(mcp.service.epoch, 0);
      await loading;
      expect(atTheEnd, [McpAccess.off]);
      expect(mcp.current.accessOf(14), McpAccess.allow);
      expect(mcp.service.epoch, 1);
    });

    test('that changes nothing keeps calls in progress and is silent', () async {
      for (final access in [null, McpState().saved]) {
        final api = _Api(access);
        final container = workspaceContainer(api);
        final service = container.read(mcpProvider.notifier).service;
        var heard = 0;
        container.listen(mcpProvider, (_, _) => heard++);
        await container.read(workspaceProvider.notifier).reload();
        expect((heard, service.epoch), (0, 0));
        expect(api.saves, isEmpty);
      }
    });

    test('is there at once when the preferences were loaded before', () async {
      final container = workspaceContainer(
        _Api({
          'rights': {'Apply timeline changes': 'allow'},
          'automatic': true,
          'projects': ['p'],
        }),
      );
      await container.read(workspaceProvider.notifier).reload();
      final state = container.read(mcpProvider);
      expect(state.accessOf(4), McpAccess.allow);
      expect(state.automatic, isTrue);
      expect(state.authorized, {'p'});
      expect(state.running, isFalse);
      expect(container.read(mcpProvider.notifier).service.epoch, 1);
    });

    test('is not replaced after preferences that did not load', () async {
      final api = _Api({
        'rights': {'Export video': 'allow'},
      })..preferencesError = StateError('Disk offline');
      final container = workspaceContainer(api);
      final workspace = container.read(workspaceProvider.notifier);
      final mcp = container.read(mcpProvider.notifier);
      await workspace.reload();
      mcp.setAccess([1], McpAccess.off);
      expect(mcp.current.accessOf(14), McpAccess.ask);
      expect(api.saves, isEmpty);

      api.preferencesError = null;
      await workspace.reload();
      expect(mcp.current.accessOf(14), McpAccess.allow);
      expect(mcp.current.accessOf(1), McpAccess.off);
      final saved = api.saves.single['mcpAccess'];
      expect(saved['rights']['Analyze audio'], 'off');
      expect(saved['rights']['Export video'], 'allow');
    });

    test('keeps what the user chose while it loaded', () async {
      final api = _Api({
        'library': true,
        'activeScope': true,
        'showAllTools': true,
        'automatic': true,
        'rights': {'Apply timeline changes': 'allow'},
      });
      final container = workspaceContainer(api);
      final mcp = container.read(mcpProvider.notifier);
      final loading = container.read(workspaceProvider.notifier).reload();
      mcp
        ..setLibrary(false)
        ..setActiveScope(false)
        ..setShowAllTools(false)
        ..setAutomatic(false);
      expect(api.saves, isEmpty);
      await loading;
      await pumpEventQueue();
      for (final saved in [mcp.current.saved, api.saves.single['mcpAccess']]) {
        expect(saved['library'], isFalse);
        expect(saved['activeScope'], isFalse);
        expect(saved['showAllTools'], isFalse);
        expect(saved['automatic'], isFalse);
        expect(saved['rights']['Apply timeline changes'], 'allow');
      }
    });

    test('keeps the projects the user picked while it loaded', () async {
      final api = _Api({
        'library': true,
        'projects': ['kept', 'removed'],
      });
      final container = workspaceContainer(api);
      final mcp = container.read(mcpProvider.notifier);
      final loading = container.read(workspaceProvider.notifier).reload();
      mcp
        ..setAuthorized('added', true)
        ..setAuthorized('removed', true)
        ..setAuthorized('removed', false);
      expect(api.saves, isEmpty);
      await loading;
      await pumpEventQueue();
      expect(mcp.current.authorized, {'added', 'kept'});
      final saved = api.saves.single['mcpAccess'];
      expect(saved['projects'], unorderedEquals(['added', 'kept']));
      expect(saved['library'], isTrue);
    });

    test('with a damaged value never allows more', () {
      final state = McpState().withSaved({
        'rights': {
          for (final name in rights) name: 'yes',
        },
        'library': 'true',
        'activeScope': 1,
        'showAllTools': null,
        'automatic': true,
        'projects': [1, 'p', null],
      }, {});
      expect(state.allowed, isEmpty);
      expect(state.ask, {...McpState.defaultAllowed, ...McpState.defaultAsk});
      expect(state.automatic, isFalse, reason: 'editing is not allowed');
      expect(state.library, isFalse);
      expect(state.activeScope, isTrue);
      expect(state.showAllTools, isFalse);
      expect(state.authorized, {'p'});
    });
  });

  group('The state', () {
    test('is replaced, never changed', () async {
      final container = workspaceContainer(_Api());
      final mcp = container.read(mcpProvider.notifier);
      final first = container.read(mcpProvider);
      final before = jsonEncode(first.saved);
      mcp
        ..allowAllPermissions()
        ..setLibrary(true)
        ..setAuthorized('p', true)
        ..setPort(9000);
      await mcp.service.stop();
      await mcp.service
          .invoke('test', 'get_application_status', {})
          .catchError((_) => <String, dynamic>{});
      expect(jsonEncode(first.saved), before);
      expect((first.port, first.activity.length), (8787, 0));
      final last = container.read(mcpProvider);
      expect(last.authorized, {'p'});
      expect((last.port, last.activity.length), (9000, 1));

      for (final state in [first, last, McpState.closed]) {
        for (final change in <void Function()>[
          () => state.allowed.add(14),
          () => state.allowed.clear(),
          () => state.ask.add(15),
          () => state.authorized.add('x'),
          () => state.activity.add('x'),
          () => state.bridge.clients.add('x'),
        ]) {
          expect(change, throwsUnsupportedError);
        }
      }
    });

    test('does not change with the sets it was made from', () {
      final allowed = {0}, ask = {1};
      final state = McpState(allowed: allowed).copyWith(ask: ask);
      allowed.add(4);
      ask.add(15);
      expect(state.allowed, {0});
      expect(state.ask, {1});
    });

    test('keeps the last port that works, and the last 50 calls', () async {
      final container = workspaceContainer(_Api());
      final mcp = container.read(mcpProvider.notifier);
      mcp.setPort(9000);
      mcp.setPort(80);
      expect((mcp.current.port, mcp.current.validPort), (9000, false));
      await mcp.service.start();
      expect(mcp.current.problem, isNull, reason: 'it did not try to start');
      mcp.setPort(null);
      expect((mcp.current.port, mcp.current.validPort), (9000, false));
      for (var i = 0; i < 52; i++) {
        await mcp.service.invoke('c$i', 'get_application_status', {});
      }
      expect(mcp.current.activity, hasLength(50));
      expect(mcp.current.activity.first, contains(' · c51 · '));
      expect(mcp.current.activity.last, contains(' · c2 · '));
    });

    test('shows that the server starts and why it did not', () async {
      final container = workspaceContainer(_Api());
      final mcp = container.read(mcpProvider.notifier);
      final starting = mcp.service.start();
      expect(container.read(mcpProvider).changing, isTrue);
      await starting;
      expect(container.read(mcpProvider).changing, isFalse);
      expect(container.read(mcpProvider).problem, contains('Cannot start'));
      expect(container.read(mcpProvider).running, isFalse);
    });
  });

  group('On screen', () {
    Future<void> pump(WidgetTester tester, ProviderContainer c, Widget home) {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      return tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(home: home),
        ),
      );
    }

    testWidgets('an answer counts for one call only', (tester) async {
      final container = workspaceContainer(_Api());
      final mcp = container.read(mcpProvider.notifier);
      mcp.service.recorder = (_, _) async => {'devices': <Json>[]};
      mcp.setAccess([15], McpAccess.ask);
      late BuildContext screen;
      await pump(
        tester,
        container,
        Builder(
          builder: (context) {
            screen = context;
            return const Scaffold();
          },
        ),
      );
      mcp.service.libraryContext = screen;
      for (var i = 0; i < 2; i++) {
        final result = mcp.service.invoke('test', _devices, {});
        await tester.pumpAndSettle();
        await tester.tap(find.text('Approve'));
        await tester.pumpAndSettle();
        await result;
        expect(mcp.service.granted, isEmpty);
        expect(mcp.current.accessOf(15), McpAccess.ask);
      }
    });

    testWidgets('the settings change the state', (tester) async {
      final container = workspaceContainer(_Api());
      final mcp = container.read(mcpProvider.notifier);
      await container.read(workspaceProvider.notifier).reload();
      await pump(
        tester,
        container,
        const Scaffold(body: SingleChildScrollView(child: McpSettings())),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        final epoch = mcp.service.epoch;
        await tester.tap(finder);
        await tester.pumpAndSettle();
        expect(mcp.service.epoch, epoch + 1);
      }

      await tester.ensureVisible(find.text('Authorized projects'));
      await tester.tap(find.text('Authorized projects'));
      await tester.pumpAndSettle();
      await tap(find.text('Other'));
      expect(mcp.service.permits('other'), isTrue);
      await tap(find.text('Other'));
      expect(mcp.service.permits('other'), isFalse);
      await tap(find.text('Allow entire recording library'));
      expect(mcp.current.library, isTrue);
      expect(find.text('Authorized projects'), findsNothing);
      await tap(find.text('Include active project'));
      expect(mcp.current.activeScope, isFalse);
    });

    testWidgets('leaving the editor ends its calls', (tester) async {
      final api = _Api()..gate = Completer();
      final container = workspaceContainer(api);
      final mcp = container.read(mcpProvider.notifier);
      final service = mcp.service;
      mcp.allowAllPermissions();
      await pump(tester, container, const Scaffold());
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => EditorScreen({'texture': -1, 'project': _project()}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(service.permits('p'), isTrue);
      final running = expectLater(
        service.invoke('test', 'get_video_frame', {
          'projectId': 'p',
          'timestampMs': 0,
        }),
        _refuses('Stale inspection'),
      );
      final waiting = expectLater(
        service.invoke('test', 'get_timeline', {'projectId': 'p'}),
        _refuses('Project unavailable or unauthorized'),
      );
      await tester.pump();
      navigator.pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect((service.editor, service.screen, service.close), (null, null, null));
      expect(service.permits('p'), isFalse);
      api.gate!.complete();
      await running;
      await waiting;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
