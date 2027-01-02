import 'dart:io';

import '../../generated/recorder.g.dart';
import 'capabilities.dart';
import 'services.dart';

class NativePlatformCapabilitiesService implements PlatformCapabilitiesService {
  PlatformCapabilities? _cached;

  @override
  PlatformCapabilities current() => _cached ?? _buildSync();

  @override
  Future<PlatformCapabilities> detect() async {
    _cached = _buildSync();
    return _cached!;
  }

  PlatformCapabilities _buildSync() {
    if (Platform.isMacOS) {
      return const PlatformCapabilities(
        platform: PlatformKind.macos,
        displayName: 'macOS',
        phoneAsCamera: true,
        supportsMediaFolders: true,
        supportsVoiceClips: true,
        supportsLoudness: true,
        supportsYouTube: true,
        supportsInstagram: true,
        supportsLinkedIn: true,
        screenCapture: true,
        cameraCapture: true,
        microphoneCapture: true,
        simultaneousCapture: true,
        supportedVideoCodecs: ['H.264', 'HEVC'],
        supportedAudioCodecs: ['AAC'],
        supportedContainers: ['MOV', 'MP4'],
        supportedExportFormats: ['MP4 (H.264)', 'MP4 (HEVC)'],
        h264Encoding: true,
        hevcEncoding: true,
        hardwareAcceleration: true,
        maxRecordingHeight: 2160,
        maxRecordingFps: 60,
        browserStorage: false,
        persistentDirectoryAccess: true,
        embeddedMcpServer: true,
        mcpBridgeAvailable: true,
        backgroundRecordingNote:
            'Recording continues while minimized or using other apps.',
        webglAvailable: false,
        webCodecsAvailable: false,
        nativeFrameExtraction: true,
        supportsRevealInFileManager: true,
        supportsFileSystemPicker: true,
        supportsOpfs: false,
        supportsIndexedDb: false,
        supportsMediaStore: false,
        supportsLocalNotifications: false,
        supportsMultiClipProjects: true,
        storageLabel: 'Application Support / Custom Folder',
        fileManagerLabel: 'Reveal in Finder',
        disabledReasons: {},
      );
    }
    if (Platform.isAndroid) {
      return const PlatformCapabilities(
        platform: PlatformKind.android,
        displayName: 'Android',
        canBeWebcam: true,
        screenCapture: true,
        cameraCapture: true,
        microphoneCapture: true,
        simultaneousCapture: true,
        supportedVideoCodecs: ['H.264'],
        supportedAudioCodecs: ['AAC'],
        supportedContainers: ['MP4'],
        supportedExportFormats: ['MP4 (H.264/AAC)'],
        h264Encoding: true,
        hevcEncoding: false,
        hardwareAcceleration: true,
        maxRecordingHeight: 1080,
        maxRecordingFps: 30,
        browserStorage: false,
        persistentDirectoryAccess: true,
        embeddedMcpServer: true,
        mcpBridgeAvailable: true,
        backgroundRecordingNote: 'Uses a visible foreground service notification while recording in the background.',
        webglAvailable: false,
        webCodecsAvailable: false,
        nativeFrameExtraction: true,
        supportsRevealInFileManager: false,
        supportsFileSystemPicker: true,
        supportsOpfs: false,
        supportsIndexedDb: false,
        supportsMediaStore: true,
        supportsLocalNotifications: true,
        supportsMultiClipProjects: false,
        storageLabel: 'App Storage / MediaStore Gallery',
        fileManagerLabel: 'Open Gallery',
        disabledReasons: {
          'hevcEncoding': 'HEVC depends on device hardware encoder support.',
          'revealInFinder': 'Use Gallery or Files app on Android.',
          'multiClipProjects':
              'Multi-clip projects are currently supported on macOS.',
        },
      );
    }
    return const PlatformCapabilities(
      platform: PlatformKind.other,
      displayName: 'Desktop',
      screenCapture: false,
      cameraCapture: false,
      microphoneCapture: false,
      simultaneousCapture: false,
      supportedVideoCodecs: [],
      supportedAudioCodecs: [],
      supportedContainers: [],
      supportedExportFormats: [],
      h264Encoding: false,
      hevcEncoding: false,
      hardwareAcceleration: false,
      maxRecordingHeight: 1080,
      maxRecordingFps: 30,
      browserStorage: false,
      persistentDirectoryAccess: true,
      embeddedMcpServer: true,
      mcpBridgeAvailable: true,
      backgroundRecordingNote: 'Native capture is not implemented on this OS.',
      webglAvailable: false,
      webCodecsAvailable: false,
      nativeFrameExtraction: false,
      supportsRevealInFileManager: false,
      supportsFileSystemPicker: false,
      supportsOpfs: false,
      supportsIndexedDb: false,
      supportsMediaStore: false,
      supportsLocalNotifications: false,
      supportsMultiClipProjects: false,
      storageLabel: 'Local storage',
      fileManagerLabel: 'Show file',
      disabledReasons: {
        'screenCapture': 'Native capture requires macOS, Android, or Web.',
        'multiClipProjects':
            'Multi-clip projects are currently supported on macOS.',
      },
    );
  }
}

void attachWebRecorderListener(
  RecorderHostApi host,
  RecorderFlutterApi? listener,
) {}

PhoneCameraApi createPhoneCameraApi() => PhoneCameraApi();

void attachPhoneCameraEvents(PhoneCameraEvents events) =>
    PhoneCameraEvents.setUp(events);

RECeditPlatformBundle createPlatformBundle() {
  final capsService = NativePlatformCapabilitiesService();
  return RECeditPlatformBundle(
    capabilitiesService: capsService,
    capabilities: capsService.current(),
    recorderApi: RecorderHostApi(),
    projectApi: ProjectApi(),
    transportFactory: null,
  );
}
