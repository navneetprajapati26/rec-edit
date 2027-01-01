import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/platform/native_backend.dart';
import 'package:recedit/core/platform/platform_selection.dart';
import 'package:recedit/core/theme/desktop.dart';
import 'package:recedit/features/developer/presentation/controllers/developer_controller.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/mcp/application/integration.dart';
import 'package:recedit/features/studio/presentation/controllers/recording_controller.dart';
import 'package:recedit/features/studio/presentation/controllers/session_state.dart';
import 'package:recedit/features/studio/presentation/screens/studio_screen.dart';
import 'package:recedit/generated/recorder.g.dart';

final movie = RecordingResult(
  path: '/library/project-1/media/asset-1.mov',
  durationMs: 4200,
  projectId: 'project-1',
  assetId: 'asset-1',
);

final configuration = RecordingConfiguration(
  cameraId: 'cam-1',
  microphoneId: 'mic-1',
  sourceId: 'disp-1',
  kind: SourceKind.display,
);

/// Remembers its calls. [gates] make a call wait, [failures] make it fail.
class FakeRecorder extends RecorderHostApi {
  FakeRecorder([this.status = RecorderState.idle]);

  final RecorderState status;
  final calls = <String>[];
  final gates = <String, Completer<void>>{};
  final failures = <String, Object>{};

  int count(String name) => calls.where((call) => call == name).length;

  Future<T> call<T>(String name, T result) async {
    calls.add(name);
    await gates[name]?.future;
    if (failures[name] case final failure?) throw failure;
    return result;
  }

  @override
  Future<RecordingStatus> getRecordingStatus() => call(
    'status',
    RecordingStatus(state: status, durationMs: 4200, textureId: 7),
  );
  @override
  Future<RecordingResult?> getCurrentRecording() => call('movie', movie);
  @override
  Future<int> startPreview(RecordingConfiguration configuration) =>
      call('preview', 7);
  @override
  Future<void> updatePreviewScript(String? scriptText) => call('script', null);
  @override
  Future<void> stopPreview() => call('stopPreview', null);
  @override
  Future<void> startRecording() => call('record', null);
  @override
  Future<RecordingResult> stopRecording() => call('finish', movie);
  @override
  Future<void> disposeRecorder() => call('reset', null);
  @override
  Future<void> startTestTimer() => call('startTimer', null);
  @override
  Future<void> stopTestTimer() => call('stopTimer', null);
  @override
  Future<String> getNativeVersion() => call('version', '1.2.3');
  @override
  Future<SystemInformation> getSystemInformation() => call(
    'information',
    SystemInformation(
      macOSVersion: '26',
      deviceName: 'Mac',
      processorArchitecture: 'arm64',
      availableDisplayCount: 1,
    ),
  );
  @override
  Future<RecorderPermissions> checkPermissions() async => RecorderPermissions(
    camera: PermissionStatus.granted,
    microphone: PermissionStatus.granted,
    screenRecording: PermissionStatus.granted,
  );
  @override
  Future<DeviceInventory> refreshDevices() async =>
      DeviceInventory(cameras: [], microphones: [], displays: [], windows: []);
}

class FakeProjects extends Fake implements ProjectApi {
  @override
  Future<String> preferences() async => '{}';
  @override
  Future<String> storage(FolderAction action) async => '{}';
  @override
  Future<List<String>> projects() async => [];
}

class FakeCapabilities extends Fake implements PlatformCapabilitiesService {
  @override
  Future<PlatformCapabilities> detect() async => current();
  @override
  PlatformCapabilities current() =>
      NativePlatformCapabilitiesService().current();
}

ProviderContainer containerWith(RecorderHostApi host) {
  final capabilities = FakeCapabilities();
  return ProviderContainer.test(
    overrides: [
      platformBundleProvider.overrideWithValue(
        RECeditPlatformBundle(
          capabilitiesService: capabilities,
          capabilities: capabilities.current(),
          recorderApi: host,
          projectApi: FakeProjects(),
          transportFactory: null,
        ),
      ),
    ],
  );
}

Future<void> settle() => Future<void>.delayed(Duration.zero);

/// Sends an event as the native code does. Returns whether anyone received it.
Future<bool> event(String name, Object argument) async {
  ByteData? reply;
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        'dev.flutter.pigeon.recedit.RecorderFlutterApi.$name',
        RecorderFlutterApi.pigeonChannelCodec.encodeMessage([argument]),
        (data) => reply = data,
      );
  return reply != null;
}

Future<bool> changeTo(RecorderState state) =>
    event('onRecordingStateChanged', state);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RecordingNotifier', () {
    /// A container after the first restore.
    Future<ProviderContainer> restored(FakeRecorder host) async {
      final container = containerWith(host);
      container.read(recordingProvider);
      await settle();
      return container;
    }

    test('keeps an event that arrives during a command', () async {
      final host = FakeRecorder();
      final container = await restored(host);
      host.gates['preview'] = Completer();
      final preview = container
          .read(recordingProvider.notifier)
          .preview(configuration);
      expect(container.read(recordingProvider).changing, isTrue);
      await changeTo(RecorderState.previewing);
      await event('onMicrophoneLevelChanged', 0.5);
      host.gates['preview']!.complete();
      await preview;
      final recording = container.read(recordingProvider);
      expect(recording.state, RecorderState.previewing);
      expect(recording.level, 0.5);
      expect(recording.textureId, 7);
      expect(recording.changing, isFalse);
    });

    test('runs one command at a time', () async {
      final host = FakeRecorder();
      final container = await restored(host);
      final notifier = container.read(recordingProvider.notifier);
      host.gates['record'] = Completer();
      final record = notifier.record();
      await notifier.stopPreview();
      expect(host.count('stopPreview'), 0);
      host.gates['record']!.complete();
      await record;
      await notifier.stopPreview();
      expect(host.count('stopPreview'), 1);
    });

    test('a native problem wins over the error of the command', () async {
      final host = FakeRecorder();
      final container = await restored(host);
      final notifier = container.read(recordingProvider.notifier);
      host.failures['record'] = StateError('command failed');

      await notifier.record();
      expect(
        container.read(recordingProvider).problem,
        contains('command failed'),
      );

      host.gates['record'] = Completer();
      final record = notifier.record();
      // The next command clears the old problem at once.
      expect(container.read(recordingProvider).problem, isNull);
      await event(
        'onRecordingError',
        RecordingError(message: 'Disk full', stage: RecorderState.recording),
      );
      host.gates['record']!.complete();
      await record;
      expect(container.read(recordingProvider).problem, 'Disk full');
      expect(container.read(recordingProvider).changing, isFalse);
    });

    test('the end of a session and a reset clear the preview', () async {
      final host = FakeRecorder();
      final container = await restored(host);
      final notifier = container.read(recordingProvider.notifier);
      await event('onPreviewReady', 9);
      await event('onMicrophoneLevelChanged', 0.5);
      await changeTo(RecorderState.failed);
      expect(container.read(recordingProvider).textureId, isNull);
      expect(container.read(recordingProvider).level, 0);

      await notifier.preview(configuration);
      await notifier.finish();
      expect(container.read(recordingProvider).movie, movie);
      expect(container.read(recordingProvider).textureId, 7);
      await notifier.reset();
      expect(container.read(recordingProvider).movie, isNull);
      expect(container.read(recordingProvider).textureId, isNull);
      expect(container.read(recordingProvider).durationMs, 0);
    });

    test('restores a running preview', () async {
      final container = await restored(FakeRecorder(RecorderState.previewing));
      final recording = container.read(recordingProvider);
      expect(recording.state, RecorderState.previewing);
      expect(recording.textureId, 7);
      expect(recording.durationMs, 4200);
      expect(recording.movie, isNull);
    });

    test('restores into playback only together with the movie', () async {
      final host = FakeRecorder(RecorderState.playback);
      host.gates['movie'] = Completer();
      final container = containerWith(host);
      final seen = <RecordingState>[];
      container.listen(recordingProvider, (_, next) => seen.add(next));
      container.listen(sessionStateProvider, (_, _) {});
      await settle();
      expect(host.count('movie'), 1);
      expect(seen, isEmpty);
      expect(container.read(sessionStateProvider), SessionState.idle);

      host.gates['movie']!.complete();
      await settle();
      expect(seen.single.state, RecorderState.playback);
      expect(seen.single.movie, movie);
      expect(container.read(sessionStateProvider), SessionState.playback);
    });

    test('an event while the movie loads is kept', () async {
      final host = FakeRecorder(RecorderState.playback);
      host.gates['movie'] = Completer();
      final container = containerWith(host);
      container.read(recordingProvider);
      await settle();
      await changeTo(RecorderState.failed);
      host.gates['movie']!.complete();
      await settle();
      expect(container.read(recordingProvider).state, RecorderState.failed);
      expect(container.read(recordingProvider).movie, movie);
    });

    test('the restore gives way to a command', () async {
      final host = FakeRecorder(RecorderState.playback);
      host.gates['status'] = Completer();
      host.gates['preview'] = Completer();
      final container = await restored(host);
      final preview = container
          .read(recordingProvider.notifier)
          .preview(configuration);
      host.gates['status']!.complete();
      await settle();
      host.gates['preview']!.complete();
      await preview;
      expect(container.read(recordingProvider).state, RecorderState.idle);
      expect(host.count('movie'), 0);
    });

    test('a failed restore is not a problem for the user', () async {
      final host = FakeRecorder();
      host.failures['status'] = StateError('no status');
      final container = await restored(host);
      expect(container.read(recordingProvider).problem, isNull);
      expect(container.read(recordingProvider).state, RecorderState.idle);
    });

    for (final fails in [false, true]) {
      test(
        'closing during a ${fails ? 'failing ' : ''}command is safe',
        () async {
          final host = FakeRecorder();
          final container = await restored(host);
          final notifier = container.read(recordingProvider.notifier);
          host.gates['finish'] = Completer();
          if (fails) host.failures['finish'] = StateError('closed');
          final finish = notifier.finish();
          container.dispose();
          host.gates['finish']!.complete();
          await finish;
          await notifier.record();
          expect(host.count('record'), 0);
        },
      );
    }
  });

  group('DeveloperNotifier', () {
    Future<ProviderContainer> open(FakeRecorder host) async {
      final container = containerWith(host);
      container.read(recordingProvider);
      await settle();
      return container;
    }

    test('receives ticks only while the timer runs', () async {
      final host = FakeRecorder();
      final container = await open(host);
      final notifier = container.read(developerProvider.notifier);
      await event('onTimerTick', 3);
      expect(container.read(developerProvider).tick, 0);
      await notifier.start();
      await event('onTimerTick', 4);
      expect(container.read(developerProvider).tick, 4);
      await notifier.stop();
      await event('onTimerTick', 5);
      expect(container.read(developerProvider).tick, 4);
      await notifier.start();
      expect(container.read(developerProvider).tick, 0);
    });

    test(
      'a native error stops the timer, also before the panel opens',
      () async {
        final host = FakeRecorder();
        final container = await open(host);
        await event('onNativeError', 'early');
        expect(container.read(developerProvider).error, 'early');
        await container.read(developerProvider.notifier).start();
        expect(container.read(developerProvider).error, isNull);
        expect(container.read(developerProvider).running, isTrue);
        await event('onNativeError', 'late');
        expect(container.read(developerProvider).error, 'late');
        expect(container.read(developerProvider).running, isFalse);
        // It is not a problem of the recording.
        expect(container.read(recordingProvider).problem, isNull);
      },
    );

    test('loads the information and reports a failure', () async {
      final host = FakeRecorder();
      final container = await open(host);
      final notifier = container.read(developerProvider.notifier);
      await notifier.loadInformation();
      expect(container.read(developerProvider).information!.deviceName, 'Mac');
      expect(container.read(developerProvider).nativeVersion, '1.2.3');
      host.failures['startTimer'] = StateError('no timer');
      await notifier.start();
      final developer = container.read(developerProvider);
      expect(developer.error, contains('no timer'));
      expect(developer.running, isFalse);
      expect(developer.busy, isFalse);
      expect(developer.information, isNotNull);
    });

    test('closing disconnects the events and stops a running timer', () async {
      final host = FakeRecorder();
      final container = await open(host);
      await container.read(developerProvider.notifier).start();
      expect(await event('onTimerTick', 1), isTrue);
      expect(await event('onMicrophoneLevelChanged', 0.1), isTrue);
      container.dispose();
      expect(host.count('stopTimer'), 1);
      expect(await event('onTimerTick', 2), isFalse);
      expect(await event('onNativeError', 'gone'), isFalse);
      expect(await event('onMicrophoneLevelChanged', 0.2), isFalse);
    });

    test('closing while the timer starts stops it', () async {
      final host = FakeRecorder();
      final container = await open(host);
      host.gates['startTimer'] = Completer();
      final start = container.read(developerProvider.notifier).start();
      container.dispose();
      expect(host.count('stopTimer'), 1);
      host.gates['startTimer']!.complete();
      await start;
    });

    test('closing without a timer stops nothing', () async {
      final host = FakeRecorder();
      final container = await open(host);
      container.read(developerProvider);
      container.dispose();
      expect(host.count('stopTimer'), 0);
    });
  });

  // These use only the screen, the events and the host calls.
  group('StudioScreen', () {
    late GlobalKey<NavigatorState> navigator;

    Future<ProviderContainer> start(
      WidgetTester tester,
      FakeRecorder host,
    ) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      navigator = GlobalKey();
      final container = containerWith(host);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            navigatorKey: navigator,
            theme: desktopTheme(),
            home: const SizedBox(),
          ),
        ),
      );
      return container;
    }

    Future<void> openStudio(
      WidgetTester tester, {
      bool returnAsset = false,
      void Function(Object? result)? closed,
    }) async {
      unawaited(
        navigator.currentState!
            .push(
              MaterialPageRoute<Object>(
                builder: (_) => StudioScreen(returnAssetOnFinish: returnAsset),
              ),
            )
            .then((result) => closed?.call(result)),
      );
      await tester.pumpAndSettle();
    }

    /// The widgets that [change] rebuilds.
    Future<List<Type>> rebuilt(
      WidgetTester tester,
      Future<Object?> Function() change,
    ) async {
      final types = <Type>[];
      await change();
      debugOnRebuildDirtyWidget = (element, _) =>
          types.add(element.widget.runtimeType);
      await tester.pump();
      debugOnRebuildDirtyWidget = null;
      return types;
    }

    double level(WidgetTester tester) => tester
        .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
        .value!;

    testWidgets('the level and the time move without rebuilding the studio', (
      tester,
    ) async {
      await start(tester, FakeRecorder());
      await openStudio(tester);

      // The check itself works: a new state does rebuild the studio.
      expect(
        await rebuilt(tester, () => changeTo(RecorderState.recording)),
        contains(StudioScreen),
      );

      var types = await rebuilt(
        tester,
        () => event('onMicrophoneLevelChanged', 0.5),
      );
      expect(types, isNotEmpty);
      expect(types, isNot(contains(StudioScreen)));
      expect(level(tester), 0.5);

      types = await rebuilt(
        tester,
        () => event('onRecordingDurationChanged', 65000),
      );
      expect(types, isNot(contains(StudioScreen)));
      expect(find.textContaining(timestamp(65000)), findsNWidgets(2));
      expect(level(tester), 0.5);
    });

    testWidgets('a finished recording closes the studio once', (tester) async {
      final host = FakeRecorder();
      await start(tester, host);
      Object? result;
      await openStudio(
        tester,
        returnAsset: true,
        closed: (value) => result = value,
      );
      await changeTo(RecorderState.recording);
      await tester.pump();

      host.gates['finish'] = Completer();
      await tester.tap(find.text('Stop recording'));
      await tester.pump();
      await changeTo(RecorderState.finalizing);
      await event('onRecordingCompleted', movie);
      await changeTo(RecorderState.playback);
      await tester.pump();
      // The movie is there, but the command still runs.
      expect(find.byType(StudioScreen), findsOneWidget);
      expect(host.count('reset'), 0);

      host.gates['finish']!.complete();
      await tester.pump();
      await tester.pump();
      await changeTo(RecorderState.idle);
      await tester.pumpAndSettle();
      expect(host.count('reset'), 1);
      expect(find.byType(StudioScreen), findsNothing);
      expect(result, isA<StudioCaptureResult>());
      expect((result! as StudioCaptureResult).assetId, 'asset-1');
      expect((result! as StudioCaptureResult).projectId, 'project-1');
    });

    testWidgets('a restored playback closes the studio once, with its movie', (
      tester,
    ) async {
      final host = FakeRecorder(RecorderState.playback);
      host.gates['movie'] = Completer();
      await start(tester, host);
      Object? result;
      await openStudio(tester, closed: (value) => result = value);
      // Until the movie is here, the studio looks idle.
      expect(find.text('Saving project…'), findsNothing);
      expect(find.byTooltip('Developer tools'), findsOneWidget);
      expect(host.count('reset'), 0);

      host.gates['movie']!.complete();
      await tester.pumpAndSettle();
      expect(host.count('reset'), 1);
      expect(result, 'project-1');
    });

    testWidgets('opening again shows the same recorder, asked only once', (
      tester,
    ) async {
      final host = FakeRecorder();
      await start(tester, host);
      await openStudio(tester);
      await event('onDeviceDisconnected', 'Camera unplugged');
      await tester.pump();
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.byType(StudioScreen), findsNothing);

      // Events still arrive while the studio is closed.
      expect(await changeTo(RecorderState.failed), isTrue);
      await openStudio(tester);
      expect(find.text('Camera unplugged'), findsOneWidget);
      expect(find.text('Return to setup'), findsOneWidget);
      expect(host.count('status'), 1);
    });

    testWidgets('the timer goes on when the developer panel closes', (
      tester,
    ) async {
      final host = FakeRecorder();
      await start(tester, host);
      await openStudio(tester);
      await tester.tap(find.byTooltip('Developer tools'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start timer'));
      await tester.pump();
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      await event('onTimerTick', 12);
      expect(host.count('stopTimer'), 0);

      await tester.tap(find.byTooltip('Developer tools'));
      await tester.pumpAndSettle();
      expect(find.text('Timer tick · 12'), findsOneWidget);
      await tester.tap(find.text('Stop timer'));
      await tester.pumpAndSettle();
      expect(host.count('stopTimer'), 1);
    });

    testWidgets('MCP gets the state after its command, also when the studio '
        'has closed', (tester) async {
      final host = FakeRecorder();
      final container = await start(tester, host);
      await openStudio(tester);
      await changeTo(RecorderState.previewing);
      await tester.pumpAndSettle();
      final remote = container.read(mcpProvider.notifier).service.recorder!;
      host.gates['stopPreview'] = Completer();
      final result = remote('stop_preview', {});
      await changeTo(RecorderState.idle);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.byType(StudioScreen), findsNothing);
      host.gates['stopPreview']!.complete();
      expect((await result)['status'], 'idle');
    });
  });
}
