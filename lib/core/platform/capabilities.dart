enum PlatformKind { macos, web, android, other }

class PlatformCapabilities {
  const PlatformCapabilities({
    required this.platform,
    required this.displayName,
    required this.screenCapture,
    required this.cameraCapture,
    required this.microphoneCapture,
    required this.simultaneousCapture,
    required this.supportedVideoCodecs,
    required this.supportedAudioCodecs,
    required this.supportedContainers,
    required this.supportedExportFormats,
    required this.h264Encoding,
    required this.hevcEncoding,
    required this.hardwareAcceleration,
    required this.maxRecordingHeight,
    required this.maxRecordingFps,
    required this.browserStorage,
    required this.persistentDirectoryAccess,
    required this.embeddedMcpServer,
    required this.mcpBridgeAvailable,
    required this.backgroundRecordingNote,
    required this.webglAvailable,
    required this.webCodecsAvailable,
    required this.nativeFrameExtraction,
    required this.supportsRevealInFileManager,
    required this.supportsFileSystemPicker,
    required this.supportsOpfs,
    required this.supportsIndexedDb,
    required this.supportsMediaStore,
    required this.supportsLocalNotifications,
    required this.supportsMultiClipProjects,
    required this.storageLabel,
    required this.fileManagerLabel,
    required this.disabledReasons,
    this.phoneAsCamera = false,
    this.canBeWebcam = false,
    this.supportsMediaFolders = false,
    this.supportsVoiceClips = false,
    this.supportsLoudness = false,
    this.supportsYouTube = false,
    this.supportsInstagram = false,
    this.supportsLinkedIn = false,
  });

  final PlatformKind platform;
  final String displayName;
  final bool screenCapture;
  final bool cameraCapture;
  final bool microphoneCapture;
  final bool simultaneousCapture;
  final List<String> supportedVideoCodecs;
  final List<String> supportedAudioCodecs;
  final List<String> supportedContainers;
  final List<String> supportedExportFormats;
  final bool h264Encoding;
  final bool hevcEncoding;
  final bool hardwareAcceleration;
  final int maxRecordingHeight;
  final int maxRecordingFps;
  final bool browserStorage;
  final bool persistentDirectoryAccess;
  final bool embeddedMcpServer;
  final bool mcpBridgeAvailable;
  final String backgroundRecordingNote;
  final bool webglAvailable;
  final bool webCodecsAvailable;
  final bool nativeFrameExtraction;
  final bool supportsRevealInFileManager;
  final bool supportsFileSystemPicker;
  final bool supportsOpfs;
  final bool supportsIndexedDb;
  final bool supportsMediaStore;
  final bool supportsLocalNotifications;
  final bool supportsMultiClipProjects;
  final String storageLabel;
  final String fileManagerLabel;
  final Map<String, String> disabledReasons;

  /// A phone running RECedit can be this computer's camera.
  final bool phoneAsCamera;

  /// This device can be the camera of a computer running RECedit.
  final bool canBeWebcam;

  /// The user can choose fixed folders for imports and exports.
  final bool supportsMediaFolders;

  /// Text can be turned into a spoken audio clip.
  final bool supportsVoiceClips;

  /// An export can be brought to a chosen loudness (`ExportOptions.targetLufs`).
  final bool supportsLoudness;

  /// Videos can be uploaded to the user's YouTube channel.
  final bool supportsYouTube;

  /// Reels can be published to the user's Instagram account.
  final bool supportsInstagram;

  /// Videos can be posted to the user's LinkedIn profile.
  final bool supportsLinkedIn;

  bool get isWeb => platform == PlatformKind.web;
  bool get isMacOS => platform == PlatformKind.macos;
  bool get isAndroid => platform == PlatformKind.android;
  bool get isDesktop => platform == PlatformKind.macos;
  bool get isMobile => platform == PlatformKind.android;

  String? reasonUnavailable(String feature) => disabledReasons[feature];

  Map<String, dynamic> toJson() => {
    'platform': platform.name,
    'displayName': displayName,
    'screenCapture': screenCapture,
    'cameraCapture': cameraCapture,
    'microphoneCapture': microphoneCapture,
    'simultaneousCapture': simultaneousCapture,
    'supportedVideoCodecs': supportedVideoCodecs,
    'supportedAudioCodecs': supportedAudioCodecs,
    'supportedContainers': supportedContainers,
    'supportedExportFormats': supportedExportFormats,
    'h264Encoding': h264Encoding,
    'hevcEncoding': hevcEncoding,
    'hardwareAcceleration': hardwareAcceleration,
    'maxRecordingHeight': maxRecordingHeight,
    'maxRecordingFps': maxRecordingFps,
    'browserStorage': browserStorage,
    'persistentDirectoryAccess': persistentDirectoryAccess,
    'embeddedMcpServer': embeddedMcpServer,
    'mcpBridgeAvailable': mcpBridgeAvailable,
    'backgroundRecordingNote': backgroundRecordingNote,
    'webglAvailable': webglAvailable,
    'webCodecsAvailable': webCodecsAvailable,
    'nativeFrameExtraction': nativeFrameExtraction,
    'supportsRevealInFileManager': supportsRevealInFileManager,
    'supportsFileSystemPicker': supportsFileSystemPicker,
    'supportsOpfs': supportsOpfs,
    'supportsIndexedDb': supportsIndexedDb,
    'supportsMediaStore': supportsMediaStore,
    'supportsLocalNotifications': supportsLocalNotifications,
    'supportsMultiClipProjects': supportsMultiClipProjects,
    'storageLabel': storageLabel,
    'fileManagerLabel': fileManagerLabel,
    'disabledReasons': disabledReasons,
    'phoneAsCamera': phoneAsCamera,
    'canBeWebcam': canBeWebcam,
    'supportsMediaFolders': supportsMediaFolders,
    'supportsVoiceClips': supportsVoiceClips,
    'supportsLoudness': supportsLoudness,
    'supportsYouTube': supportsYouTube,
    'supportsInstagram': supportsInstagram,
    'supportsLinkedIn': supportsLinkedIn,
  };
}

abstract class PlatformCapabilitiesService {
  PlatformCapabilities current();
  Future<PlatformCapabilities> detect();
}
