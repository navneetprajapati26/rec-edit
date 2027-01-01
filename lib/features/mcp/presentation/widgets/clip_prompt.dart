import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../editor/domain/track_model.dart';

/// Identifies what kind of timeline/library selection an AI prompt describes.
enum ClipPromptSelectionType { clip, group, asset }

/// Default maximum character count for bounded script and transcript excerpts.
const int defaultMaxExcerptChars = 1500;

/// Suffix appended when a script or transcript excerpt exceeds the limit.
const String _truncatedSuffix = ' [...truncated]';

/// Warning emitted when the local MCP server is stopped.
const String mcpOffWarning =
    'WARNING: RECedit MCP server is currently OFF. Turn it on in RECedit before sending tool calls.';

/// Warning emitted whenever a prompt includes a Bearer token.
const String clipboardClearWarning =
    'Clear your clipboard after pasting this prompt.';

/// Dialog warning banner shown when Bearer token inclusion is toggled on.
const String dialogTokenWarning =
    'Includes your private Bearer token. Clear your clipboard after use.';

const Set<String> _forbiddenSensitiveKeys = {
  'path',
  'filepath',
  'absolutepath',
  'sourcepath',
  'destinationpath',
  'uri',
  'url',
  'bookmark',
  'bookmarkdata',
  'token',
  'bearertoken',
  'credential',
  'credentials',
  'secret',
  'authorization',
};

final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]');
final RegExp _windowsDrivePath = RegExp(r'[A-Za-z]:\\[^\s"\x27,;)\]]+');
final RegExp _fileUri = RegExp(r'file://[^\s"\x27,;)\]]+', caseSensitive: false);
final RegExp _unixAbsPath = RegExp(
  r'(?<![A-Za-z0-9_.:/-])/(?:Users|var|private|tmp|home|Volumes|Library|System|Applications)/[^\s"\x27,;)\]]+',
);
final RegExp _parentTraversalPath = RegExp(
  r'(?:\.\./)+[^\s"\x27,;)\]]*',
);

/// Sanitizes a relative media path for inclusion in exported AI prompts.
///
/// Only relative paths beginning with `Media/` are permitted. Returns `null`
/// for absolute paths, parent-directory traversals (`..`), backslashes,
/// colons (such as drive letters or URI schemes), control characters, or empty
/// segments.
String? sanitizeRelativeMediaPath(String? path) {
  if (path == null) return null;
  final trimmed = path.trim();
  if (trimmed.isEmpty) return null;
  if (_controlChars.hasMatch(trimmed)) return null;
  if (trimmed.startsWith('/')) return null;
  if (trimmed.contains('..')) return null;
  if (trimmed.contains(r'\')) return null;
  if (trimmed.contains(':')) return null;
  if (!trimmed.startsWith('Media/')) return null;
  if (trimmed.length <= 'Media/'.length) return null;
  if (trimmed.endsWith('/')) return null;

  final segments = trimmed.split('/');
  for (final segment in segments) {
    if (segment.isEmpty || segment == '.' || segment == '..') {
      return null;
    }
  }
  return trimmed;
}

/// Strips accidental host filesystem path patterns from free-form text fields.
String? _scrubHostPaths(Object? value) {
  if (value is! String) return null;
  var result = value;
  result = result.replaceAll(_fileUri, '[redacted-path]');
  result = result.replaceAll(_windowsDrivePath, '[redacted-path]');
  result = result.replaceAll(_unixAbsPath, '[redacted-path]');
  result = result.replaceAll(_parentTraversalPath, '[redacted-path]');
  return result;
}

String? _boundExcerpt(String? raw, {int maxChars = defaultMaxExcerptChars}) {
  if (raw == null) return null;
  final scrubbed = _scrubHostPaths(raw)?.trim();
  if (scrubbed == null || scrubbed.isEmpty) return null;
  if (scrubbed.length <= maxChars) return scrubbed;

  final budget = max(0, maxChars - _truncatedSuffix.length);
  if (budget == 0) return _truncatedSuffix.trimLeft();

  var cut = scrubbed.substring(0, budget);
  final lastSpace = cut.lastIndexOf(RegExp(r'\s'));
  if (lastSpace > (budget * 0.8).floor()) {
    cut = cut.substring(0, lastSpace);
  }
  return '${cut.trimRight()}$_truncatedSuffix';
}

/// Formats milliseconds as `HH:MM:SS.mmm`.
String formatTimelineDuration(int durationMs) {
  final clamped = max(0, durationMs);
  final hours = clamped ~/ 3600000;
  final minutes = (clamped % 3600000) ~/ 60000;
  final seconds = (clamped % 60000) ~/ 1000;
  final millis = clamped % 1000;
  return '${hours.toString().padLeft(2, '0')}:'
      '${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}.'
      '${millis.toString().padLeft(3, '0')}';
}

String _formatFps(double fps) {
  if (fps == fps.roundToDouble()) {
    return fps.toInt().toString();
  }
  return fps.toString();
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num && value.isFinite) return value.round();
  if (value is String) return int.tryParse(value);
  return null;
}

num? _asNum(Object? value) {
  if (value is num && value.isFinite) return value;
  if (value is String) return num.tryParse(value);
  return null;
}

bool? _asBool(Object? value) {
  if (value is bool) return value;
  return null;
}

String? _stringId(Map<String, dynamic> map, String primary, String fallback) {
  final first = map[primary];
  if (first is String && first.isNotEmpty) return first;
  final second = map[fallback];
  if (second is String && second.isNotEmpty) return second;
  return null;
}

Object? _sanitizeJsonValue(Object? value) {
  if (value == null || value is bool || value is num) return value;
  if (value is String) return _scrubHostPaths(value);
  if (value is List) {
    return [for (final item in value) _sanitizeJsonValue(item)];
  }
  if (value is Map) {
    final sanitized = <String, dynamic>{};
    for (final entry in value.entries) {
      final key = entry.key.toString();
      if (_forbiddenSensitiveKeys.contains(key.toLowerCase())) continue;
      if (key.toLowerCase() == 'relativemediapath' ||
          key.toLowerCase() == 'relativepath') {
        sanitized[key] = sanitizeRelativeMediaPath(entry.value as String?);
      } else {
        sanitized[key] = _sanitizeJsonValue(entry.value);
      }
    }
    return sanitized;
  }
  return null;
}

Map<String, dynamic> _extractMetadata(
  Map<String, dynamic> primary, [
  Map<String, dynamic>? fallback,
]) {
  final primaryMeta = primary['metadata'] is Map
      ? Map<String, dynamic>.from(primary['metadata'] as Map)
      : const <String, dynamic>{};
  final fallbackMeta = fallback != null && fallback['metadata'] is Map
      ? Map<String, dynamic>.from(fallback['metadata'] as Map)
      : const <String, dynamic>{};

  Object? pick(String key) {
    if (primaryMeta.containsKey(key) && primaryMeta[key] != null) {
      return primaryMeta[key];
    }
    if (fallbackMeta.containsKey(key) && fallbackMeta[key] != null) {
      return fallbackMeta[key];
    }
    return null;
  }

  return <String, dynamic>{
    'prompt': _scrubHostPaths(pick('prompt')),
    'scriptBeatRef': _scrubHostPaths(pick('scriptBeatRef')),
    'transcriptRef': _scrubHostPaths(pick('transcriptRef')),
  };
}

String? _pickRelativeMediaPath(
  Map<String, dynamic> clip,
  Map<String, dynamic>? asset,
) {
  final candidates = [
    clip['relativeMediaPath'],
    clip['relativePath'],
    asset?['relativeMediaPath'],
    asset?['relativePath'],
  ];
  for (final candidate in candidates) {
    if (candidate is String) {
      final sanitized = sanitizeRelativeMediaPath(candidate);
      if (sanitized != null) return sanitized;
    }
  }
  return null;
}

Map<String, dynamic> _sanitizeClip(
  Map<String, dynamic> clip,
  Map<String, Map<String, dynamic>> assetIndex,
  List<Map<String, dynamic>> tracks,
) {
  final assetId = clip['assetId'] is String ? clip['assetId'] as String : null;
  final asset = assetId != null ? assetIndex[assetId] : null;
  final timelineStartMs = _asInt(clip['timelineStartMs']);
  final sourceStartMs = _asInt(clip['sourceStartMs']);
  final sourceEndMs = _asInt(clip['sourceEndMs']);
  var timelineEndMs = _asInt(clip['timelineEndMs']);
  if (timelineEndMs == null &&
      timelineStartMs != null &&
      sourceStartMs != null &&
      sourceEndMs != null &&
      sourceEndMs >= sourceStartMs) {
    timelineEndMs = timelineStartMs + (sourceEndMs - sourceStartMs);
  }

  final rawLayerOverride = clip['layerOverride'];
  final layerOverride = rawLayerOverride is Map
      ? _sanitizeJsonValue(rawLayerOverride)
      : null;

  return <String, dynamic>{
    'clipId': _stringId(clip, 'clipId', 'id'),
    'assetId': assetId,
    'label': _scrubHostPaths(clip['label'] ?? clip['name'] ?? asset?['label']),
    'kind': _scrubHostPaths(clip['kind'] ?? asset?['kind']),
    'origin': _scrubHostPaths(clip['origin'] ?? asset?['origin']),
    'trackId': clip['trackId'],
    'track': _scrubHostPaths(trackById(tracks, clip['trackId'])?['name']),
    'sourceRole': clip['sourceRole'],
    'placeholder':
        _asBool(clip['placeholder']) ?? _asBool(asset?['placeholder']) ?? false,
    'relativeMediaPath': _pickRelativeMediaPath(clip, asset),
    'timelineStartMs': timelineStartMs,
    'timelineEndMs': timelineEndMs,
    'sourceStartMs': sourceStartMs,
    'sourceEndMs': sourceEndMs,
    'mediaDurationMs':
        _asInt(clip['mediaDurationMs']) ??
        _asInt(asset?['mediaDurationMs']) ??
        _asInt(asset?['durationMs']),
    'fitMode': _scrubHostPaths(clip['fitMode']),
    'muted': _asBool(clip['muted']),
    'volume': _asNum(clip['volume']),
    'layerOverride': layerOverride,
    'metadata': _extractMetadata(clip, asset),
  };
}

Map<String, dynamic> _sanitizeAsset(Map<String, dynamic> asset) {
  final rawRelative = asset['relativeMediaPath'] ?? asset['relativePath'];
  return <String, dynamic>{
    'assetId': _stringId(asset, 'assetId', 'id'),
    'label': _scrubHostPaths(asset['label'] ?? asset['name']),
    'kind': _scrubHostPaths(asset['kind']),
    'origin': _scrubHostPaths(asset['origin']),
    'placeholder': _asBool(asset['placeholder']) ?? false,
    'relativeMediaPath': rawRelative is String
        ? sanitizeRelativeMediaPath(rawRelative)
        : null,
    'mediaDurationMs':
        _asInt(asset['mediaDurationMs']) ?? _asInt(asset['durationMs']),
    'width': _asInt(asset['width']),
    'height': _asInt(asset['height']),
    'fps': _asNum(asset['fps']),
    'hasAudio': _asBool(asset['hasAudio']),
    'metadata': _extractMetadata(asset),
  };
}

int _clipStart(Map<String, dynamic> clip) => _asInt(clip['timelineStartMs']) ?? 0;

int _clipEnd(Map<String, dynamic> clip) {
  final end = _asInt(clip['timelineEndMs']);
  if (end != null) return end;
  final start = _asInt(clip['timelineStartMs']) ?? 0;
  final sourceStart = _asInt(clip['sourceStartMs']);
  final sourceEnd = _asInt(clip['sourceEndMs']);
  if (sourceStart != null && sourceEnd != null && sourceEnd >= sourceStart) {
    return start + (sourceEnd - sourceStart);
  }
  return start;
}

({List<Map<String, dynamic>> before, List<Map<String, dynamic>> after})
_computeNeighbors({
  required List<Map<String, dynamic>> anchorClips,
  required List<Map<String, dynamic>> allClips,
  required int maxNeighborClips,
}) {
  final limit = max(0, maxNeighborClips);
  if (limit == 0 || anchorClips.isEmpty || allClips.isEmpty) {
    return (before: const [], after: const []);
  }

  final selectedIds = <String>{
    for (final clip in anchorClips)
      if (_stringId(clip, 'clipId', 'id') != null)
        _stringId(clip, 'clipId', 'id')!,
  };

  var rangeStart = _clipStart(anchorClips.first);
  var rangeEnd = _clipEnd(anchorClips.first);
  for (final clip in anchorClips.skip(1)) {
    rangeStart = min(rangeStart, _clipStart(clip));
    rangeEnd = max(rangeEnd, _clipEnd(clip));
  }

  final candidates = [
    for (final clip in allClips)
      if (!selectedIds.contains(_stringId(clip, 'clipId', 'id'))) clip,
  ];
  candidates.sort((a, b) {
    final startCmp = _clipStart(a).compareTo(_clipStart(b));
    if (startCmp != 0) return startCmp;
    final endCmp = _clipEnd(a).compareTo(_clipEnd(b));
    if (endCmp != 0) return endCmp;
    final idA = _stringId(a, 'clipId', 'id') ?? '';
    final idB = _stringId(b, 'clipId', 'id') ?? '';
    return idA.compareTo(idB);
  });

  final beforeAll = <Map<String, dynamic>>[];
  final usedBefore = <int>{};
  for (var i = 0; i < candidates.length; i++) {
    final c = candidates[i];
    final start = _clipStart(c);
    final end = _clipEnd(c);
    if (start < rangeStart || (start == rangeStart && end <= rangeStart)) {
      beforeAll.add(c);
      usedBefore.add(i);
    }
  }

  final afterAll = <Map<String, dynamic>>[];
  for (var i = 0; i < candidates.length; i++) {
    if (usedBefore.contains(i)) continue;
    final c = candidates[i];
    if (_clipStart(c) >= rangeEnd) {
      afterAll.add(c);
    }
  }

  final beforeStart = max(0, beforeAll.length - limit);
  return (
    before: beforeAll.sublist(beforeStart),
    after: afterAll.take(limit).toList(),
  );
}

/// Builds a sanitized, structured AI prompt for editing or replacing selected
/// RECedit clips, groups, or assets through the local MCP server.
///
/// Security invariants:
/// - Raw host filesystem paths are stripped/rejected.
/// - Bearer credentials are NEVER emitted unless
///   [includeConnectionConfig] is `true` AND [bearerToken] is non-empty.
/// - No shell commands or permanent deletion instructions are included.
String buildClipPrompt({
  required String projectName,
  required String projectId,
  required int editRevision,
  required int canvasWidth,
  required int canvasHeight,
  required double fps,
  required int totalTimelineDurationMs,
  required String mcpEndpoint,
  required bool mcpRunning,
  required ClipPromptSelectionType selectionType,
  String? groupId,
  String? groupName,
  required List<Map<String, dynamic>> selectedClips,
  required List<Map<String, dynamic>> assets,
  List<Map<String, dynamic>> allClips = const [],
  String? scriptText,
  String? transcriptExcerpt,
  List<Map<String, dynamic>> tracks = const [],
  int schemaVersion = 3,
  bool includeConnectionConfig = false,
  String? bearerToken,
  int maxNeighborClips = 3,
}) {
  const pretty = JsonEncoder.withIndent('  ');

  final assetIndex = <String, Map<String, dynamic>>{};
  for (final asset in assets) {
    final id = _stringId(asset, 'assetId', 'id');
    if (id != null) assetIndex[id] = asset;
  }

  final safeProjectName = _scrubHostPaths(projectName) ?? projectName;
  final safeGroupName = _scrubHostPaths(groupName);
  final sanitizedSelectedClips = [
    for (final clip in selectedClips) _sanitizeClip(clip, assetIndex, tracks),
  ];

  // For pure asset selection (or when clips reference assets), include sanitized asset entries.
  final selectedAssetIds = <String>{
    for (final clip in selectedClips)
      if (clip['assetId'] is String && (clip['assetId'] as String).isNotEmpty)
        clip['assetId'] as String,
  };
  final sanitizedAssets = <Map<String, dynamic>>[
    if (selectionType == ClipPromptSelectionType.asset)
      for (final asset in assets) _sanitizeAsset(asset)
    else
      for (final asset in assets)
        if (selectedAssetIds.contains(_stringId(asset, 'assetId', 'id')))
          _sanitizeAsset(asset),
  ];

  final anchorClips = selectedClips.isNotEmpty
      ? selectedClips
      : (selectionType == ClipPromptSelectionType.asset
            ? [
                for (final clip in allClips)
                  if (assets.any(
                    (a) => _stringId(a, 'assetId', 'id') == clip['assetId'],
                  ))
                    clip,
              ]
            : const <Map<String, dynamic>>[]);

  final neighbors = _computeNeighbors(
    anchorClips: anchorClips,
    allClips: allClips,
    maxNeighborClips: maxNeighborClips,
  );

  final boundedScript = _boundExcerpt(scriptText);
  final boundedTranscript = _boundExcerpt(transcriptExcerpt);

  final buffer = StringBuffer();
  buffer.writeln('RECedit Multi-Clip AI Edit Prompt');
  buffer.writeln('===================================');
  buffer.writeln();

  if (!mcpRunning) {
    buffer.writeln(mcpOffWarning);
    buffer.writeln();
  }

  // Project header.
  buffer.writeln('## Project Context');
  buffer.writeln('- Project Name: $safeProjectName');
  buffer.writeln('- Project ID: $projectId');
  buffer.writeln('- Schema Version: $schemaVersion');
  buffer.writeln('- Edit Revision: $editRevision');
  buffer.writeln(
    '- Canvas: $canvasWidth × $canvasHeight @ ${_formatFps(fps)} fps',
  );
  buffer.writeln(
    '- Total Timeline Duration: ${totalTimelineDurationMs}ms '
    '(${formatTimelineDuration(totalTimelineDurationMs)})',
  );
  buffer.writeln('- MCP Endpoint: $mcpEndpoint');
  buffer.writeln('- MCP Status: ${mcpRunning ? 'ON' : 'OFF'}');
  buffer.writeln();

  // Selection summary.
  buffer.writeln('## Selection Summary');
  buffer.writeln('- selectionType: ${selectionType.name}');
  if (selectionType == ClipPromptSelectionType.group) {
    if (groupId != null && groupId.isNotEmpty) {
      buffer.writeln('- groupId: $groupId');
    }
    if (safeGroupName != null && safeGroupName.isNotEmpty) {
      buffer.writeln('- groupName: $safeGroupName');
    }
  }
  if (sanitizedSelectedClips.isNotEmpty) {
    buffer.writeln('- Selected Clips: ${sanitizedSelectedClips.length}');
  }
  if (selectionType == ClipPromptSelectionType.asset) {
    buffer.writeln('- Selected Assets: ${sanitizedAssets.length}');
  }
  buffer.writeln();

  // Selected clips JSON block.
  if (sanitizedSelectedClips.isNotEmpty) {
    buffer.writeln('## Selected Clips (JSON)');
    buffer.writeln('```json');
    buffer.writeln(pretty.convert(sanitizedSelectedClips));
    buffer.writeln('```');
    buffer.writeln();
  }

  // Selected assets JSON block (always for asset selection, or when referenced).
  if (selectionType == ClipPromptSelectionType.asset &&
      sanitizedAssets.isNotEmpty) {
    buffer.writeln('## Selected Assets (JSON)');
    buffer.writeln('```json');
    buffer.writeln(pretty.convert(sanitizedAssets));
    buffer.writeln('```');
    buffer.writeln();
  }

  // Neighbor clips context window.
  if (neighbors.before.isNotEmpty || neighbors.after.isNotEmpty) {
    final neighborPayload = <String, dynamic>{
      'before': [for (final c in neighbors.before) _sanitizeClip(c, assetIndex, tracks)],
      'after': [for (final c in neighbors.after) _sanitizeClip(c, assetIndex, tracks)],
    };
    buffer.writeln(
      '## Neighbor Clips Context (max $maxNeighborClips per side)',
    );
    buffer.writeln('```json');
    buffer.writeln(pretty.convert(neighborPayload));
    buffer.writeln('```');
    buffer.writeln();
  }

  // Bounded script and transcript excerpts.
  if (boundedScript != null) {
    buffer.writeln('## Script Excerpt');
    buffer.writeln(boundedScript);
    buffer.writeln();
  }
  if (boundedTranscript != null) {
    buffer.writeln('## Transcript Excerpt');
    buffer.writeln(boundedTranscript);
    buffer.writeln();
  }

  // Phase 10 MCP workflow instructions.
  buffer.writeln('## MCP Instructions');
  buffer.writeln(
    'Follow this safe, revision-guarded workflow against the local RECedit MCP server:',
  );
  buffer.writeln(
    'Your tool list shows the most useful tools. Look up any other one with '
    '`find_tools` and run it with `call_tool`.',
  );
  buffer.writeln(
    '1. Inspect current project state before making changes: call '
    '`list_project_assets` and `list_timeline_clips`; `get_clip_details`, '
    '`list_tracks` and `list_clip_groups` give more. Tracks are listed front '
    'to back.',
  );
  buffer.writeln(
    '2. To bring in media, ask the user to put files in the import folder '
    'chosen in Settings → MCP integration, then use `list_import_files` and '
    '`import_files`. For a file only you have, upload it: '
    '`begin_visual_upload` -> `append_visual_chunk` -> `commit_asset_upload` '
    '(pass `replaceClipId` to replace a placeholder or clip atomically). '
    'Plan visuals that do not exist yet with `create_ai_placeholder`.',
  );
  buffer.writeln(
    '3. For narration, speak text with a voice of this device: `list_voices`, '
    'then `create_voice_clip`. Your own voice audio goes in like other media.',
  );
  buffer.writeln(
    '4. To edit timeline placement or grouping, use `add_clip_to_timeline`, '
    '`move_clip`, `update_clip`, `split_clip`, `remove_clip` (timeline-only, '
    'non-destructive), `replace_clip_asset`, `group_clips`, `ungroup_clips`, '
    'and `update_group`. Pass `trackId` to choose a track, and change stacking '
    'with `reorder_track`. To cut time out of every track at once, use '
    '`execute_edit_plan` with `trim_video` or `remove_ranges`.',
  );
  buffer.writeln(
    '5. Always default mutating calls to `previewOnly: true` first to verify '
    'timing and layout before applying. Results list only what changed; pass '
    '`detail: "full"` when you need the whole state.',
  );
  buffer.writeln(
    '6. Guard every edit call with `revision: $editRevision` (re-read the '
    'latest revision if a conflict is returned).',
  );
  buffer.writeln(
    '7. After applying and verifying edits, call `save_project` to persist '
    'changes safely.',
  );

  // Optional MCP connection config block (strictly gated).
  final trimmedToken = bearerToken?.trim();
  final shouldIncludeToken =
      includeConnectionConfig &&
      trimmedToken != null &&
      trimmedToken.isNotEmpty;
  if (shouldIncludeToken) {
    final config = pretty.convert({
      'servers': {
        'recedit': {
          'type': 'http',
          'url': mcpEndpoint,
          'headers': {'Authorization': 'Bearer $trimmedToken'},
        },
      },
    });
    buffer.writeln();
    buffer.writeln('## MCP Connection Config');
    buffer.writeln('WARNING: $clipboardClearWarning');
    buffer.writeln();
    buffer.writeln('Authorization header: `Bearer $trimmedToken`');
    buffer.writeln();
    buffer.writeln('```json');
    buffer.writeln(config);
    buffer.writeln('```');
  }

  return buffer.toString();
}

/// Callback that generates the prompt text for the dialog preview and copy
/// action, optionally embedding the MCP connection config and [bearerToken].
typedef ClipPromptBuilder =
    String Function({bool includeConnectionConfig, String? bearerToken});

/// Shows a reusable modal dialog displaying a sanitized AI clip prompt with an
/// opt-in toggle (default OFF) to include the MCP connection JSON and Bearer
/// token.
///
/// Returns `true` if the prompt was copied to the clipboard, `false` if
/// cancelled, or `null` if dismissed.
Future<bool?> showCopyClipPromptDialog({
  required BuildContext context,
  required ClipPromptBuilder promptBuilder,
  Future<String> Function()? fetchToken,
  String title = 'Copy AI Prompt',
  String? subtitle,
  bool mcpRunning = true,
  String? copiedMessage,
}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => _CopyClipPromptDialog(
      promptBuilder: promptBuilder,
      fetchToken: fetchToken,
      title: title,
      subtitle: subtitle,
      mcpRunning: mcpRunning,
      copiedMessage: copiedMessage,
    ),
  );
}

class _CopyClipPromptDialog extends StatefulWidget {
  const _CopyClipPromptDialog({
    required this.promptBuilder,
    this.fetchToken,
    required this.title,
    this.subtitle,
    required this.mcpRunning,
    this.copiedMessage,
  });

  final ClipPromptBuilder promptBuilder;
  final Future<String> Function()? fetchToken;
  final String title;
  final String? subtitle;
  final bool mcpRunning;
  final String? copiedMessage;

  @override
  State<_CopyClipPromptDialog> createState() => _CopyClipPromptDialogState();
}

class _CopyClipPromptDialogState extends State<_CopyClipPromptDialog> {
  bool _includeConnectionConfig = false;
  bool _loadingToken = false;
  String? _token;
  String? _tokenError;

  String get _currentPrompt => widget.promptBuilder(
    includeConnectionConfig: _includeConnectionConfig && _token != null,
    bearerToken: _includeConnectionConfig ? _token : null,
  );

  Future<void> _onToggleConnectionConfig(bool value) async {
    if (!value) {
      setState(() {
        _includeConnectionConfig = false;
        _tokenError = null;
      });
      return;
    }

    final fetcher = widget.fetchToken;
    if (fetcher == null) {
      setState(() {
        _includeConnectionConfig = false;
        _tokenError = 'Bearer token provider is unavailable.';
      });
      return;
    }

    if (_token != null && _token!.trim().isNotEmpty) {
      setState(() {
        _includeConnectionConfig = true;
        _tokenError = null;
      });
      return;
    }

    setState(() {
      _loadingToken = true;
      _tokenError = null;
    });

    try {
      final fetched = (await fetcher()).trim();
      if (!mounted) return;
      if (fetched.isEmpty) {
        setState(() {
          _loadingToken = false;
          _includeConnectionConfig = false;
          _tokenError = 'Bearer token is empty.';
        });
        return;
      }
      setState(() {
        _token = fetched;
        _loadingToken = false;
        _includeConnectionConfig = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingToken = false;
        _includeConnectionConfig = false;
        _tokenError = 'Could not load Bearer token.';
      });
    }
  }

  Future<void> _copyPrompt() async {
    final text = _currentPrompt;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    Navigator.of(context).pop(true);
    final notice = widget.copiedMessage;
    if (notice != null && notice.isNotEmpty) {
      messenger?.showSnackBar(SnackBar(content: Text(notice)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final promptText = _currentPrompt;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.auto_awesome_outlined, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (widget.subtitle != null &&
                            widget.subtitle!.isNotEmpty)
                          Text(
                            widget.subtitle!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => Navigator.of(context).pop(false),
                  ),
                ],
              ),
              if (!widget.mcpRunning) ...[
                const SizedBox(height: 12),
                _WarningBanner(
                  icon: Icons.power_off_outlined,
                  message: mcpOffWarning,
                  backgroundColor: colorScheme.errorContainer,
                  foregroundColor: colorScheme.onErrorContainer,
                ),
              ],
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: const Text(
                  'Include MCP connection JSON & Bearer token',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
                subtitle: _loadingToken
                    ? const Text('Loading Bearer token...')
                    : (widget.fetchToken == null
                          ? const Text('Token unavailable in this view')
                          : null),
                value: _includeConnectionConfig,
                onChanged: (_loadingToken || widget.fetchToken == null)
                    ? null
                    : _onToggleConnectionConfig,
              ),
              if (_includeConnectionConfig) ...[
                const SizedBox(height: 4),
                _WarningBanner(
                  icon: Icons.warning_amber_rounded,
                  message: dialogTokenWarning,
                  backgroundColor: colorScheme.tertiaryContainer,
                  foregroundColor: colorScheme.onTertiaryContainer,
                ),
              ],
              if (_tokenError != null) ...[
                const SizedBox(height: 4),
                Text(
                  _tokenError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Expanded(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      promptText,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _loadingToken ? null : _copyPrompt,
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Copy Prompt'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WarningBanner extends StatelessWidget {
  const _WarningBanner({
    required this.icon,
    required this.message,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final IconData icon;
  final String message;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: foregroundColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                color: foregroundColor,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
