const maxYouTubeTitle = 100;
const maxYouTubeAbout = 5000;
const maxYouTubeTags = 500;

/// How YouTube counts tags: one character between them, and two more for the
/// quotation marks around a tag with a space.
int youTubeTagsLength(List<String> tags) {
  var total = tags.isEmpty ? 0 : tags.length - 1;
  for (final tag in tags) {
    total += tag.length + (tag.contains(' ') ? 2 : 0);
  }
  return total;
}

/// What YouTube would refuse, in words for the user. Null when all is fine.
/// Checked before rendering, which can take minutes.
String? youTubeProblem(
  String title,
  String about,
  List<String> tags, {
  DateTime? publishAt,
}) {
  if (title.trim().isEmpty) return 'Add a title first.';
  if (title.length > maxYouTubeTitle) {
    return 'The title has ${title.length} characters. YouTube allows $maxYouTubeTitle.';
  }
  if (about.length > maxYouTubeAbout) {
    return 'The description is too long. YouTube allows $maxYouTubeAbout characters.';
  }
  for (final (name, text) in [('title', title), ('description', about)]) {
    if (text.contains(RegExp('[<>]'))) {
      return 'YouTube does not allow < or > in the $name.';
    }
  }
  final length = youTubeTagsLength(tags);
  if (length > maxYouTubeTags) {
    return 'The tags have $length characters together. YouTube allows $maxYouTubeTags.';
  }
  // YouTube would publish at once.
  if (publishAt != null && !publishAt.isAfter(DateTime.now())) {
    return 'Choose a time in the future.';
  }
  return null;
}

String youTubeChannelUrl(String id) => 'https://www.youtube.com/channel/$id';

String youTubeUrl(String videoId) => 'https://www.youtube.com/watch?v=$videoId';

/// The video in a link from YouTube or YouTube Studio, or null.
String? youTubeVideoId(String text) {
  final uri = Uri.tryParse(
    text.trim().contains('://') ? text.trim() : 'https://${text.trim()}',
  );
  if (uri == null) return null;
  final host = uri.host.toLowerCase();
  final parts = uri.pathSegments;
  final id = switch (host) {
    'youtu.be' => parts.firstOrNull,
    _ when host != 'youtube.com' && !host.endsWith('.youtube.com') => null,
    _ when parts.firstOrNull == 'watch' => uri.queryParameters['v'],
    _ when parts.length > 1 && {'shorts', 'live', 'video'}.contains(parts[0]) =>
      parts[1],
    _ => null,
  };
  return id != null && RegExp(r'^[\w-]{11}$').hasMatch(id) ? id : null;
}
