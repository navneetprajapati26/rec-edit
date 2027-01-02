// Video posts on the user's own LinkedIn profile. The user starts every one of them.

/// Waiting means that another movie is being made first.
enum LinkedInStage {
  idle,
  waiting,
  rendering,
  uploading,
  processing,
  publishing,
}

enum LinkedInAudience { anyone, connections }

/// Pages that open in the browser.
enum LinkedInPage { createPage, createApp, apps, post }

class LinkedInAccount {
  LinkedInAccount({
    required this.hasApp,
    required this.connected,
    this.name,
    this.expiresMs,
  });

  /// The user's own LinkedIn app was added. Its secret never comes here.
  bool hasApp;
  bool connected;
  String? name;

  /// When LinkedIn ends the connection. In the past when it has ended.
  int? expiresMs;
}

class LinkedInDraft {
  LinkedInDraft({
    required this.title,
    required this.text,
    required this.audience,
  });
  String title;
  String text;
  LinkedInAudience audience;
}

class LinkedInProgress {
  LinkedInProgress({required this.stage, required this.fraction});
  LinkedInStage stage;
  double fraction;
}

/// The project's post.
class LinkedInPost {
  LinkedInPost({this.url, this.name, this.publishedMs, this.thumbnailProblem});

  /// Null when LinkedIn made the post but gave no link.
  String? url;
  String? name;

  /// Null for a link that the user added.
  int? publishedMs;

  /// Only right after posting: why the project's thumbnail is missing.
  String? thumbnailProblem;
}
