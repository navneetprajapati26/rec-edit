import 'dart:math';

/// What LinkedIn's own editor allows. Its documentation for apps gives no number.
const maxLinkedInText = 3000;
const maxLinkedInTitle = 200;

/// A few good hashtags help more than many. The user can add others.
const suggestedHashtags = 5;

/// A first text from what the project already has. The title also stands on the video itself.
String linkedInText(String title, String about, List<String> tags) {
  final hashtags = <String>{
    for (final tag in tags)
      tag.replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}_]', unicode: true), ''),
  }.where((tag) => tag.isNotEmpty).take(suggestedHashtags);
  return [
    title.trim(),
    about.trim(),
    hashtags.map((tag) => '#$tag').join(' '),
  ].where((part) => part.isNotEmpty).join('\n\n');
}

/// What LinkedIn would refuse, in words for the user. Null when all is fine.
/// Checked before rendering, which can take minutes.
String? linkedInProblem(String text, {required int durationMs}) {
  if (durationMs < 3000) return 'LinkedIn wants at least 3 seconds.';
  if (durationMs > 15 * 60000) return 'LinkedIn takes at most 15 minutes.';
  if (text.length > maxLinkedInText) {
    return 'The text has ${text.length} characters. LinkedIn allows $maxLinkedInText.';
  }
  return null;
}

/// The size of the short side. LinkedIn takes up to 4096 × 2304, and no side may be more than 2.4
/// times the other. Null when the picture does not fit.
int? linkedInHeight(num width, num height, int chosen) {
  final ratio = max(width, height) / min(width, height);
  if (ratio > 2.4) return null;
  for (final side in [chosen, 1440, 1080, 720]) {
    final long = side * ratio;
    final (w, h) = width >= height ? (long, side) : (side, long);
    if (side <= chosen && w <= 4096 && h <= 2304) return side;
  }
  return null;
}

/// The chosen bitrate, or less when the file would not fit in LinkedIn's 500 MB. Leaves a tenth free,
/// because an export does not hit its bitrate exactly.
int linkedInMbps(int chosen, int durationMs) =>
    min(min(chosen, 30), max(1, (450 * 8000 / durationMs - .192).floor()));
