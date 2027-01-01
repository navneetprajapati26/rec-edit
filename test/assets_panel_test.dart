import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/platform/native_backend.dart';
import 'package:recedit/core/platform/platform_selection.dart';
import 'package:recedit/core/theme/desktop.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/presentation/widgets/assets_panel.dart';
import 'package:recedit/features/library/presentation/screens/library_screen.dart';
import 'package:recedit/features/setup/presentation/controllers/setup_controller.dart';
import 'package:recedit/features/studio/presentation/controllers/recording_controller.dart';
import 'package:recedit/generated/recorder.g.dart';

class _FakeProjectApi extends Fake implements ProjectApi {
  final List<(String, String, int)> thumbnailCalls = [];
  final List<(String, String)> revealCalls = [];
  final List<(String, String)> previewOpens = [];
  final List<(String, double)> previewCommands = [];
  int previewCloses = 0;

  @override
  Future<String> openAssetPreview(String projectId, String assetId) async {
    previewOpens.add((projectId, assetId));
    return '{"textureId":42,"durationMs":12000,"width":1920,"height":1080,"hasVideo":true,"hasAudio":true,"positionMs":0,"playing":true,"muted":false,"volume":1.0}';
  }

  @override
  Future<void> assetPreviewCommand(String action, double value) async {
    previewCommands.add((action, value));
  }

  @override
  Future<String> assetPreviewStatus() async =>
      '{"positionMs":1000,"durationMs":12000,"playing":true,"muted":false,"volume":1.0,"ended":false,"error":""}';

  @override
  Future<void> closeAssetPreview() async {
    previewCloses++;
  }

  @override
  Future<String?> getAssetThumbnail(
    String projectId,
    String assetId,
    int timeMs,
  ) async {
    thumbnailCalls.add((projectId, assetId, timeMs));
    return null;
  }

  @override
  Future<void> revealAsset(String projectId, String assetId) async {
    revealCalls.add((projectId, assetId));
  }
}

class _FakeRecorderHostApi extends Fake implements RecorderHostApi {
  @override
  Future<DeviceInventory> refreshDevices() async => DeviceInventory(
    cameras: [],
    microphones: [],
    displays: [],
    windows: [],
  );

  @override
  Future<RecorderPermissions> checkPermissions() async => RecorderPermissions(
    camera: PermissionStatus.granted,
    microphone: PermissionStatus.granted,
    screenRecording: PermissionStatus.granted,
  );
}

Json _asset({
  required String id,
  required String kind,
  required String label,
  int durationMs = 5000,
  int width = 1920,
  int height = 1080,
  String? relativeMediaPath,
  String? prompt,
}) => {
  'id': id,
  'kind': kind,
  'label': label,
  'relativeMediaPath': kind == 'ai_placeholder'
      ? null
      : (relativeMediaPath ?? 'Media/Assets/$id.mov'),
  'mediaDurationMs': durationMs,
  'width': width,
  'height': height,
  'fps': 30.0,
  'origin': kind == 'ai_placeholder'
      ? 'placeholder'
      : (kind == 'ai_video'
            ? 'ai_generated'
            : (kind == 'imported_video' ? 'imported' : 'recorded')),
  if (prompt != null) 'metadata': {'prompt': prompt},
};

Widget _wrap(Widget child) => MaterialApp(
  theme: desktopTheme(),
  home: Scaffold(
    body: SizedBox(width: 420, height: 800, child: child),
  ),
);

void main() {
  group('workspace helpers', () {
    test('formatShortMs formats seconds, minutes, and hours', () {
      expect(formatShortMs(0), '0:00');
      expect(formatShortMs(-500), '0:00');
      expect(formatShortMs(8000), '0:08');
      expect(formatShortMs(83000), '1:23');
      expect(formatShortMs(3725000), '1:02:05');
    });

    test('extractCreatedProjectId supports raw UUID and JSON object', () {
      expect(
        extractCreatedProjectId('  proj-123  '),
        'proj-123',
      );
      expect(
        extractCreatedProjectId('{"id":"proj-json-456","name":"Demo"}'),
        'proj-json-456',
      );
    });
  });

  group('StudioCaptureResult', () {
    test('maps CaptureMode wire strings and serializes JSON', () {
      const screenCam = StudioCaptureResult(
        projectId: 'p1',
        assetId: 'a1',
        captureMode: CaptureMode.screenCamera,
        durationMs: 12000,
        path: '/tmp/a1.mov',
      );
      expect(screenCam.captureModeWire, 'screen_camera');
      expect(screenCam.toJson(), {
        'projectId': 'p1',
        'assetId': 'a1',
        'captureMode': 'screen_camera',
        'durationMs': 12000,
        'path': '/tmp/a1.mov',
      });

      const screenOnly = StudioCaptureResult(
        projectId: 'p1',
        assetId: 'a2',
        captureMode: CaptureMode.screenOnly,
        durationMs: 4000,
      );
      expect(screenOnly.captureModeWire, 'screen_only');

      const camOnly = StudioCaptureResult(
        projectId: 'p1',
        assetId: 'a3',
        captureMode: CaptureMode.cameraOnly,
        durationMs: 6500,
      );
      expect(camOnly.captureModeWire, 'camera_only');
    });
  });

  group('SetupController capture modes', () {
    /// The setup provider, kept alive, after its first load.
    Future<ProviderContainer> loadedSetup() async {
      final capabilities = NativePlatformCapabilitiesService();
      final container = ProviderContainer.test(
        overrides: [
          platformBundleProvider.overrideWithValue(
            RECeditPlatformBundle(
              capabilitiesService: capabilities,
              capabilities: capabilities.current(),
              recorderApi: _FakeRecorderHostApi(),
              projectApi: _FakeProjectApi(),
              transportFactory: null,
            ),
          ),
        ],
      );
      container.listen(setupProvider, (_, _) {});
      await pumpEventQueue();
      return container;
    }

    test('screenOnly builds config without cameraId', () async {
      final container = await loadedSetup();
      final ctrl = container.read(setupProvider.notifier);
      ctrl.select('Microphone', 'mic-1');
      ctrl.select('Display', 'disp-1');
      ctrl.setCaptureMode(CaptureMode.screenCamera);
      expect(container.read(setupProvider).configuration, isNull);

      ctrl.setCaptureMode(CaptureMode.screenOnly);
      final config = container.read(setupProvider).configuration;
      expect(config, isNotNull);
      expect(config!.captureMode, CaptureMode.screenOnly);
      expect(config.cameraId, '');
      expect(config.microphoneId, 'mic-1');
      expect(config.sourceId, 'disp-1');
      expect(config.kind, SourceKind.display);
    });

    test('cameraOnly builds config without display/window source', () async {
      final container = await loadedSetup();
      final ctrl = container.read(setupProvider.notifier);
      ctrl.select('Camera', 'cam-1');
      ctrl.select('Microphone', 'mic-1');
      ctrl.setCaptureMode(CaptureMode.cameraOnly);
      final config = container.read(setupProvider).configuration;
      expect(config, isNotNull);
      expect(config!.captureMode, CaptureMode.cameraOnly);
      expect(config.cameraId, 'cam-1');
      expect(config.sourceId, '');
    });
  });

  group('AssetsPanel', () {
    testWidgets('shows empty state with quick creation actions', (
      tester,
    ) async {
      final api = _FakeProjectApi();
      var createAiCalls = 0;
      var importCalls = 0;
      CaptureMode? recordScreenMode;

      await tester.pumpWidget(
        _wrap(
          AssetsPanel(
            projectId: 'proj-1',
            api: api,
            assets: const [],
            clips: const [],
            supportsMultiClip: true,
            supportsRevealInFileManager: true,
            onAddAtPlayhead: (_) {},
            onAppendToEnd: (_) {},
            onRenameAsset: (_, _) {},
            onDeleteAsset: (_) async {},
            onCopyAiPrompt: (_) {},
            onCreateAiSlot: () => createAiCalls++,
            onRecordScreen: (mode) async => recordScreenMode = mode,
            onRecordCamera: () async {},
            onImportMedia: () async => importCalls++,
          ),
        ),
      );

      expect(find.text('No assets in this project yet'), findsOneWidget);
      expect(find.byTooltip('Filter 0 assets'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '+ Record Screen'));
      await tester.pump();
      expect(recordScreenMode, CaptureMode.screenCamera);

      await tester.tap(find.widgetWithText(OutlinedButton, '+ AI Clip Slot').last);
      await tester.pump();
      expect(createAiCalls, 1);

      await tester.tap(find.widgetWithText(OutlinedButton, '+ Import Media').last);
      await tester.pump();
      expect(importCalls, 1);
    });

    testWidgets('renders all asset kinds, usage badges, and Draggable cards', (
      tester,
    ) async {
      final api = _FakeProjectApi();
      final assets = [
        _asset(id: 'a1', kind: 'ai_video', label: 'Intro Animation'),
        _asset(id: 'a2', kind: 'ai_placeholder', label: 'Outro Slot', durationMs: 7000),
        _asset(id: 'a3', kind: 'screen_only', label: 'Terminal Demo', durationMs: 12000),
        _asset(id: 'a4', kind: 'camera_only', label: 'Talking Head', durationMs: 8000),
        _asset(id: 'a5', kind: 'screen_camera', label: 'Full Walkthrough'),
        _asset(id: 'a6', kind: 'imported_video', label: 'Stock B-Roll'),
        _asset(id: 'a7', kind: 'flattened_legacy', label: 'Old Recording'),
      ];
      final clips = [
        {'id': 'c1', 'assetId': 'a1'},
        {'id': 'c2', 'assetId': 'a1'},
        {'id': 'c3', 'assetId': 'a3'},
      ];

      await tester.pumpWidget(
        _wrap(
          AssetsPanel(
            projectId: 'proj-1',
            api: api,
            assets: assets,
            clips: clips,
            supportsMultiClip: true,
            supportsRevealInFileManager: true,
            onAddAtPlayhead: (_) {},
            onAppendToEnd: (_) {},
            onRenameAsset: (_, _) {},
            onDeleteAsset: (_) async {},
            onCopyAiPrompt: (_) {},
            onCreateAiSlot: () {},
            onRecordScreen: (_) async {},
            onRecordCamera: () async {},
            onImportMedia: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Filter 7 assets'), findsOneWidget);
      expect(find.text('AI'), findsOneWidget);
      expect(find.text('AI Slot'), findsOneWidget);
      expect(find.text('Screen'), findsOneWidget);
      expect(find.text('Used ×2'), findsOneWidget);
      expect(find.text('Used ×1'), findsOneWidget);
      expect(find.text('Unused'), findsWidgets);
      expect(find.byType(Draggable<Json>), findsWidgets);

      // Verify remaining kind badges render when scrolled into view.
      await tester.drag(find.byType(ListView), const Offset(0, -350));
      await tester.pumpAndSettle();
      expect(find.text('Cam'), findsOneWidget);
      expect(find.text('Screen+Cam'), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(find.text('Imported'), findsOneWidget);
      expect(find.text('Legacy'), findsOneWidget);

      // Lazy thumbnail calls happen for non-placeholder assets only.
      expect(
        api.thumbnailCalls.any((c) => c.$2 == 'a2'),
        isFalse,
      );
      expect(
        api.thumbnailCalls.any((c) => c.$2 == 'a1' && c.$1 == 'proj-1'),
        isTrue,
      );
    });

    testWidgets('filters assets by query and clears filter', (tester) async {
      final api = _FakeProjectApi();
      final assets = [
        _asset(id: 'a1', kind: 'screen_only', label: 'IDE Demo'),
        _asset(id: 'a2', kind: 'ai_placeholder', label: 'Diagram Slot', prompt: 'server flow'),
      ];

      await tester.pumpWidget(
        _wrap(
          AssetsPanel(
            projectId: 'proj-1',
            api: api,
            assets: assets,
            clips: const [],
            supportsMultiClip: true,
            supportsRevealInFileManager: false,
            onAddAtPlayhead: (_) {},
            onAppendToEnd: (_) {},
            onRenameAsset: (_, _) {},
            onDeleteAsset: (_) async {},
            onCopyAiPrompt: (_) {},
            onCreateAiSlot: () {},
            onRecordScreen: (_) async {},
            onRecordCamera: () async {},
            onImportMedia: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'diagram');
      await tester.pumpAndSettle();
      expect(find.text('IDE Demo'), findsNothing);
      expect(find.text('Diagram Slot'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'nonexistent');
      await tester.pumpAndSettle();
      expect(find.text('No matching assets'), findsOneWidget);

      await tester.tap(find.text('Clear filter'));
      await tester.pumpAndSettle();
      expect(find.text('IDE Demo'), findsOneWidget);
      expect(find.text('Diagram Slot'), findsOneWidget);
    });

    testWidgets('the controls leave the room to the assets', (tester) async {
      await tester.pumpWidget(
        _wrap(
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 230,
              height: 260,
              child: AssetsPanel(
                projectId: 'proj-1',
                api: _FakeProjectApi(),
                assets: [_asset(id: 'a', kind: 'screen_only', label: 'Take')],
                clips: const [],
                supportsMultiClip: true,
                supportsRevealInFileManager: true,
                onAddAtPlayhead: (_) {},
                onAppendToEnd: (_) {},
                onRenameAsset: (_, _) {},
                onDeleteAsset: (_) async {},
                onCopyAiPrompt: (_) {},
                onCreateAiSlot: () {},
                onRecordScreen: (_) async {},
                onRecordCamera: () async {},
                onImportMedia: () async {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final top = tester.getTopLeft(find.byType(AssetsPanel)).dy;
      expect(tester.getTopLeft(find.byType(ListView)).dy - top, lessThan(56));
      expect(find.byTooltip('Filter 1 asset'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('disables creation actions honestly when unsupported', (
      tester,
    ) async {
      final api = _FakeProjectApi();
      await tester.pumpWidget(
        _wrap(
          AssetsPanel(
            projectId: 'proj-1',
            api: api,
            assets: const [],
            clips: const [],
            supportsMultiClip: false,
            supportsRevealInFileManager: false,
            onAddAtPlayhead: (_) {},
            onAppendToEnd: (_) {},
            onRenameAsset: (_, _) {},
            onDeleteAsset: (_) async {},
            onCopyAiPrompt: (_) {},
            onCreateAiSlot: () {},
            onRecordScreen: (_) async {},
            onRecordCamera: () async {},
            onImportMedia: () async {},
          ),
        ),
      );

      expect(
        find.text(
          'Multi-clip creation is available on macOS. You can still inspect existing assets.',
        ),
        findsOneWidget,
      );
      final aiBtn = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, '+ AI Clip Slot').first,
      );
      expect(aiBtn.onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('add-asset-menu')));
      await tester.pumpAndSettle();
      expect(find.text('Import media'), findsNothing);
    });

    testWidgets('invokes card, record menu, rename, reveal, and delete flows', (
      tester,
    ) async {
      final api = _FakeProjectApi();
      Json? addedAtPlayhead;
      Json? appended;
      Json? copiedPrompt;
      (String, String)? renamed;
      String? deleted;
      String? revealed;
      CaptureMode? recordedScreenMode;

      final unusedAsset = _asset(
        id: 'a-unused',
        kind: 'screen_only',
        label: 'Unused Take',
      );
      final usedAsset = _asset(
        id: 'a-used',
        kind: 'camera_only',
        label: 'Used Take',
      );

      await tester.pumpWidget(
        _wrap(
          AssetsPanel(
            projectId: 'proj-1',
            api: api,
            assets: [unusedAsset, usedAsset],
            clips: const [
              {'id': 'c1', 'assetId': 'a-used'},
            ],
            supportsMultiClip: true,
            supportsRevealInFileManager: true,
            onAddAtPlayhead: (a) => addedAtPlayhead = a,
            onAppendToEnd: (a) => appended = a,
            onRenameAsset: (id, label) => renamed = (id, label),
            onDeleteAsset: (id) async => deleted = id,
            onCopyAiPrompt: (a) => copiedPrompt = a,
            onCreateAiSlot: () {},
            onRecordScreen: (mode) async => recordedScreenMode = mode,
            onRecordCamera: () async {},
            onImportMedia: () async {},
            onRevealAsset: (id) async => revealed = id,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The Add menu records the screen alone.
      await tester.tap(find.byKey(const ValueKey('add-asset-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Record screen only'));
      await tester.pumpAndSettle();
      expect(recordedScreenMode, CaptureMode.screenOnly);

      // Card buttons.
      await tester.tap(find.text('Add at playhead').first);
      expect(addedAtPlayhead?['id'], 'a-unused');
      await tester.tap(find.text('Append').first);
      expect(appended?['id'], 'a-unused');
      await tester.tap(find.byTooltip('Copy AI Prompt').first);
      expect(copiedPrompt?['id'], 'a-unused');

      // Overflow menu: Rename.
      await tester.tap(find.byTooltip('Asset actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Renamed Take');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(renamed, ('a-unused', 'Renamed Take'));

      // Overflow menu: Reveal in Finder.
      await tester.tap(find.byTooltip('Asset actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reveal in Finder'));
      await tester.pumpAndSettle();
      expect(revealed, 'a-unused');

      // Overflow menu: Remove from project (unused) confirms before deleting.
      await tester.tap(find.byTooltip('Asset actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from project'));
      await tester.pumpAndSettle();
      expect(find.text('Remove from project?'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(deleted, 'a-unused');

      // Overflow menu for used asset disables delete.
      await tester.tap(find.byTooltip('Asset actions').last);
      await tester.pumpAndSettle();
      final deleteItem = tester.widget<PopupMenuItem<Object?>>(
        find.byWidgetPredicate(
          (w) =>
              w is PopupMenuItem &&
              w.child is Text &&
              (w.child as Text).data == 'Remove from project (in use)',
        ),
      );
      expect(deleteItem.enabled, isFalse);
    });
  });

  group('Dialogs', () {
    testWidgets('showCreateAiPlaceholderDialog returns validated draft', (
      tester,
    ) async {
      AiPlaceholderDraft? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: desktopTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await showCreateAiPlaceholderDialog(
                    context,
                    defaultWidth: 1280,
                    defaultHeight: 720,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Slot label'),
        'Architecture Intro',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Duration (seconds)'),
        '6.5',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'AI prompt (optional)'),
        'Animated diagram',
      );
      await tester.tap(find.text('Create Slot'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.label, 'Architecture Intro');
      expect(result!.durationMs, 6500);
      expect(result!.width, 1280);
      expect(result!.height, 720);
      expect(result!.prompt, 'Animated diagram');
    });

    testWidgets('showCreateAiPlaceholderDialog rejects 0.1s and accepts 0.5s', (
      tester,
    ) async {
      AiPlaceholderDraft? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: desktopTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await showCreateAiPlaceholderDialog(
                    context,
                    defaultWidth: 1920,
                    defaultHeight: 1080,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Slot label'),
        'Too Short Slot',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Duration (seconds)'),
        '0.1',
      );
      await tester.tap(find.text('Create Slot'));
      await tester.pumpAndSettle();

      // Must reject with validation error instead of silently clamping to 500 ms.
      expect(
        find.text('Duration must be between 0.5 and 600 seconds.'),
        findsOneWidget,
      );
      expect(result, isNull);

      // 0.5 seconds is accepted as 500 ms.
      await tester.enterText(
        find.widgetWithText(TextField, 'Duration (seconds)'),
        '0.5',
      );
      await tester.tap(find.text('Create Slot'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.durationMs, 500);
    });

    testWidgets('showNewProjectDialog returns selected quick-start mode', (
      tester,
    ) async {
      NewProjectChoice? choice;
      await tester.pumpWidget(
        MaterialApp(
          theme: desktopTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  choice = await showNewProjectDialog(context);
                },
                child: const Text('New'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Episode 10');
      await tester.tap(find.text('Start with AI Placeholder'));
      await tester.pump();
      await tester.tap(find.text('Create Project'));
      await tester.pumpAndSettle();

      expect(choice, isNotNull);
      expect(choice!.name, 'Episode 10');
      expect(choice!.quickStart, NewProjectQuickStart.aiPlaceholder);
    });

    testWidgets('showNewProjectDialog disables creation when unsupported', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: desktopTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showNewProjectDialog(
                  context,
                  supportsMultiClip: false,
                  unavailableReason: 'Available on macOS only.',
                ),
                child: const Text('New'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();
      expect(find.text('Available on macOS only.'), findsOneWidget);
      final createBtn = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Create Project'),
      );
      expect(createBtn.onPressed, isNull);
    });

    testWidgets('showAssetVideoPreviewDialog renders scrubbable preview and metadata', (
      tester,
    ) async {
      final api = _FakeProjectApi();
      final asset = <String, dynamic>{
        'id': '22222222-2222-4222-8222-222222222010',
        'kind': 'screen_camera',
        'label': 'Walkthrough Take',
        'relativeMediaPath': 'Media/Assets/walkthrough.mov',
        'mediaDurationMs': 12000,
        'width': 1920,
        'height': 1080,
        'fps': 30.0,
        'channels': 2,
      };
      var added = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: desktopTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showAssetVideoPreviewDialog(
                  context,
                  api: api,
                  projectId: '11111111-1111-4111-8111-111111111111',
                  asset: asset,
                  onAddAtPlayhead: () => added = true,
                ),
                child: const Text('Open preview'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open preview'));
      await tester.pumpAndSettle();

      expect(find.text('Walkthrough Take'), findsOneWidget);
      expect(find.byTooltip('Pause preview'), findsOneWidget);
      expect(find.byTooltip('Mute audio'), findsOneWidget);
      expect(find.byType(Texture), findsOneWidget);
      expect(find.text('1920×1080'), findsOneWidget);
      expect(find.text('30 fps'), findsOneWidget);
      expect(find.text('Audio enabled'), findsOneWidget);
      expect(find.text('Media/Assets/walkthrough.mov'), findsOneWidget);
      expect(api.previewOpens, hasLength(1));

      await tester.tap(find.byTooltip('Mute audio'));
      await tester.pump();
      expect(api.previewCommands.any((c) => c.$1 == 'mute' && c.$2 == 1), isTrue);

      await tester.tap(find.text('Add to timeline'));
      await tester.pumpAndSettle();
      expect(added, isTrue);
      expect(api.previewCloses, 1);
    });

    testWidgets('showAssetImagePreviewDialog renders static image preview and metadata', (
      tester,
    ) async {
      final api = _FakeProjectApi();
      final asset = <String, dynamic>{
        'id': '22222222-2222-4222-8222-222222222011',
        'kind': 'image',
        'label': 'Chapter 2 Intro',
        'relativeMediaPath': 'Media/Assets/chapter2.png',
        'mediaDurationMs': 300000,
        'width': 1920,
        'height': 1080,
        'fps': 30.0,
        'channels': 0,
      };
      var added = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: desktopTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showAssetImagePreviewDialog(
                  context,
                  api: api,
                  projectId: '11111111-1111-4111-8111-111111111111',
                  asset: asset,
                  onAddAtPlayhead: () => added = true,
                ),
                child: const Text('Open image'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open image'));
      await tester.pumpAndSettle();

      expect(find.text('Chapter 2 Intro'), findsOneWidget);
      expect(find.text('Image · Static'), findsOneWidget);
      expect(find.text('1920×1080'), findsOneWidget);
      expect(find.text('Media/Assets/chapter2.png'), findsOneWidget);
      expect(api.thumbnailCalls.any((c) => c.$3 == -1), isTrue);

      await tester.tap(find.text('Add to timeline'));
      await tester.pumpAndSettle();
      expect(added, isTrue);
    });
  });
}
