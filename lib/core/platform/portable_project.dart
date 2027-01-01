import 'dart:convert';

import '../../features/editor/domain/edit_model.dart';

/// Platform-independent reference to a source media stream inside a project.
/// Avoids storing absolute OS paths as the only source reference.
class PortableMediaSource {
  const PortableMediaSource({
    required this.id,
    required this.kind,
    required this.relativePath,
    required this.mimeType,
    required this.codec,
    required this.offsetMs,
    required this.durationMs,
    this.width,
    this.height,
    this.fps,
    this.sampleRate,
    this.channels,
    this.bytes,
    this.interrupted = false,
  });

  final String id;
  final String kind; // 'screen', 'camera', 'microphone', 'composite'
  final String relativePath; // e.g. 'Media/screen.webm' or 'Media/sources.mov'
  final String mimeType;
  final String codec;
  final double offsetMs;
  final int durationMs;
  final int? width;
  final int? height;
  final double? fps;
  final int? sampleRate;
  final int? channels;
  final int? bytes;
  final bool interrupted;

  Json toJson() => {
    'id': id,
    'kind': kind,
    'relativePath': relativePath,
    'mimeType': mimeType,
    'codec': codec,
    'offsetMs': offsetMs,
    'durationMs': durationMs,
    if (width != null) 'width': width,
    if (height != null) 'height': height,
    if (fps != null) 'fps': fps,
    if (sampleRate != null) 'sampleRate': sampleRate,
    if (channels != null) 'channels': channels,
    if (bytes != null) 'bytes': bytes,
    'interrupted': interrupted,
  };

  factory PortableMediaSource.fromJson(Json json) {
    final relative = (json['relativePath'] as String?) ?? '';
    if (relative.isEmpty ||
        relative.startsWith('/') ||
        relative.contains('..') ||
        relative.contains('\\')) {
      throw const FormatException(
        'Media source must use a safe relative project path.',
      );
    }
    return PortableMediaSource(
      id: (json['id'] as String?) ?? '',
      kind: (json['kind'] as String?) ?? 'composite',
      relativePath: relative,
      mimeType: (json['mimeType'] as String?) ?? 'application/octet-stream',
      codec: (json['codec'] as String?) ?? 'unknown',
      offsetMs: (json['offsetMs'] as num?)?.toDouble() ?? 0.0,
      durationMs: (json['durationMs'] as num?)?.round() ?? 0,
      width: (json['width'] as num?)?.round(),
      height: (json['height'] as num?)?.round(),
      fps: (json['fps'] as num?)?.toDouble(),
      sampleRate: (json['sampleRate'] as num?)?.round(),
      channels: (json['channels'] as num?)?.round(),
      bytes: (json['bytes'] as num?)?.round(),
      interrupted: json['interrupted'] == true,
    );
  }
}

/// Versioned portable RECedit project format readable across macOS, Web, and Android.
class PortableProjectManifest {
  const PortableProjectManifest({
    required this.formatVersion,
    required this.projectId,
    required this.name,
    required this.createdPlatform,
    required this.createdAtIso,
    required this.modifiedAtIso,
    required this.durationMs,
    required this.width,
    required this.height,
    required this.fps,
    required this.flattened,
    required this.sources,
    required this.edit,
    this.initialLayout,
    this.backgroundAsset,
  });

  static const currentVersion = 2;

  final int formatVersion;
  final String projectId;
  final String name;
  final String createdPlatform;
  final String createdAtIso;
  final String modifiedAtIso;
  final int durationMs;
  final int width;
  final int height;
  final double fps;
  final bool flattened;
  final List<PortableMediaSource> sources;
  final Json edit;
  final Json? initialLayout;
  final String? backgroundAsset;

  Json toJson() => {
    'format': 'recedit-portable-project',
    'formatVersion': formatVersion,
    'projectId': projectId,
    'name': name,
    'createdPlatform': createdPlatform,
    'createdAt': createdAtIso,
    'modifiedAt': modifiedAtIso,
    'durationMs': durationMs,
    'width': width,
    'height': height,
    'fps': fps,
    'flattened': flattened,
    'sources': [for (final s in sources) s.toJson()],
    'edit': clone(edit),
    if (initialLayout != null) 'initialLayout': clone(initialLayout!),
    if (backgroundAsset != null) 'backgroundAsset': backgroundAsset,
  };

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  static PortableProjectManifest decode(String raw) {
    final json = jsonDecode(raw);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Portable manifest must be a JSON object.');
    }
    return fromJson(json);
  }

  static PortableProjectManifest fromJson(Json json) {
    // The second name is from before the app was called RECedit.
    if (json['format'] != 'recedit-portable-project' &&
        json['format'] != 'framecast-portable-project') {
      throw const FormatException('Unrecognized RECedit project format.');
    }
    final version = (json['formatVersion'] as num?)?.toInt() ?? 0;
    if (version < 1 || version > currentVersion) {
      throw FormatException('Unsupported project format version: $version');
    }
    final rawSources = json['sources'];
    if (rawSources is! List) {
      throw const FormatException('Portable manifest is missing sources.');
    }
    final bg = json['backgroundAsset'] as String?;
    if (bg != null &&
        (bg.startsWith('/') || bg.contains('..') || bg.contains('\\'))) {
      throw const FormatException('Unsafe background asset path.');
    }
    return PortableProjectManifest(
      formatVersion: version,
      projectId: (json['projectId'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Untitled',
      createdPlatform: (json['createdPlatform'] as String?) ?? 'unknown',
      createdAtIso: (json['createdAt'] as String?) ?? DateTime.now().toIso8601String(),
      modifiedAtIso:
          (json['modifiedAt'] as String?) ?? DateTime.now().toIso8601String(),
      durationMs: (json['durationMs'] as num?)?.round() ?? 0,
      width: (json['width'] as num?)?.round() ?? 1920,
      height: (json['height'] as num?)?.round() ?? 1080,
      fps: (json['fps'] as num?)?.toDouble() ?? 30.0,
      flattened: json['flattened'] == true,
      sources: [
        for (final entry in rawSources)
          PortableMediaSource.fromJson(Map<String, dynamic>.from(entry as Map)),
      ],
      edit: Map<String, dynamic>.from(json['edit'] as Map? ?? {}),
      initialLayout: json['initialLayout'] is Map
          ? Map<String, dynamic>.from(json['initialLayout'] as Map)
          : null,
      backgroundAsset: bg,
    );
  }

  /// Build a portable manifest from a local RECedit project document.
  static PortableProjectManifest fromProjectDocument(
    Json project, {
    required String platform,
  }) {
    final trackIds = project['trackIDs'] as Map?;
    final rawSources = project['sources'] as List?;
    final sources = <PortableMediaSource>[];
    if (rawSources != null) {
      for (final s in rawSources) {
        if (s is Map) {
          final kind = (s['kind'] as String?) ?? 'composite';
          final mime = (s['mime'] as String?) ?? 'video/webm';
          final ext = mime.contains('mp4') ? 'mp4' : 'webm';
          sources.add(
            PortableMediaSource(
              id: (s['id'] as String?) ?? kind,
              kind: kind,
              relativePath: (s['relativePath'] as String?) ?? 'Media/$kind.$ext',
              mimeType: mime,
              codec: (s['codec'] as String?) ?? mime,
              offsetMs: (s['offsetMs'] as num?)?.toDouble() ?? 0.0,
              durationMs: (s['durationMs'] as num?)?.round() ??
                  (project['duration'] as num?)?.round() ??
                  0,
              width: (s['width'] as num?)?.round(),
              height: (s['height'] as num?)?.round(),
              fps: (s['fps'] as num?)?.toDouble(),
              bytes: (s['bytes'] as num?)?.round(),
              interrupted: s['interrupted'] == true,
            ),
          );
        }
      }
    } else {
      final hasTracks = trackIds != null && trackIds.isNotEmpty;
      final ext = platform == 'android' ? 'mp4' : 'mov';
      if (hasTracks) {
        for (final entry in trackIds.entries) {
          final kind = entry.key.toString();
          sources.add(
            PortableMediaSource(
              id: entry.value.toString(),
              kind: kind,
              relativePath: 'Media/sources.$ext',
              mimeType: kind == 'audio' ? 'audio/mp4' : 'video/quicktime',
              codec: kind == 'audio' ? 'aac' : 'h264',
              offsetMs: 0,
              durationMs: (project['duration'] as num?)?.round() ?? 0,
              width: kind == 'audio' ? null : (project['width'] as num?)?.round(),
              height: kind == 'audio' ? null : (project['height'] as num?)?.round(),
              fps: kind == 'audio' ? null : (project['fps'] as num?)?.toDouble(),
              sampleRate:
                  kind == 'audio' ? (project['audioRate'] as num?)?.round() : null,
              channels:
                  kind == 'audio' ? (project['channels'] as num?)?.round() : null,
            ),
          );
        }
      } else {
        sources.add(
          PortableMediaSource(
            id: 'composite',
            kind: 'composite',
            relativePath: 'Media/sources.$ext',
            mimeType: ext == 'mp4' ? 'video/mp4' : 'video/quicktime',
            codec: 'h264',
            offsetMs: 0,
            durationMs: (project['duration'] as num?)?.round() ?? 0,
            width: (project['width'] as num?)?.round(),
            height: (project['height'] as num?)?.round(),
            fps: (project['fps'] as num?)?.toDouble(),
          ),
        );
      }
    }
    return PortableProjectManifest(
      formatVersion: currentVersion,
      projectId: (project['id'] as String?) ?? '',
      name: (project['name'] as String?) ?? 'Recording',
      createdPlatform: platform,
      createdAtIso: DateTime.fromMillisecondsSinceEpoch(
        ((project['created'] as num?)?.toDouble() ?? 0).round() *
            (((project['created'] as num?) ?? 0) > 100000000000 ? 1 : 1000),
      ).toIso8601String(),
      modifiedAtIso: DateTime.fromMillisecondsSinceEpoch(
        ((project['modified'] as num?)?.toDouble() ?? 0).round() *
            (((project['modified'] as num?) ?? 0) > 100000000000 ? 1 : 1000),
      ).toIso8601String(),
      durationMs: (project['duration'] as num?)?.round() ?? 0,
      width: (project['width'] as num?)?.round() ?? 1920,
      height: (project['height'] as num?)?.round() ?? 1080,
      fps: (project['fps'] as num?)?.toDouble() ?? 30.0,
      flattened: project['flattened'] == true,
      sources: sources,
      edit: Map<String, dynamic>.from(project['edit'] as Map? ?? {}),
      initialLayout: project['initialLayout'] is Map
          ? Map<String, dynamic>.from(project['initialLayout'] as Map)
          : null,
      backgroundAsset: project['edit']?['layout']?['imageID'] as String?,
    );
  }
}
