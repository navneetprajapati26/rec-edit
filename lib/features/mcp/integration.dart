import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'catalog.dart';
import '../editor/commands.dart';
import '../editor/inspection.dart';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/platform_selection.dart';
import '../../generated/recorder.g.dart';
import '../editor/edit_model.dart';
import '../editor/editor_controller.dart';
import '../editor/speech.dart';
import '../editor/track_model.dart';
import '../library/workspace.dart';
import '../silence/proposal.dart';
import 'bridge_client.dart';
import 'permissions.dart';
import 'tools.dart';
import 'server.dart';

part 'control.dart';
part 'plans.dart';
part 'inspect.dart';

final integrationProvider = ChangeNotifierProvider(
  (ref) => Integration(
    ref.read(workspaceProvider),
    capabilities: ref.read(platformBundleProvider).capabilities,
  ),
);
const rights = [
  'Read project information',
  'Analyze audio',
  'Create proposals',
  'Preview proposals',
  'Apply timeline changes',
  'Read thumbnails',
  'Extract images',
  'Original source frames',
  'Webcam content',
  'Analyze visual activity',
  'Edit layout',
  'Modify audio',
  'Control playback and workspace',
  'Manage and save projects',
  'Export video',
  'Recording devices',
  'Manage presets',
  'Inspect timeline images',
  'Library access',
  'Edit project script',
  'Analyze speech and transcripts',
  'Import & sync generated visual clips',
  'Manage project assets, clips & groups',
];

class Integration extends ChangeNotifier implements McpLifecycle {
  Integration(this.workspace, {this.capabilities}) {
    if (capabilities?.isWeb != true) {
      McpLifecycle.setUp(this);
    }
  }
  @override
  Future<void> stopServer() => stop();
  final Workspace workspace;
  final PlatformCapabilities? capabilities;
  late final server = McpServerService(invoke);
  bool _disposed = false;
  late final bridge = McpBridgeClient(
    invoke,
    onChanged: () {
      if (!_disposed) notifyListeners();
    },
  );
  static const defaultAllowed = <int>{0, 1, 2, 3};
  static const defaultAsk = <int>{
    5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 18, 19, 20, 21, 22,
  };
  final allowed = <int>{...defaultAllowed};
  final ask = <int>{...defaultAsk};
  final granted = <int>{};
  bool get allPermissionsAllowed => allowed.length == rights.length;
  bool get defaultPermissions =>
      setEquals(allowed, defaultAllowed) && setEquals(ask, defaultAsk);

  McpAccess accessOf(int right) => allowed.contains(right)
      ? McpAccess.allow
      : ask.contains(right)
      ? McpAccess.ask
      : McpAccess.off;

  /// Gives every permission in [changed] the same access, in one update.
  void setAccess(Iterable<int> changed, McpAccess access) {
    allowed.removeAll(changed);
    ask.removeAll(changed);
    if (access == McpAccess.allow) allowed.addAll(changed);
    if (access == McpAccess.ask) ask.addAll(changed);
    if (access != McpAccess.allow) automatic = false;
    update();
  }

  void allowAllPermissions() =>
      setAccess([for (final (i, _) in rights.indexed) i], McpAccess.allow);

  void resetPermissions() {
    allowed
      ..clear()
      ..addAll(defaultAllowed);
    ask
      ..clear()
      ..addAll(defaultAsk);
    automatic = false;
    update();
  }

  String buildConnectionPrompt(String token) {
    final config = const JsonEncoder.withIndent('  ').convert({
      'servers': {
        'recedit': {
          'type': 'http',
          'url': endpoint,
          'headers': {'Authorization': 'Bearer $token'},
        },
      },
    });
    final active = editor;
    final projectLine = active == null
        ? 'No project is currently open in the editor yet.'
        : 'Active project: "${active.project['name']}" (projectId: "${active.id}", mode: "${active.project['recordingMode'] ?? 'screen_camera'}").';
    return '''Connect to my local RECedit MCP server on macOS.

Endpoint: $endpoint
Bearer Token: $token
$projectLine

MCP Configuration:
```json
$config
```

How to connect:
1. Send HTTP POST requests to $endpoint with headers:
   - Authorization: Bearer $token
   - Content-Type: application/json
   - After initialize, include Mcp-Session-Id from the response header and Mcp-Protocol-Version: 2025-11-25.
2. First call initialize, then send notifications/initialized, then call tools/call.
3. Start by calling get_application_status and get_active_project (and get_project_script / get_timeline if a project is open).
4. For narration & AI visual sync: use analyze_speech / get_narration_segments, upload MP4 clips in <= 48 KB raw base64 chunks via begin_visual_upload -> append_visual_chunk -> commit_visual_upload, place with propose_visual_plan, verify with get_sync_preview, and flush with save_project.
5. For multi-clip projects (Schema v3): inspect with list_project_assets, list_tracks, list_timeline_clips, get_clip_details, and list_clip_groups. Create placeholders with create_ai_placeholder, upload assets via begin_visual_upload -> append_visual_chunk -> commit_asset_upload (optionally passing replaceClipId), and edit with add_clip_to_timeline / move_clip / update_clip / split_clip / remove_clip / replace_clip_asset / group_clips / ungroup_clips / update_group, and tracks with add_track / update_track / reorder_track / delete_track (all previewOnly: true by default). Tracks are listed top to bottom; index 0 is the front of the picture.''';
  }
  final Map<String, Map<String, Json>> stagedVisualClips = {};
  final Map<String, String> activeUploads = {};
  BuildContext? libraryContext;
  Future<void> Function()? close;
  Future<Json> Function(String, Json)? recorder;
  final authorized = <String>{};
  bool activeScope = true;
  bool library = false, automatic = false, changing = false;
  int port = 8787, epoch = 0;
  String? problem;
  final activity = <String>[];
  EditorController? editor;
  Future<void> Function(String)? open;
  BuildContext? screen;
  bool _busy = false;
  bool validPort = true;
  bool get running => server.port != null;
  String get endpoint => 'http://127.0.0.1:${server.port ?? port}/mcp';
  void clearProjectState(String projectId) {
    stagedVisualClips.remove(projectId);
    activeUploads.removeWhere((_, pid) => pid == projectId);
  }

  void update() {
    epoch++;
    notifyListeners();
  }

  Future<void> start({bool rotate = false}) async {
    if (changing || !validPort) return;
    changing = true;
    problem = null;
    update();
    final generation = epoch;
    try {
      if (editor?.operation?.remote == true) editor?.cancelAnalysis();
      if (editor?.speechOperation?.remote == true) {
        editor?.cancelSpeechAnalysis();
      }
      await server.stop();
      final token = await workspace.api.mcpCredential(rotate);
      if (generation != epoch) return;
      await server.start(port, token);
      if (generation != epoch) await server.stop();
    } catch (_) {
      problem = 'Cannot start. Check Keychain access and try an unused port.';
    } finally {
      changing = false;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    epoch++;
    activeUploads.clear();
    if (editor?.operation?.remote == true) editor?.cancelAnalysis();
    if (editor?.speechOperation?.remote == true) {
      editor?.cancelSpeechAnalysis();
    }
    await server.stop();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    epoch++;
    if (capabilities?.isWeb != true) {
      McpLifecycle.setUp(null);
    }
    unawaited(bridge.disconnect(notify: false));
    unawaited(server.stop());
    super.dispose();
  }

  bool permits(String id) =>
      library || authorized.contains(id) || (activeScope && editor?.id == id);
  Iterable<Json> get projects =>
      workspace.projects.where((p) => p['trash'] != true && permits(p['id']));
  void require(int right) {
    if (!allowed.contains(right) && !granted.contains(right)) {
      throw FormatException('Permission denied. ${rights[right]}');
    }
  }

  Future<Json> invoke(String client, String name, Json args) async {
    final watch = Stopwatch()..start();
    final time = DateTime.now().toLocal().toString().split('.').first;
    var outcome = 'Rejected', title = '—';
    final secretFree = RegExp(r'^[a-zA-Z0-9 ._-]{1,48}$').hasMatch(client)
        ? client
        : 'Client';
    try {
      if (!descriptions.containsKey(name)) {
        throw const FormatException("Unknown tool");
      }
      rejectRemovedArguments(name, args);
      validate(args, schema(name));
      if (_busy) invalid("Another operation in progress");
      final id = args['projectId'] as String?;
      if (id != null && !permits(id)) {
        throw const FormatException('Project unavailable or unauthorized');
      }
      title = id == null
          ? '—'
          : editor?.id == id
          ? editor!.project['name']
          : projects.where((p) => p['id'] == id).firstOrNull?['name'] ?? '—';
      if (_busy) throw const FormatException('Another request is in progress');
      _busy = true;
      try {
        final generation = epoch;
        await authorize({
          0,
          if ([
                'list_projects',
                'get_recent_projects',
                'search_projects',
                'open_project',
              ].contains(name) &&
              library)
            18,
          if ([
            'analyze_silence',
            'suggest_silence_cuts',
          ].contains(name))
            1,
          if ([
            'suggest_silence_cuts',
            'trim_video',
            'remove_ranges',
          ].contains(name))
            2,
          if (name == 'preview_edits') 3,
          if (['apply_edits', 'undo_edit', 'redo_edit'].contains(name)) 4,
          if (name == 'save_project') 13,
        }, name);
        if (generation != epoch) invalid('Access changed');
        final result = extraTools.contains(name)
            ? await extended(name, args)
            : await _execute(name, args);
        if (generation != epoch) invalid('Access changed during operation');
        outcome = 'OK';
        return result;
      } finally {
        granted.clear();
        _busy = false;
      }
    } finally {
      activity.insert(
        0,
        '$time · $secretFree · $name · $title · $outcome · ${watch.elapsedMilliseconds} ms',
      );
      if (activity.length > 50) activity.removeLast();
      notifyListeners();
    }
  }

  Json details(EditorController e) {
    final isV2 = e.isMultiClipProject;
    final editedDuration = e.duration;
    final rawName = e.project['name'] as String? ?? '';
    final rawDescription = e.project['description'] as String? ?? '';
    final rawTags = e.project['tags'];
    final tags = rawTags is List
        ? [for (final t in rawTags) if (t is String) t]
        : const <String>[];
    final customThumb = e.project['customThumbnailPath'];
    final folders = e.edit.containsKey('assetFolders')
        ? assetFoldersOf(e.edit)
        : assetFoldersOf(e.project);
    return {
      'projectId': e.id,
      'title': rawName,
      'name': rawName,
      'description': rawDescription,
      'tags': tags,
      'hasCustomThumbnail':
          customThumb is String && isValidThumbnailRelativePath(customThumb),
      'schemaVersion': e.project['version'] ?? 1,
      'duration': isV2 ? editedDuration : e.project['duration'],
      'editedDuration': editedDuration,
      'width': e.canvasWidth,
      'height': e.canvasHeight,
      'sourceWidth': e.project['width'],
      'sourceHeight': e.project['height'],
      'fps': e.project['fps'],
      'sources': e.activeTrackNames,
      'tracks': isV2 ? _publicTracks(e.tracks, e.clips) : e.activeTrackNames,
      'audio': e.hasAudioTrack,
      'assetCount': e.assets.length,
      'assetFolderCount': folders.length,
      'clipCount': e.clips.length,
      'groupCount': e.groups.length,
      'revision': e.revision,
      'preview': e.previewEdit != null,
      ...e.persistenceState,
    };
  }
  Future<Json> _execute(String name, Json a) async {
    final id = a['projectId'];
    if (name == 'list_projects') {
      final list = projects.toList();
      return {
        'total': list.length,
        'projects': [
          for (final p in list.skip(a['offset'] ?? 0).take(a['limit'] ?? 25))
            {
              for (final key in [
                'id',
                'name',
                'duration',
                'status',
                'modified',
              ])
                key: p[key],
            },
        ],
      };
    }
    if (name == 'get_active_project') {
      return {
        'project': editor == null || !permits(editor!.id)
            ? null
            : details(editor!),
      };
    }
    if (name == 'open_project' && editor == null) {
      final item = projects.where((p) => p['id'] == id).firstOrNull;
      if (item == null || item['status'] != 'ready' || open == null) {
        throw const FormatException('Project missing or media unavailable');
      }
      await open!(id);
    }
    final e = editor;
    if (e == null || e.id != id) {
      throw const FormatException(
        'Open this project first. Close any other project.',
      );
    }
    if (name == 'get_project_details' || name == 'open_project') {
      return details(e);
    }
    final t = Timeline(e.edit['ranges']);
    if (name == 'get_timeline') {
      if (e.isMultiClipProject && e.clips.isNotEmpty) {
        final allClips = e.clips;
        final totalMs = timelineDurationOf(allClips);
        final rawSpans = <Span>[
          for (final c in allClips)
            [c['timelineStartMs'] as int, c['timelineEndMs'] as int],
        ];
        final merged = SilenceRemovalService.merge(rawSpans, totalMs);
        final gaps = <Span>[];
        var cursor = 0;
        final mapping = <Json>[];
        for (final r in merged) {
          if (cursor < r.first) gaps.add([cursor, r.first]);
          mapping.add({'source': r, 'edited': r});
          cursor = r.last;
        }
        if (cursor < totalMs) gaps.add([cursor, totalMs]);
        return {
          'projectId': e.id,
          'schemaVersion': e.project['version'] ?? 1,
          'revision': e.revision,
          'timebase': 'milliseconds, exclusive end',
          'timelineDurationMs': totalMs,
          'clipCount': allClips.length,
          'tracks': _publicTracks(e.tracks, allClips),
          'retained': merged,
          'removed': const <Span>[],
          'gaps': gaps,
          'mapping': mapping,
        };
      }
      var cursor = 0, source = 0;
      final mapping = <Json>[], removed = <Span>[];
      for (final r in t.ranges) {
        if (source < r.first) removed.add([source, r.first]);
        final next = cursor + r.last - r.first;
        mapping.add({
          'source': r,
          'edited': [cursor, next],
        });
        cursor = next;
        source = r.last;
      }
      if (source < e.project['duration']) {
        removed.add([source, e.project['duration']]);
      }
      return {
        'projectId': e.id,
        'schemaVersion': e.project['version'] ?? 1,
        'tracks': _publicTracks(e.tracks, e.clips),
        'revision': e.revision,
        'timebase': 'milliseconds, exclusive end',
        'timelineDurationMs': t.duration,
        'retained': t.ranges,
        'removed': removed,
        'gaps': const <Span>[],
        'mapping': mapping,
      };
    }
    if (name == 'get_operation_status' || name == 'cancel_operation') {
      final opId = a['operationId'];
      final silenceOp = e.operation;
      if (silenceOp != null && silenceOp.remote && silenceOp.id == opId) {
        await authorize({1}, name);
        if (name == 'cancel_operation') e.cancelAnalysis();
        return silenceOp.status;
      }
      final speechOp = e.speechOperation;
      if (speechOp != null && speechOp.remote && speechOp.id == opId) {
        await authorize({20}, name);
        if (name == 'cancel_operation') e.cancelSpeechAnalysis();
        return speechOp.status;
      }
      throw const FormatException('Unknown operation');
    }
    if (e.externalBusy ||
        e.transition ||
        e.scrubbing ||
        e.history.grouping ||
        screen == null ||
        ModalRoute.of(screen!)?.isCurrent != true) {
      throw const FormatException('Editor busy');
    }
    if (name == 'preview_edits' && a['restore'] == true) {
      require(3);
      if (e.previewEdit?.id != a['proposalId']) {
        throw const FormatException('Stale preview');
      }
      await e.preview(null);
      return details(e);
    }
    if (e.previewEdit != null && name != 'apply_edits') {
      throw const FormatException('Restore preview first');
    }
    if (e.operation?.state == 'running') {
      throw const FormatException('Analysis running');
    }
    if (name == 'analyze_silence' || name == 'suggest_silence_cuts') {
      require(1);
      if (name == 'suggest_silence_cuts') require(2);
      return e
          .analyze(a, suggest: name == 'suggest_silence_cuts', remote: true)
          .status;
    }
    if (name == 'trim_video' || name == 'remove_ranges') {
      require(2);
      final cuts = <Span>[];
      if (name == 'trim_video') {
        final int start = a['start'], end = a['end'];
        if (start >= end || end > t.duration) {
          throw const FormatException('Invalid trim');
        }
        if (start > 0) cuts.add([0, start]);
        if (end < t.duration) cuts.add([end, t.duration]);
      } else {
        for (final r in a['ranges']) {
          cuts.add([r['start'], r['end']]);
        }
      }
      final p = EditProposal(e.id, e.revision, t, cuts, {'mode': name});
      e.operation = null;
      e.present(p);
      return p.json;
    }
    final p = e.proposal;
    if (name == 'preview_edits' || name == 'apply_edits') {
      if (p == null || p.id != a['proposalId']) {
        throw const FormatException('Stale proposal');
      }
      p.check(e.id, e.revision);
      if (name == 'preview_edits') {
        require(3);
        await e.preview(p);
        return p.json;
      }
    }
    if (name != 'save_project') require(4);
    if (name == 'save_project') {
      await e.flush();
      return {
        ...details(e),
        ...e.persistenceState,
        'persisted': !e.isDirty,
      };
    }
    final version = e.revision, generation = epoch;
    final exclude = List<int>.from(a['exclude'] ?? []);
    if (exclude.any((i) => i >= p!.cuts.length)) {
      throw const FormatException('Invalid excluded index');
    }
    if (exclude.isNotEmpty && e.previewEdit != null) {
      throw const FormatException('Restore preview before changing cuts');
    }
    final deadline = DateTime.now().add(const Duration(seconds: 110));
    if (name == 'apply_edits' &&
        {...p!.excluded, ...exclude}.length == p.cuts.length) {
      throw const FormatException('Select at least one cut');
    }
    if (!automatic) {
      final approved = await showDialog<bool>(
        context: screen!,
        builder: (c) => AlertDialog(
          title: Text('Allow $name?'),
          content: Text(
            '${e.project["name"]}\n${name == "apply_edits" ? "Apply ${p!.cuts.length - {...p.excluded, ...exclude}.length} cuts to this timeline. Undo is available." : "Change the current edit history."}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Reject'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Approve'),
            ),
          ],
        ),
      );
      if (approved != true) throw const FormatException('Approval denied');
    }
    if (DateTime.now().isAfter(deadline) ||
        epoch != generation ||
        editor != e ||
        e.revision != version ||
        e.externalBusy ||
        e.transition ||
        e.proposal != p) {
      throw const FormatException('Editor or access changed');
    }
    if (name == 'apply_edits') {
      p!.excluded.addAll(exclude);
      await e.accept(p);
    } else {
      final redo = name == 'redo_edit';
      if ((redo ? e.history.redoStack : e.history.undoStack).isEmpty) {
        throw const FormatException('History empty');
      }
      e.undo(redo);
    }
    await e.flush();
    return details(e);
  }
}
