// The calls between Flutter and native code. Their data types are in models/.
//
// Pigeon reads only one file, so generate with `fvm dart run tool/pigeon.dart`,
// which joins these files first. The order of the imports is the order of the types
// in the generated code.
import 'package:pigeon/pigeon.dart';

import 'models/recording/system.dart';
import 'models/recording/permissions.dart';
import 'models/recording/devices.dart';
import 'models/recording/recording.dart';
import 'models/project/actions.dart';
import 'models/video/export.dart';
import 'models/mcp/media_folders.dart';
import 'models/audio/voices.dart';
import 'models/audio/analysis.dart';
import 'models/speech/speech.dart';
import 'models/video/frames.dart';
import 'models/phone_camera/phone_link.dart';
import 'models/phone_camera/webcam.dart';
import 'models/publishing/youtube.dart';
import 'models/publishing/instagram.dart';
import 'models/publishing/linkedin.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/generated/recorder.g.dart',
    swiftOut: 'macos/Runner/Recorder.g.swift',
    kotlinOut: 'android/app/src/main/kotlin/com/recedit/xyz/Recorder.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.recedit.xyz'),
    dartPackageName: 'recedit',
  ),
)
@HostApi()
abstract class RecorderHostApi {
  SystemInformation getSystemInformation();
  String getNativeVersion();
  RecorderPermissions checkPermissions();
  @async
  PermissionStatus requestPermission(PermissionKind kind);
  @async
  List<CameraDevice> getCameras();
  @async
  List<MicrophoneDevice> getMicrophones();
  @async
  List<DisplayDevice> getDisplays();
  @async
  List<WindowDevice> getWindows();
  @async
  DeviceInventory refreshDevices();
  @async
  int startPreview(RecordingConfiguration configuration);
  @async
  void stopPreview();
  @async
  void updatePreviewLayout(String layoutJson);
  @async
  void updatePreviewScript(String? scriptText);
  @async
  void startRecording();
  @async
  RecordingResult stopRecording();
  @async
  RecordingStatus getRecordingStatus();
  @async
  RecordingResult? getCurrentRecording();
  @async
  void disposeRecorder();
  @async
  void controlPlayer(PlayerCommand command);
  void startTestTimer();
  void stopTestTimer();
}

@FlutterApi()
abstract class RecorderFlutterApi {
  void onPreviewReady(int textureId);
  void onRecordingStateChanged(RecorderState state);
  void onRecordingDurationChanged(int durationMs);
  void onMicrophoneLevelChanged(double level);
  void onRecordingCompleted(RecordingResult result);
  void onRecordingError(RecordingError error);
  void onDeviceDisconnected(String device);
  void onTimerTick(int tick);
  void onNativeError(String message);
}

@HostApi()
abstract class ProjectApi {
  @async
  List<FrameSample> sampleFrames(
    String id,
    String editJson,
    String source,
    List<int> times,
    int width,
    int height,
    bool png,
    double quality,
    bool measure,
  );
  @async
  void previewQuality(int height);
  @async
  String exportMetadata();

  @async
  String mcpCredential(bool rotate);
  @async
  List<QuietSection> analyzeAudio(AudioRequest request);
  double analysisProgress(String operation);
  void cancelAnalysis(String operation);
  @async
  SpeechResult analyzeSpeech(SpeechRequest request);
  double speechProgress(String operation);
  void cancelSpeech(String operation);
  @async
  String speechAvailability();
  @async
  void previewRanges(String id, String? editJson);

  @async
  List<String> projects();
  @async
  String manage(String id, LibraryAction action, String name);
  @async
  String? importMovie();
  @async
  String? importVisualClip(String projectId);
  @async
  String beginVisualUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
    String? label,
  );
  @async
  int appendVisualChunk(String uploadId, int offset, Uint8List chunk);
  @async
  String commitVisualUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? transcriptRef,
  );
  @async
  void abortVisualUpload(String uploadId);
  @async
  String? chooseBackground();
  @async
  String backgroundPath(String id);
  @async
  String storage(FolderAction action);
  String preferences();
  void setPreferences(String json);
  @async
  String openProject(String id);
  @async
  void updateEdit(String id, String editJson, int revision);
  @async
  void updateScript(String id, String scriptText);
  @async
  void saveProject();
  @async
  void closeProject();
  @async
  void editorCommand(EditorAction action, double value);
  @async
  String editorStatus();
  @async
  String thumbnail(String id, int timeMs, int generation);
  @async
  List<double> waveform(String id);
  @async
  String? exportMovie(ExportOptions options, String name);
  @async
  void cancelExport();

  // Phase 10: Multi-clip projects & asset pool
  @async
  String createEmptyProject(
    String name,
    String? layoutJson,
    String? scriptText,
  );
  @async
  String createAiPlaceholder(
    String projectId,
    String label,
    int durationMs,
    int width,
    int height,
    String? prompt,
    String? scriptBeatRef,
    String? transcriptRef,
  );
  @async
  String? importAsset(String projectId);

  /// Like [importAsset], for several files. Returns the added assets.
  @async
  List<String> importAssets(String projectId);

  /// Asks the user for a folder. Null when they cancel.
  @async
  MediaFolderInfo? chooseMediaFolder(MediaFolder folder);
  @async
  MediaFolderInfo? mediaFolder(MediaFolder folder);
  @async
  void forgetMediaFolder(MediaFolder folder);

  /// Usable media in the approved import folder.
  @async
  List<FolderFile> importFolderFiles();
  @async
  String importFolderFile(
    String projectId,
    String path,
    String? label,
    String origin,
  );
  @async
  List<VoiceInfo> voices();

  /// Speaks the text with a system voice, on this device, into an audio asset.
  @async
  String createVoiceAsset(VoiceRequest request);
  @async
  String commitAssetUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? scriptBeatRef,
    String? transcriptRef,
    String? replaceClipId,
  );
  @async
  void revealAsset(String projectId, String assetId);
  @async
  void deleteAsset(String projectId, String assetId);
  @async
  String finalizeRecordedAsset(
    String projectId,
    String assetId,
    String label,
    String captureMode,
  );
  @async
  String? getAssetThumbnail(String projectId, String assetId, int timeMs);
  @async
  List<double> getAssetWaveform(String projectId, String assetId);
  @async
  String openAssetPreview(String projectId, String assetId);
  @async
  void assetPreviewCommand(String action, double value);
  @async
  String assetPreviewStatus();
  @async
  void closeAssetPreview();

  // Phase 11: Project YouTube metadata & custom thumbnail
  @async
  String updateProjectMetadata(
    String id,
    String? name,
    String? description,
    List<String>? tags,
  );

  /// What each platform gets instead of the title, description and tags. Null forgets it all.
  @async
  void setPublishTexts(String id, String? json);
  @async
  String beginThumbnailUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
  );
  @async
  int appendThumbnailChunk(String uploadId, int offset, Uint8List chunk);
  @async
  String commitThumbnailUpload(String uploadId);
  @async
  void abortThumbnailUpload(String uploadId);

  /// Makes an image from the project's assets the thumbnail. The file is copied as it is.
  @async
  String setThumbnailFromAsset(String projectId, String assetId);
  @async
  void clearProjectThumbnail(String projectId);
  @async
  String? getProjectThumbnailPath(String projectId);
  @async
  String? exportProjectThumbnail(String projectId, String suggestedName);
}

@FlutterApi()
abstract class EditorLifecycle {
  @async
  void flushEdits();
}

@FlutterApi()
abstract class McpLifecycle {
  @async
  void stopServer();
}

/// Laptop side. Only the Mac app sets this up.
@HostApi()
abstract class PhoneCameraApi {
  @async
  PhoneLinkStatus startPairing();
  @async
  void disconnectPhone();
  @async
  PhoneLinkStatus phoneLinkStatus();

  /// Asks the phone to change between its front and back camera.
  @async
  void switchPhoneCamera();
}

@FlutterApi()
abstract class PhoneCameraEvents {
  void onPhoneLinkChanged(PhoneLinkStatus status);
}

/// Phone side. Only the Android app sets this up.
@HostApi()
abstract class WebcamApi {
  @async
  WebcamStatus startWebcam();
  @async
  void stopWebcam();
  @async
  void switchCamera();
}

@FlutterApi()
abstract class WebcamEvents {
  void onWebcamChanged(WebcamStatus status);
}

/// Only the Mac app sets this up. Keys and tokens never cross to Flutter.
@HostApi()
abstract class YouTubeApi {
  @async
  YouTubeAccount youTubeAccount();

  /// Asks for the JSON file of a Google "Desktop app" client. Cancelling changes nothing.
  @async
  YouTubeAccount chooseYouTubeClient();

  /// Opens Google's sign-in in the browser and waits for the answer.
  @async
  YouTubeAccount connectYouTube();
  void cancelYouTubeSignIn();
  @async
  YouTubeAccount disconnectYouTube();

  /// Renders the open project and uploads it. Null when it was cancelled.
  @async
  YouTubeUpload? uploadToYouTube(
    String projectId,
    YouTubeVideo video,
    ExportOptions options,
  );
  YouTubeProgress youTubeProgress();

  /// Stops an upload, or the thumbnail.
  void cancelYouTubeUpload();

  /// Gives a video that is already on YouTube the project's own thumbnail. False when cancelled.
  @async
  bool sendYouTubeThumbnail(String projectId, String videoId);

  @async
  YouTubeLink? youTubeLink(String projectId);

  /// Changes only what RECedit remembers, never the video. Null forgets the link.
  @async
  void setYouTubeLink(String projectId, String? videoId);
  void openYouTubePage(YouTubePage page, String? id);

  /// The connected channel and its newest videos. Only reads.
  @async
  YouTubeChannel youTubeChannel();

  /// Moves the publishing time of a video that is still waiting for it.
  @async
  void setYouTubePublishTime(String videoId, int publishAtMs);
}

/// Only the Mac app sets this up. The app secret and tokens never cross to Flutter.
@HostApi()
abstract class InstagramApi {
  @async
  InstagramAccount instagramAccount();

  /// Asks for the id and secret of the user's Meta app in a Mac window. Cancelling changes nothing.
  @async
  InstagramAccount enterInstagramApp();

  /// Opens Facebook's sign-in in the browser and waits for the answer.
  @async
  InstagramAccount connectInstagram();
  void cancelInstagramSignIn();
  @async
  InstagramAccount disconnectInstagram();

  /// Renders the open project and publishes it as a Reel. Null when it was cancelled before publishing.
  @async
  InstagramPost? publishToInstagram(
    String projectId,
    InstagramReel reel,
    ExportOptions options,
  );
  InstagramProgress instagramProgress();

  /// Does nothing any more once Instagram was asked to publish.
  void cancelInstagramUpload();
  @async
  InstagramPost? instagramPost(String projectId);

  /// Changes only what RECedit remembers, never the Reel. Null forgets it.
  @async
  void setInstagramPost(String projectId, String? url);
  void openInstagramPage(InstagramPage page, String? url);
}

@HostApi()
abstract class LinkedInApi {
  @async
  LinkedInAccount linkedInAccount();

  /// Asks for the id and secret of the user's LinkedIn app in a Mac window. Cancelling changes nothing.
  @async
  LinkedInAccount enterLinkedInApp();

  /// Opens LinkedIn's sign-in in the browser and waits for the answer.
  @async
  LinkedInAccount connectLinkedIn();
  void cancelLinkedInSignIn();

  /// Forgets the connection on this Mac.
  @async
  LinkedInAccount disconnectLinkedIn();

  /// Renders the open project and posts it. Null when it was cancelled before posting.
  @async
  LinkedInPost? postToLinkedIn(
    String projectId,
    LinkedInDraft draft,
    ExportOptions options,
  );
  LinkedInProgress linkedInProgress();

  /// Does nothing any more once LinkedIn was asked to post.
  void cancelLinkedInUpload();
  @async
  LinkedInPost? linkedInPost(String projectId);

  /// Changes only what RECedit remembers, never the post. Null forgets it.
  @async
  void setLinkedInPost(String projectId, String? url);
  void openLinkedInPage(LinkedInPage page, String? url);
}
