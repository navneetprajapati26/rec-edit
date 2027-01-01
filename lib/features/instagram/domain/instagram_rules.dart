import 'dart:math';

const maxInstagramCaption = 2200;
const maxInstagramHashtags = 30;
const maxInstagramMentions = 20;

/// A few good hashtags help more than many. The user can add others.
const suggestedHashtags = 5;

final _hashtag = RegExp(r'#[\p{L}\p{M}\p{N}_]+', unicode: true);
final _mention = RegExp(r'(?<![\w.])@[\w.]+');

/// A first caption from what the project already has.
String instagramCaption(String title, String about, List<String> tags) {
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

/// What Instagram would refuse, in words for the user. Null when all is fine.
/// Checked before rendering, which can take minutes.
String? instagramProblem(String caption, {required int durationMs}) {
  if (durationMs < 3000) return 'A Reel needs at least 3 seconds.';
  if (durationMs > 15 * 60000) return 'A Reel can have at most 15 minutes.';
  if (caption.length > maxInstagramCaption) {
    return 'The caption has ${caption.length} characters. Instagram allows $maxInstagramCaption.';
  }
  final hashtags = _hashtag.allMatches(caption).length;
  if (hashtags > maxInstagramHashtags) {
    return 'The caption has $hashtags hashtags. Instagram allows $maxInstagramHashtags.';
  }
  final mentions = _mention.allMatches(caption).length;
  if (mentions > maxInstagramMentions) {
    return 'The caption has $mentions @-mentions. Instagram allows $maxInstagramMentions.';
  }
  return null;
}

/// The size of the short side. Instagram takes at most 1920 pixels in width. Null when even the
/// smallest export is wider.
int? instagramHeight(num width, num height, int chosen) {
  for (final side in [if (chosen < 1080) chosen, 1080, 720]) {
    if (width * side / min(width, height) <= 1920) return side;
  }
  return null;
}

/// The chosen bitrate, or less when the file would not fit in Instagram's 300 MB. Leaves a tenth free,
/// because an export does not hit its bitrate exactly.
int instagramMbps(int chosen, int durationMs) =>
    min(min(chosen, 25), max(1, (270 * 8000 / durationMs - .192).floor()));
