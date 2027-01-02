import '../../instagram/domain/instagram_rules.dart';
import '../../linkedin/domain/linkedin_rules.dart';

/// Services that get the video. The names are also the keys of the saved texts.
enum PublishPlatform {
  youTube('YouTube'),
  instagram('Instagram'),
  linkedIn('LinkedIn');

  const PublishPlatform(this.label);
  final String label;
}

/// What each platform gets. A text that was not written for one platform follows the project's title,
/// description and tags. The saved names match `PublishTexts` in Swift.
class PublishTexts {
  PublishTexts(Map<String, dynamic> project)
    : _own = {
        if (project['publishTexts'] case final Map<dynamic, dynamic> all)
          for (final platform in PublishPlatform.values)
            if (all[platform.name] case final Map<dynamic, dynamic> texts)
              platform: Map<String, dynamic>.from(texts),
      },
      _title = '${project['name'] ?? ''}'.trim(),
      _about = '${project['description'] ?? ''}',
      _tags = _strings(project['tags']);

  final Map<PublishPlatform, Map<String, dynamic>> _own;
  final String _title, _about;
  final List<String> _tags;

  static List<String> _strings(Object? value) => [
    if (value is List)
      for (final item in value)
        if (item is String) item,
  ];

  String _text(PublishPlatform platform, String key, String fallback) =>
      switch (_own[platform]?[key]) {
        final String text => text,
        _ => fallback,
      };

  String get youTubeTitle => _text(PublishPlatform.youTube, 'title', _title);
  String get youTubeAbout =>
      _text(PublishPlatform.youTube, 'description', _about);
  List<String> get youTubeTags => _own[PublishPlatform.youTube]?['tags'] is List
      ? _strings(_own[PublishPlatform.youTube]!['tags'])
      : _tags;
  String get caption => _text(
    PublishPlatform.instagram,
    'caption',
    instagramCaption(_title, _about, _tags),
  );
  String get linkedInTitle => _text(PublishPlatform.linkedIn, 'title', _title);
  String get linkedInPost => _text(
    PublishPlatform.linkedIn,
    'text',
    linkedInText(_title, _about, _tags),
  );

  /// Whether something was written for this platform alone.
  bool isOwn(PublishPlatform platform) => _own[platform]?.isNotEmpty ?? false;

  /// What the platform would get now.
  Map<String, dynamic> of(PublishPlatform platform) => switch (platform) {
    PublishPlatform.youTube => {
      'title': youTubeTitle,
      'description': youTubeAbout,
      'tags': youTubeTags,
    },
    PublishPlatform.instagram => {'caption': caption},
    PublishPlatform.linkedIn => {'title': linkedInTitle, 'text': linkedInPost},
  };

  /// The texts to save after a change. [changes] of null lets the platform follow the project again.
  /// Null when nothing is left.
  Map<String, dynamic>? changed(
    PublishPlatform platform,
    Map<String, dynamic>? changes,
  ) {
    final next = {
      for (final entry in _own.entries)
        if (entry.value.isNotEmpty) entry.key.name: {...entry.value},
    };
    if (changes == null) {
      next.remove(platform.name);
    } else if (changes.isNotEmpty) {
      next[platform.name] = {...?next[platform.name], ...changes};
    }
    return next.isEmpty ? null : next;
  }
}

/// The tags in a text with commas, without repeats.
List<String> tagsFrom(String text) {
  final seen = <String>{};
  return [
    for (final part in text.split(','))
      if (part.trim() case final tag
          when tag.isNotEmpty && seen.add(tag.toLowerCase()))
        tag,
  ];
}
