// Reels on Instagram. The user starts every one of them, and each is public at once.

/// Waiting means that another movie is being made first.
enum InstagramStage {
  idle,
  waiting,
  rendering,
  uploading,
  processing,
  publishing,
}

/// Pages that open in the browser.
enum InstagramPage { createPage, createApp, apps, post }

class InstagramAccount {
  InstagramAccount({
    required this.hasApp,
    required this.connected,
    this.username,
  });

  /// The user's own Meta app was added. Its secret never comes here.
  bool hasApp;
  bool connected;
  String? username;
}

class InstagramReel {
  InstagramReel({required this.caption, required this.coverMs});
  String caption;

  /// The frame that Instagram shows as the cover.
  int coverMs;
}

class InstagramProgress {
  InstagramProgress({required this.stage, required this.fraction});
  InstagramStage stage;
  double fraction;
}

/// The project's Reel.
class InstagramPost {
  InstagramPost({this.url, this.username, this.publishedMs});

  /// Null when Instagram published the Reel but gave no link.
  String? url;
  String? username;

  /// Null for a link that the user added.
  int? publishedMs;
}
