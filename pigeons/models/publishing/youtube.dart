// Uploads to YouTube. The user starts every one of them.

/// A scheduled video is private until its time.
enum YouTubeVisibility { onlyMe, unlisted, everyone, scheduled }

/// Waiting means that another movie is being made first.
enum YouTubeStage { idle, waiting, rendering, uploading }

/// Pages that open in the browser.
enum YouTubePage { createClient, enableApi, video, channel }

class YouTubeAccount {
  YouTubeAccount({
    required this.hasClient,
    required this.connected,
    required this.canRead,
    required this.canEdit,
  });

  /// The file from the user's Google Cloud project was added.
  bool hasClient;
  bool connected;

  /// The channel may be shown too. Connections from before that only upload.
  bool canRead;

  /// The time of a scheduled video may be changed.
  bool canEdit;
}

class YouTubeChannel {
  YouTubeChannel({
    required this.id,
    required this.title,
    this.handle,
    this.subscribers,
    required this.views,
    required this.videoCount,
    required this.videos,
  });
  String id;
  String title;
  String? handle;

  /// Rounded by YouTube. Null when the channel hides it.
  int? subscribers;
  int views;
  int videoCount;

  /// The newest uploads, at most 50.
  List<YouTubeChannelVideo> videos;
}

class YouTubeChannelVideo {
  YouTubeChannelVideo({
    required this.videoId,
    required this.title,
    this.visibility,
    this.publishAtMs,
    this.publishedMs,
    required this.views,
    required this.projectIds,
  });
  String videoId;
  String title;
  YouTubeVisibility? visibility;
  int? publishAtMs;
  int? publishedMs;
  int views;

  /// The projects here that keep the link of this video.
  List<String> projectIds;
}

class YouTubeVideo {
  YouTubeVideo({
    required this.title,
    required this.about,
    required this.tags,
    required this.visibility,
    this.publishAtMs,
    required this.madeForKids,
  });
  String title;
  String about;
  List<String> tags;
  YouTubeVisibility visibility;

  /// Only for a scheduled video.
  int? publishAtMs;
  bool madeForKids;
}

class YouTubeProgress {
  YouTubeProgress({required this.stage, required this.fraction});
  YouTubeStage stage;
  double fraction;
}

class YouTubeUpload {
  YouTubeUpload({
    required this.videoId,
    this.channel,
    this.visibility,
    this.publishAtMs,
    required this.thumbnail,
    this.thumbnailProblem,
  });
  String videoId;
  String? channel;

  /// What YouTube saved, which can differ from what was asked.
  YouTubeVisibility? visibility;
  int? publishAtMs;

  /// The project's own thumbnail was set too.
  bool thumbnail;

  /// Why it was not. The video is on YouTube all the same.
  String? thumbnailProblem;
}

/// The video of a project on YouTube, as far as RECedit knows. Kept in the project's folder.
class YouTubeLink {
  YouTubeLink({
    required this.videoId,
    this.channel,
    this.visibility,
    this.publishAtMs,
    this.uploadedMs,
  });
  String videoId;
  String? channel;

  /// At the upload. Null for a link that the user added. It may have changed on YouTube since.
  YouTubeVisibility? visibility;
  int? publishAtMs;
  int? uploadedMs;
}
