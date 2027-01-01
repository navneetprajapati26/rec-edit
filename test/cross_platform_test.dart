import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/widgets/brand_logo.dart';
import 'package:recedit/core/platform/native_backend.dart';
import 'package:recedit/core/platform/platform_selection.dart';
import 'package:recedit/core/platform/portable_project.dart';
import 'package:recedit/core/platform/responsive.dart';
import 'package:recedit/core/theme/desktop.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/presentation/screens/editor_screen.dart';
import 'package:recedit/features/library/presentation/screens/library_screen.dart';
import 'package:recedit/features/youtube/presentation/controllers/youtube_controller.dart';
import 'package:recedit/generated/recorder.g.dart';

class _FakeProjectApi extends Fake implements ProjectApi {
  final Map<String, dynamic> _prefs = {};
  late final Map<String, dynamic> _project = {
    'id': 'p1',
    'name': 'Cross-Platform Demo',
    'created': 1700000000,
    'modified': 1700000100,
    'duration': 60000,
    'width': 1920,
    'height': 1080,
    'fps': 30.0,
    'channels': 1,
    'audioRate': 48000,
    'flattened': false,
    'trash': false,
    'status': 'ready',
    'bytes': 10485760,
    'trackIDs': {'screen': 1, 'camera': 2, 'audio': 3},
    'edit': {
      'ranges': [
        [0, 60000],
      ],
      'volume': 1.0,
      'muted': false,
      'markers': [],
      'layout': builtins()[tutorial],
    },
  };

  @override
  Future<String> preferences() async => jsonEncode(_prefs);

  @override
  Future<void> setPreferences(String json) async {
    _prefs
      ..clear()
      ..addAll(jsonDecode(json) as Map<String, dynamic>);
  }

  @override
  Future<String> storage(FolderAction action) async => jsonEncode({
    'path': 'Browser OPFS + IndexedDB',
    'used': 10485760,
    'free': 5368709120,
    'offline': [],
  });

  @override
  Future<List<String>> projects() async => [jsonEncode(_project)];

  @override
  Future<String> thumbnail(String id, int timeMs, int generation) async => '';

  @override
  Future<List<double>> waveform(String id) async => [0.1, 0.4, 0.2, 0.6];

  @override
  Future<String> editorStatus() async => jsonEncode({
    'position': 0,
    'playing': false,
    'saved': 0,
    'progress': 0.0,
    'saveError': '',
    'error': '',
  });

  @override
  Future<void> editorCommand(EditorAction action, double value) async {}

  @override
  Future<void> updateScript(String id, String scriptText) async {
    _project['scriptText'] = scriptText;
  }

  @override
  Future<SpeechResult> analyzeSpeech(SpeechRequest request) async =>
      SpeechResult(
        available: false,
        locale: request.locale ?? 'en-US',
        segments: const [],
        reason: 'On-device speech recognition is unavailable in tests.',
      );

  @override
  Future<double> speechProgress(String operation) async => 0.0;

  @override
  Future<void> cancelSpeech(String operation) async {}

  @override
  Future<String> speechAvailability() async =>
      '{"available":false,"supportsOnDevice":false,"authorizationStatus":"unsupported","reason":"On-device speech recognition is unavailable in tests."}';

  @override
  Future<String?> importVisualClip(String projectId) async => null;

  @override
  Future<String> beginVisualUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
    String? label,
  ) async => throw UnsupportedError('Staged visual upload is unavailable in tests.');

  @override
  Future<int> appendVisualChunk(
    String uploadId,
    int offset,
    Uint8List chunk,
  ) async => throw UnsupportedError('Staged visual upload is unavailable in tests.');

  @override
  Future<String> commitVisualUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? transcriptRef,
  ) async => throw UnsupportedError('Staged visual upload is unavailable in tests.');

  @override
  Future<void> abortVisualUpload(String uploadId) async {}

  @override
  Future<void> closeProject() async {}
}

class _FakeRecorderApi extends Fake implements RecorderHostApi {
  @override
  Future<String> getNativeVersion() async => '1.0.0-test';

  @override
  Future<RecorderPermissions> checkPermissions() async => RecorderPermissions(
    camera: PermissionStatus.granted,
    microphone: PermissionStatus.granted,
    screenRecording: PermissionStatus.granted,
  );

  @override
  Future<DeviceInventory> refreshDevices() async => DeviceInventory(
    cameras: [CameraDevice(id: 'cam-1', name: 'Test Camera')],
    microphones: [MicrophoneDevice(id: 'mic-1', name: 'Test Mic')],
    displays: [DisplayDevice(id: 'disp-1', name: 'Test Display')],
    windows: [],
    screenDiscoveryError: null,
  );

  @override
  Future<RecordingStatus> getRecordingStatus() async => RecordingStatus(
    state: RecorderState.idle,
    durationMs: 0,
  );
}

class _FakeCapsService implements PlatformCapabilitiesService {
  _FakeCapsService(this._caps);
  final PlatformCapabilities _caps;
  @override
  PlatformCapabilities current() => _caps;
  @override
  Future<PlatformCapabilities> detect() async => _caps;
}

class _FakeYouTubeApi extends Fake implements YouTubeApi {
  _FakeYouTubeApi({this.connected = false});
  final bool connected;

  @override
  Future<YouTubeAccount> youTubeAccount() async =>
      YouTubeAccount(
        hasClient: connected,
        connected: connected,
        canRead: false,
        canEdit: false,
      );
}

RECeditPlatformBundle _bundle(PlatformKind kind) {
  final caps = PlatformCapabilities(
    platform: kind,
    displayName: kind.name,
      canBeWebcam: kind == PlatformKind.android,
    screenCapture: true,
    cameraCapture: true,
    microphoneCapture: true,
    simultaneousCapture: true,
    supportedVideoCodecs: ['H.264'],
    supportedAudioCodecs: ['AAC'],
    supportedContainers: ['MP4'],
    supportedExportFormats: ['MP4'],
    h264Encoding: true,
    hevcEncoding: kind == PlatformKind.macos,
    hardwareAcceleration: true,
    maxRecordingHeight: kind == PlatformKind.macos ? 2160 : 1080,
    maxRecordingFps: 30,
    browserStorage: kind == PlatformKind.web,
    persistentDirectoryAccess: kind != PlatformKind.web,
    embeddedMcpServer: kind != PlatformKind.web,
    mcpBridgeAvailable: true,
    backgroundRecordingNote: 'Test note',
    webglAvailable: kind == PlatformKind.web,
    webCodecsAvailable: kind == PlatformKind.web,
    nativeFrameExtraction: true,
    supportsRevealInFileManager: kind == PlatformKind.macos,
    supportsFileSystemPicker: true,
    supportsOpfs: kind == PlatformKind.web,
    supportsIndexedDb: kind == PlatformKind.web,
    supportsMediaStore: kind == PlatformKind.android,
    supportsLocalNotifications: kind == PlatformKind.android,
    supportsMultiClipProjects: kind == PlatformKind.macos,
    supportsYouTube: kind == PlatformKind.macos,
    storageLabel: 'Test storage',
    fileManagerLabel: kind == PlatformKind.macos ? 'Reveal in Finder' : 'Open',
    disabledReasons: {},
  );
  return RECeditPlatformBundle(
    capabilitiesService: _FakeCapsService(caps),
    capabilities: caps,
    recorderApi: _FakeRecorderApi(),
    projectApi: _FakeProjectApi(),
    transportFactory: null,
  );
}

void main() {
  test('Responsive breakpoint classification covers all 5 classes', () {
    expect(ResponsiveMetrics.classify(360), ScreenClass.compact);
    expect(ResponsiveMetrics.classify(599), ScreenClass.compact);
    expect(ResponsiveMetrics.classify(600), ScreenClass.medium);
    expect(ResponsiveMetrics.classify(899), ScreenClass.medium);
    expect(ResponsiveMetrics.classify(900), ScreenClass.expanded);
    expect(ResponsiveMetrics.classify(1199), ScreenClass.expanded);
    expect(ResponsiveMetrics.classify(1200), ScreenClass.desktop);
    expect(ResponsiveMetrics.classify(1599), ScreenClass.desktop);
    expect(ResponsiveMetrics.classify(1600), ScreenClass.largeDesktop);
    expect(ResponsiveMetrics.classify(2560), ScreenClass.largeDesktop);
  });

  test('Media folders, voices and loudness are off unless a platform has them', () {
    final json = _bundle(PlatformKind.android).capabilities.toJson();
    for (final key in [
      'supportsMediaFolders',
      'supportsVoiceClips',
      'supportsLoudness',
    ]) {
      expect(json[key], isFalse, reason: key);
    }
    final native = NativePlatformCapabilitiesService().current();
    expect(native.supportsMediaFolders, native.isMacOS);
    expect(native.supportsVoiceClips, native.isMacOS);
    expect(native.toJson()['supportsLoudness'], native.isMacOS);
  });

  test('Mobile Reels / Shorts (9:16) preset has non-overlapping screen and camera inside bounds', () {
    final preset = builtins()['Mobile Reels / Shorts (9:16)']!;
    final w = (preset['width'] as num).toDouble();
    final h = (preset['height'] as num).toDouble();
    final screen = preset['screen'] as Json;
    final camera = preset['camera'] as Json;
    expect(w, 1080);
    expect(h, 1920);
    expect(screen['visible'], true);
    expect(camera['visible'], true);
    expect((screen['x'] as num) + (screen['width'] as num), lessThanOrEqualTo(w));
    expect((camera['x'] as num) + (camera['width'] as num), lessThanOrEqualTo(w));
    expect((camera['y'] as num) + (camera['height'] as num), lessThanOrEqualTo(h));
    // Screen sits cleanly above camera with no overlap.
    expect(
      (screen['y'] as num) + (screen['height'] as num),
      lessThan(camera['y'] as num),
    );
  });

  test('PortableProjectManifest round-trips and blocks unsafe relative paths', () {
    final project = {
      'id': 'proj-123',
      'name': 'Tutorial',
      'created': 1700000000,
      'modified': 1700000500,
      'duration': 45000,
      'width': 1920,
      'height': 1080,
      'fps': 30,
      'flattened': false,
      'sources': [
        {
          'id': 's1',
          'kind': 'screen',
          'mime': 'video/webm;codecs=vp9',
          'offsetMs': 12,
          'durationMs': 45000,
        },
        {
          'id': 'c1',
          'kind': 'camera',
          'mime': 'video/webm;codecs=vp8',
          'offsetMs': 40,
          'durationMs': 44960,
        },
      ],
      'edit': {
        'ranges': [
          [0, 45000],
        ],
        'layout': builtins()[tutorial],
      },
    };
    final manifest = PortableProjectManifest.fromProjectDocument(
      project,
      platform: 'web',
    );
    final decoded = PortableProjectManifest.decode(manifest.encode());
    expect(manifest.toJson()['format'], 'recedit-portable-project');
    final older = {...manifest.toJson(), 'format': 'framecast-portable-project'};
    expect(PortableProjectManifest.fromJson(older).name, manifest.name);
    expect(decoded.projectId, 'proj-123');
    expect(decoded.createdPlatform, 'web');
    expect(decoded.sources.length, 2);
    expect(decoded.sources.first.relativePath, 'Media/screen.webm');
    expect(decoded.sources.last.offsetMs, 40);

    expect(
      () => PortableMediaSource.fromJson({
        'id': 'bad',
        'kind': 'screen',
        'relativePath': '../../etc/passwd',
        'mimeType': 'video/mp4',
        'codec': 'h264',
        'offsetMs': 0,
        'durationMs': 1000,
      }),
      throwsFormatException,
    );
    expect(
      () => PortableMediaSource.fromJson({
        'id': 'bad',
        'kind': 'screen',
        'relativePath': '/Users/secret/video.mov',
        'mimeType': 'video/mp4',
        'codec': 'h264',
        'offsetMs': 0,
        'durationMs': 1000,
      }),
      throwsFormatException,
    );
  });

  const viewports = [
    Size(360, 800),
    Size(390, 844),
    Size(412, 915),
    Size(768, 1024),
    Size(1024, 768),
    Size(1280, 720),
    Size(1366, 768),
    Size(1440, 900),
    Size(1920, 1080),
    Size(2560, 1440),
  ];

  testWidgets('the row above the recordings has one height', (tester) async {
    tester.view.physicalSize = const Size(1213, 906);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformBundleProvider.overrideWithValue(_bundle(PlatformKind.web)),
        ],
        child: MaterialApp(theme: desktopTheme(), home: const LibraryScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final sort = find.byKey(const ValueKey('sort-recordings'));
    final row = [
      find.byType(TextField),
      sort,
      find.widgetWithIcon(IconButton, Icons.view_list_rounded),
      find.widgetWithIcon(IconButton, Icons.refresh_rounded),
    ];
    for (final item in row) {
      expect(tester.getSize(item).height, 40);
      expect(tester.getCenter(item).dy, tester.getCenter(sort).dy);
    }
    await tester.tap(sort);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Newest')).dy,
      greaterThan(tester.getBottomLeft(sort).dy),
    );
    await tester.tap(find.text('Oldest'));
    await tester.pumpAndSettle();
    expect(find.text('Oldest'), findsOneWidget);
    expect(find.text('Last modified'), findsNothing);
  });

  for (final width in [601.0, 768.0, 1005.0, 1280.0]) {
    testWidgets('an Android tablet header fits at ${width.toInt()}', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 1005);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformBundleProvider.overrideWithValue(
              _bundle(PlatformKind.android),
            ),
          ],
          child: MaterialApp(
            theme: desktopTheme(),
            home: const LibraryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.textContaining('in your local library')).height,
        // The test font is wide; one letter per line was over 400.
        lessThan(100),
      );
      expect(
        width < 1040
            ? find.byTooltip('Use as webcam')
            : find.text('Use as webcam'),
        findsOneWidget,
      );
    });
  }

  for (final size in viewports) {
    testWidgets(
      'LibraryScreen renders without overflow at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final bundle = _bundle(
          size.width < 600 ? PlatformKind.android : PlatformKind.web,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [platformBundleProvider.overrideWithValue(bundle)],
            child: MaterialApp(
              theme: desktopTheme(),
              home: const LibraryScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Cross-Platform Demo'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final size in const [
    Size(360, 800),
    Size(768, 1024),
    Size(1440, 900),
  ]) {
    for (final kind in [PlatformKind.web, PlatformKind.macos]) {
      testWidgets(
        'Settings and recording filters on ${kind.name} at ${size.width.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                platformBundleProvider.overrideWithValue(_bundle(kind)),
                youTubeApiProvider.overrideWithValue(_FakeYouTubeApi()),
              ],
              child: MaterialApp(
                theme: desktopTheme(),
                home: const LibraryScreen(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Recent and Favorites are filters of All Recordings now.
          await tester.tap(find.textContaining('Favorites'));
          await tester.pumpAndSettle();
          expect(find.text('No favorites yet'), findsOneWidget);
          await tester.tap(find.textContaining('Recent'));
          await tester.pumpAndSettle();
          expect(find.text('Cross-Platform Demo'), findsOneWidget);
          expect(find.text('Layout Presets'), findsNothing);
          expect(find.text('MCP Integration'), findsNothing);

          // Home has a YouTube button only while it is connected.
          expect(find.byType(BrandLogo), findsNothing);
          await tester.tap(
            find.byIcon(Icons.settings_rounded).first,
          );
          await tester.pumpAndSettle();
          if (kind != PlatformKind.macos) {
            expect(find.text('YouTube'), findsNothing);
          }
          for (final title in [
            'Recording',
            'Export',
            'Layout presets',
            'Storage',
            if (kind == PlatformKind.macos) 'YouTube',
            'MCP integration',
            'About',
            'General',
          ]) {
            final entry = find.text(title).first;
            await tester.ensureVisible(entry);
            await tester.pumpAndSettle();
            await tester.tap(entry);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: title);
            if (title == 'MCP integration') {
              expect(find.text('Connect an AI assistant'), findsOneWidget);
              final other = find.text('Add RECedit to your AI app');
              await tester.ensureVisible(other);
              await tester.tap(other);
              await tester.pumpAndSettle();
              final cursor = find.text('Cursor');
              await tester.ensureVisible(cursor);
              await tester.tap(cursor);
              await tester.pumpAndSettle();
              expect(find.textContaining('mcpServers'), findsOneWidget);
              expect(tester.takeException(), isNull);
            }
          }
        },
      );
    }
  }

  for (final size in const [Size(360, 800), Size(768, 1024), Size(1440, 900)]) {
    testWidgets('home shows a connected YouTube at ${size.width.toInt()}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformBundleProvider.overrideWithValue(
              _bundle(PlatformKind.macos),
            ),
            youTubeApiProvider.overrideWithValue(
              _FakeYouTubeApi(connected: true),
            ),
          ],
          child: MaterialApp(theme: desktopTheme(), home: const LibraryScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BrandLogo));
      await tester.pumpAndSettle();
      expect(find.text('Connect again'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.settings_rounded).first);
      await tester.pumpAndSettle();
      expect(find.text('Connect again'), findsNothing);
      await tester.tap(find.byIcon(Icons.video_library_rounded).first);
      await tester.pumpAndSettle();
      expect(find.text('Cross-Platform Demo'), findsOneWidget);
    });
  }

  for (final size in [
    const Size(360, 800),
    const Size(390, 844),
    const Size(768, 1024),
    const Size(1280, 720),
  ]) {
    testWidgets(
      'EditorScreen renders without overflow at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final bundle = _bundle(
          size.width < 600 ? PlatformKind.android : PlatformKind.macos,
        );
        final api = bundle.projectApi as _FakeProjectApi;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [platformBundleProvider.overrideWithValue(bundle)],
            child: MaterialApp(
              theme: desktopTheme(),
              home: EditorScreen({'project': api._project, 'texture': 0}),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Mobile Screen bottom sheet toggles Lock aspect ratio live and shows active preset name',
    (tester) async {
      tester.view.physicalSize = const Size(768, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final bundle = _bundle(PlatformKind.android);
      final api = bundle.projectApi as _FakeProjectApi;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [platformBundleProvider.overrideWithValue(bundle)],
          child: MaterialApp(
            theme: desktopTheme(),
            home: EditorScreen({'project': api._project, 'texture': 0}),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Open Screen bottom sheet (dock button is last 'Screen' widget).
      await tester.tap(find.text('Screen').last);
      await tester.pumpAndSettle();

      // Active preset matches YouTube Tutorial initially (not blank hint).
      expect(find.text('YouTube Tutorial'), findsOneWidget);

      // Verify Lock aspect ratio switch starts true, then toggles live to false while open!
      final lockTile = find.widgetWithText(SwitchListTile, 'Lock aspect ratio');
      expect(tester.widget<SwitchListTile>(lockTile).value, isTrue);
      await tester.tap(lockTile);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(lockTile).value, isFalse);

      // Switch to Camera tab inside the open bottom sheet and verify it updates live!
      await tester.tap(find.text('Camera').last);
      await tester.pumpAndSettle();
      expect(find.text('Mirror horizontally'), findsOneWidget);

      // After modifying Lock aspect ratio, dropdown shows Custom layout.
      expect(find.text('Custom layout'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
