import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../../editor/application/inspection.dart';
import '../../editor/domain/commands.dart';
import '../domain/catalog.dart';
import '../domain/media_catalog.dart';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart'
    show ProviderContainer, ProviderSubscription;
import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/platform_selection.dart';
import '../../../core/workspace/workspace.dart';
import '../../../generated/recorder.g.dart';
import '../../editor/domain/edit_model.dart';
import '../../editor/domain/speech.dart';
import '../../editor/domain/track_model.dart';
import '../../editor/presentation/controllers/editor_controller.dart';
import '../../silence/domain/proposal.dart';
import '../data/bridge_client.dart';
import '../data/server.dart';
import '../domain/tools.dart';
import 'permissions.dart';

part 'control.dart';
part 'plans.dart';
part 'inspect.dart';
part 'media_tools.dart';

final integrationProvider = ChangeNotifierProvider(
  (ref) => Integration(
    ref.container,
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
  Integration(this._container, {this.capabilities})
    : workspace = _container.read(workspaceProvider.notifier) {
    if (capabilities?.isWeb != true) {
      McpLifecycle.setUp(this);
    }
    // Called in the same step that ends loading, before any other code runs, so
    // no call can use the default access once the saved one is known.
    _workspaceChanges = _container.listen(
      workspaceProvider,
      (_, _) => _restoreAccess(),
    );
    if (workspaceState.prefs.isNotEmpty) _restoreAccess();
  }
  @override
  Future<void> stopServer() => stop();
  final ProviderContainer _container;
  late final ProviderSubscription<WorkspaceState> _workspaceChanges;

  /// Commands for the workspace. Its values are in [workspaceState].
  final WorkspaceNotifier workspace;

  /// The workspace as it is now: read it again after an `await` or a command.
  WorkspaceState get workspaceState => _container.read(workspaceProvider);
  final PlatformCapabilities? capabilities;
  late final server = McpServerService(
    invoke,
    showAllTools: () => showAllTools,
  );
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

  /// Every permission is allowed and edits apply without a question.
  bool get neverAsks => allPermissionsAllowed && automatic;

  McpAccess accessOf(int right) => allowed.contains(right)
      ? McpAccess.allow
      : ask.contains(right)
      ? McpAccess.ask
      : McpAccess.off;

  static McpAccess _defaultAccess(int right) => defaultAllowed.contains(right)
      ? McpAccess.allow
      : defaultAsk.contains(right)
      ? McpAccess.ask
      : McpAccess.off;

  // Preferences load after this object exists. Until then nothing is saved, and
  // _touched remembers what the user already chose so loading cannot undo it.
  bool _restored = false;
  String? _savedAccess;
  final _touched = <String>{};
  bool _activeScope = true,
      _library = false,
      _automatic = false,
      _showAllTools = false;

  bool get activeScope => _activeScope;
  set activeScope(bool value) {
    _activeScope = value;
    _touched.add('activeScope');
  }

  bool get library => _library;
  set library(bool value) {
    _library = value;
    _touched.add('library');
  }

  /// Apply edits without asking for each one.
  bool get automatic => _automatic;
  set automatic(bool value) {
    _automatic = value;
    _touched.add('automatic');
  }

  /// Advertise every tool instead of the core ones.
  bool get showAllTools => _showAllTools;

  /// Needs "Apply timeline changes" set to allow, as in the settings page.
  void setAutomatic(bool value) {
    automatic = value && allowed.contains(4);
    update();
  }

  void setShowAllTools(bool value) {
    _showAllTools = value;
    _touched.add('showAllTools');
    _accessWidened();
  }

  Json get _accessJson => {
    'rights': {
      for (final (i, name) in rights.indexed) name: accessOf(i).name,
    },
    'automatic': automatic,
    'library': library,
    'activeScope': activeScope,
    'showAllTools': showAllTools,
    'projects': authorized.toList()..sort(),
  };

  void _restoreAccess() {
    if (_restored) return;
    final now = workspaceState;
    final loaded = !now.loading && (now.prefs.isNotEmpty || now.error == null);
    if (!loaded) return;
    _restored = true;
    _workspaceChanges.close();
    final before = jsonEncode(_accessJson);
    if (now.prefs['mcpAccess'] case final Map saved) {
      final savedRights = saved['rights'];
      for (final (i, name) in rights.indexed) {
        if (savedRights is! Map ||
            !savedRights.containsKey(name) ||
            _touched.contains(name) ||
            accessOf(i) != _defaultAccess(i)) {
          continue;
        }
        // A damaged value never widens access.
        final access =
            McpAccess.values.asNameMap()[savedRights[name]] ??
            (_defaultAccess(i) == McpAccess.off
                ? McpAccess.off
                : McpAccess.ask);
        allowed.remove(i);
        ask.remove(i);
        if (access == McpAccess.allow) allowed.add(i);
        if (access == McpAccess.ask) ask.add(i);
      }
      bool read(String key, bool current) =>
          !_touched.contains(key) && saved[key] is bool ? saved[key] : current;
      _library = read('library', _library);
      _activeScope = read('activeScope', _activeScope);
      _showAllTools = read('showAllTools', _showAllTools);
      _automatic = read('automatic', _automatic) && allowed.contains(4);
      if (saved['projects'] case final List ids) {
        authorized.addAll(ids.whereType<String>());
      }
    }
    final chosenEarly = _touched.isNotEmpty;
    _savedAccess = chosenEarly ? null : jsonEncode(_accessJson);
    if (chosenEarly) _saveAccess();
    if (jsonEncode(_accessJson) != before) {
      epoch++;
      notifyListeners();
    }
  }

  void _saveAccess() {
    _restoreAccess();
    if (!_restored) return;
    final next = _accessJson, text = jsonEncode(next);
    if (text == _savedAccess) return;
    _savedAccess = text;
    unawaited(workspace.setting('mcpAccess', next));
  }

  /// Gives every permission in [changed] the same access, in one update.
  /// Allowing everything also turns automatic application on.
  void setAccess(Iterable<int> changed, McpAccess access) {
    allowed.removeAll(changed);
    ask.removeAll(changed);
    if (access == McpAccess.allow) allowed.addAll(changed);
    if (access == McpAccess.ask) ask.addAll(changed);
    _touched.addAll([for (final right in changed) rights[right]]);
    if (access != McpAccess.allow) {
      automatic = false;
    } else if (changed.toSet().length == rights.length) {
      automatic = true;
    }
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
    _touched.addAll(rights);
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
3. Start by calling get_application_status and get_active_project. If a call says RECedit is waiting for the user, ask them to answer the question in the app and try again.
4. tools/list shows the ${coreTools.length} most useful tools. Search the other ones with find_tools and run them with call_tool.
5. Media: list_import_files and import_files copy files from the import folder the user chose in Settings → MCP integration. For a file only you have, upload it in base64 chunks of up to 64 KB with begin_visual_upload -> append_visual_chunk -> commit_asset_upload (video, or audio as audio/mp4, audio/mpeg or audio/wav). Never send host file paths.
6. Voice: list_voices, then create_voice_clip speaks text on this Mac. For what the recording says, use analyze_speech, poll get_operation_status, then get_transcript.
7. Edit: list_timeline_clips, then add_clip_to_timeline, move_clip, update_clip, split_clip or remove_clip. Cut time from the whole video with execute_edit_plan (trim_video, remove_ranges, remove_silence); this works on every project, also those made of clips. Tracks are listed top to bottom; index 0 is the front of the picture.
8. Edits are previews by default: pass previewOnly false to apply. Results list only what changed. Check pictures with get_video_frame or get_video_contact_sheet, and the timeline with validate_timeline.
9. Finish with save_project. To export, use set_export_configuration, export_video, then poll get_export_progress.''';
  }
  final Map<String, Map<String, Json>> stagedVisualClips = {};
  final Map<String, String> activeUploads = {};
  BuildContext? libraryContext;
  Future<void> Function()? close;
  Future<Json> Function(String, Json)? recorder;
  final authorized = <String>{};
  bool changing = false;
  int port = 8787, epoch = 0;
  String? problem;
  final activity = <String>[];
  EditorController? editor;
  Future<void> Function(String)? open;
  BuildContext? screen;
  // One request runs at a time. Others wait here in order.
  bool _busy = false, _prompting = false;
  final _waiting = <Completer<void>>[];
  static const maxWaiting = 16, maxWait = Duration(seconds: 60);
  bool validPort = true;
  bool get running => server.port != null;
  String get endpoint => 'http://127.0.0.1:${server.port ?? port}/mcp';
  void clearProjectState(String projectId) {
    stagedVisualClips.remove(projectId);
    activeUploads.removeWhere((_, pid) => pid == projectId);
  }

  /// Nothing was taken away, so calls in progress stay valid.
  void _accessWidened() {
    _saveAccess();
    notifyListeners();
  }

  /// Access or the open project changed: calls in progress are rejected.
  void update() {
    epoch++;
    if (editor case final e? when !permits(e.id)) _cancelRemoteJobs();
    _saveAccess();
    notifyListeners();
  }

  Never _waitingForUser() => invalid(
    'RECedit is waiting for the user to answer a question in the app. Ask them to answer it, then try again.',
  );

  /// Waits until this request may run.
  Future<void> _takeTurn() async {
    if (_prompting) _waitingForUser();
    if (!_busy) {
      _busy = true;
      return;
    }
    if (_waiting.length >= maxWaiting) {
      invalid(
        'Another request is in progress and $maxWaiting more are waiting. Try again in a few seconds.',
      );
    }
    final turn = Completer<void>();
    _waiting.add(turn);
    final timer = Timer(maxWait, () {
      if (_waiting.remove(turn)) {
        turn.completeError(
          const FormatException(
            'Another request is still in progress. Try again in a few seconds.',
          ),
        );
      }
    });
    try {
      await turn.future;
    } finally {
      timer.cancel();
    }
  }

  void _endTurn() {
    granted.clear();
    if (_waiting.isEmpty) {
      _busy = false;
    } else {
      _waiting.removeAt(0).complete();
    }
  }

  void _rejectWaiting(String reason) {
    final turns = [..._waiting];
    _waiting.clear();
    for (final turn in turns) {
      turn.completeError(FormatException(reason));
    }
  }

  /// Stops the running and the waiting analyses that clients started.
  void _cancelRemoteJobs() => editor?.cancelJobs(remoteOnly: true);

  Future<void> start({bool rotate = false}) async {
    if (changing || !validPort) return;
    changing = true;
    problem = null;
    update();
    final generation = epoch;
    try {
      _rejectWaiting('The RECedit MCP server restarted.');
      _cancelRemoteJobs();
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
    _rejectWaiting('The RECedit MCP server stopped.');
    activeUploads.clear();
    _cancelRemoteJobs();
    await server.stop();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    epoch++;
    _workspaceChanges.close();
    _rejectWaiting('RECedit closed.');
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
      workspaceState.projects.where(
        (p) => p['trash'] != true && permits(p['id']),
      );
  void require(int right) {
    if (!allowed.contains(right) && !granted.contains(right)) {
      _denied(right);
    }
  }

  Never _denied(int right) => invalid(
    'Permission denied. ${rights[right]} is off for AI apps. Ask the user to set it to Allow or Ask in RECedit: Settings → MCP integration → Permissions.',
  );

  Future<Json> invoke(String client, String name, Json args) async {
    final watch = Stopwatch()..start();
    final time = DateTime.now().toLocal().toString().split('.').first;
    var outcome = 'Rejected', title = '—';
    final secretFree = RegExp(r'^[a-zA-Z0-9 ._-]{1,48}$').hasMatch(client)
        ? client
        : 'Client';
    try {
      if (name == 'call_tool') {
        validate(args, schema(name));
        // From here on this is the inner call, with its own checks and log line.
        name = args['name'];
        args = Map<String, dynamic>.from(args['arguments'] ?? {});
        if (name == 'call_tool') invalid('call_tool cannot call itself');
      }
      if (!descriptions.containsKey(name)) {
        throw const FormatException(
          'Unknown tool. Use find_tools to look up tool names',
        );
      }
      rejectRemovedArguments(name, args);
      validate(args, schema(name));
      await _takeTurn();
      try {
        // Access and project are those of now, not of when the call arrived.
        final id = args['projectId'] as String?;
        if (id != null && !permits(id)) {
          throw const FormatException('Project unavailable or unauthorized');
        }
        title = id == null
            ? '—'
            : editor?.id == id
            ? editor!.project['name']
            : projects.where((p) => p['id'] == id).firstOrNull?['name'] ?? '—';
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
        _endTurn();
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
    if (name == 'get_timeline') {
      final t = Timeline(e.edit['ranges']);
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
      return _operation(e, name, a['operationId']);
    }
    if (e.externalBusy ||
        e.transition ||
        e.scrubbing ||
        e.history.grouping) {
      throw const FormatException('Editor busy. Try again in a few seconds.');
    }
    if (screen == null || ModalRoute.of(screen!)?.isCurrent != true) {
      throw const FormatException(
        'Editor busy: a dialog or another page is open in RECedit. Ask the user to close it, then try again.',
      );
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
    if (name == 'analyze_silence' || name == 'suggest_silence_cuts') {
      require(1);
      if (name == 'suggest_silence_cuts') require(2);
      return e
          .analyze(a, suggest: name == 'suggest_silence_cuts', remote: true)
          .status;
    }
    if (e.operation?.active == true) invalid(_analysisRunning);
    if (name == 'trim_video' || name == 'remove_ranges') {
      require(2);
      final base = e.editedTimeline;
      final cuts = <Span>[];
      if (name == 'trim_video') {
        final int start = a['start'], end = a['end'];
        if (start >= end || end > base.duration) {
          throw FormatException(
            'Invalid trim. The timeline is ${base.duration} ms long',
          );
        }
        if (start > 0) cuts.add([0, start]);
        if (end < base.duration) cuts.add([end, base.duration]);
      } else {
        for (final r in a['ranges']) {
          cuts.add([r['start'], r['end']]);
        }
      }
      final p = EditProposal(
        e.id,
        e.revision,
        base,
        cuts,
        {'mode': name},
        assetId: e.isMultiClipProject ? _mainSound(e) : null,
        sourceOf: e.isMultiClipProject
            ? (start, end) => _soundSource(e, start, end)
            : null,
      );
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
      await confirm(
        'Allow $name?',
        '${e.project["name"]}\n${name == "apply_edits" ? "Apply ${p!.cuts.length - {...p.excluded, ...exclude}.length} cuts to this timeline. Undo is available." : "Change the current edit history."}',
      );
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

const _analysisRunning =
    'Audio analysis is running, so the timeline must not change. Wait until get_operation_status reports completed, or use cancel_operation, then try again.';
