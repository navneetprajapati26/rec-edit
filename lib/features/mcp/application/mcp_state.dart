import 'package:flutter/foundation.dart';

import '../../editor/domain/edit_model.dart' show Json;
import 'permissions.dart';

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

/// The bridge of the web app, as last shown on screen.
typedef McpBridgeStatus = ({
  bool connected,
  String status,
  List<String> clients,
  String? lastError,
});

/// What AI apps may do, and what the screen shows about the server. It never
/// changes: `McpNotifier` replaces it, so read it again after an `await`.
///
/// This is the only place that holds the permissions. Permissions given for one
/// call only are not part of it: see `Integration.granted`.
@immutable
class McpState {
  McpState({
    Set<int> allowed = defaultAllowed,
    Set<int> ask = defaultAsk,
    Set<String> authorized = const {},
    this.activeScope = true,
    this.library = false,
    this.automatic = false,
    this.showAllTools = false,
    this.port = 8787,
    this.validPort = true,
    this.changing = false,
    this.problem,
    this.serverPort,
    this.bridge = _noBridge,
    List<String> activity = const [],
  }) : allowed = Set.unmodifiable(allowed),
       ask = Set.unmodifiable(ask),
       authorized = Set.unmodifiable(authorized),
       activity = List.unmodifiable(activity);

  const McpState._({
    required this.allowed,
    required this.ask,
    required this.authorized,
    required this.activeScope,
    required this.library,
    required this.automatic,
    required this.showAllTools,
    required this.port,
    required this.validPort,
    required this.changing,
    required this.problem,
    required this.serverPort,
    required this.bridge,
    required this.activity,
  });

  /// Used when the provider is gone: nothing is permitted and no server starts.
  static const closed = McpState._(
    allowed: {},
    ask: {},
    authorized: {},
    activeScope: false,
    library: false,
    automatic: false,
    showAllTools: false,
    port: 8787,
    validPort: false,
    changing: false,
    problem: null,
    serverPort: null,
    bridge: _noBridge,
    activity: [],
  );

  static const McpBridgeStatus _noBridge = (
    connected: false,
    status: 'Disconnected',
    clients: [],
    lastError: null,
  );

  static const defaultAllowed = <int>{0, 1, 2, 3};
  static const defaultAsk = <int>{
    5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 18, 19, 20, 21, 22,
  };

  /// Indexes into [rights].
  final Set<int> allowed, ask;

  /// Ids of the projects the user picked.
  final Set<String> authorized;
  final bool activeScope, library;

  /// Apply edits without asking for each one.
  final bool automatic;

  /// Advertise every tool instead of the core ones.
  final bool showAllTools;

  /// The chosen port. The server uses it when it starts.
  final int port;
  final bool validPort;

  /// True while the server starts.
  final bool changing;
  final String? problem;

  /// The port the server listens on, or null while it is off.
  final int? serverPort;
  final McpBridgeStatus bridge;

  /// The last calls, newest first.
  final List<String> activity;

  bool get running => serverPort != null;
  String get endpoint => 'http://127.0.0.1:${serverPort ?? port}/mcp';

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

  /// Whether clients may use project [id] while [activeId] is open.
  bool permits(String id, String? activeId) =>
      library || authorized.contains(id) || (activeScope && activeId == id);

  /// The part that is saved in the preferences.
  Json get saved => {
    'rights': {
      for (final (i, name) in rights.indexed) name: accessOf(i).name,
    },
    'automatic': automatic,
    'library': library,
    'activeScope': activeScope,
    'showAllTools': showAllTools,
    'projects': authorized.toList()..sort(),
  };

  /// How the choice for project [id] is named in `touched`.
  static String projectKey(String id) => 'project:$id';

  /// This state with the access of [saved], except for what the user already
  /// [touched]. A damaged value never widens access.
  McpState withSaved(Map saved, Set<String> touched) {
    final allowed = {...this.allowed}, ask = {...this.ask};
    final savedRights = saved['rights'];
    for (final (i, name) in rights.indexed) {
      if (savedRights is! Map ||
          !savedRights.containsKey(name) ||
          touched.contains(name) ||
          accessOf(i) != _defaultAccess(i)) {
        continue;
      }
      final access =
          McpAccess.values.asNameMap()[savedRights[name]] ??
          (_defaultAccess(i) == McpAccess.off ? McpAccess.off : McpAccess.ask);
      allowed.remove(i);
      ask.remove(i);
      if (access == McpAccess.allow) allowed.add(i);
      if (access == McpAccess.ask) ask.add(i);
    }
    bool read(String key, bool current) =>
        !touched.contains(key) && saved[key] is bool ? saved[key] : current;
    return copyWith(
      allowed: allowed,
      ask: ask,
      library: read('library', library),
      activeScope: read('activeScope', activeScope),
      showAllTools: read('showAllTools', showAllTools),
      automatic: read('automatic', automatic) && allowed.contains(4),
      authorized: {
        ...authorized,
        if (saved['projects'] case final List ids)
          for (final id in ids.whereType<String>())
            if (!touched.contains(projectKey(id))) id,
      },
    );
  }

  /// `problem` and `serverPort` take a function, so that `problem: () => null`
  /// (clear it) differs from leaving it out (keep it).
  McpState copyWith({
    Set<int>? allowed,
    Set<int>? ask,
    Set<String>? authorized,
    bool? activeScope,
    bool? library,
    bool? automatic,
    bool? showAllTools,
    int? port,
    bool? validPort,
    bool? changing,
    ValueGetter<String?>? problem,
    ValueGetter<int?>? serverPort,
    McpBridgeStatus? bridge,
    List<String>? activity,
  }) => McpState._(
    allowed: allowed == null ? this.allowed : Set.unmodifiable(allowed),
    ask: ask == null ? this.ask : Set.unmodifiable(ask),
    authorized: authorized == null
        ? this.authorized
        : Set.unmodifiable(authorized),
    activeScope: activeScope ?? this.activeScope,
    library: library ?? this.library,
    automatic: automatic ?? this.automatic,
    showAllTools: showAllTools ?? this.showAllTools,
    port: port ?? this.port,
    validPort: validPort ?? this.validPort,
    changing: changing ?? this.changing,
    problem: problem == null ? this.problem : problem(),
    serverPort: serverPort == null ? this.serverPort : serverPort(),
    bridge: bridge ?? this.bridge,
    activity: activity == null ? this.activity : List.unmodifiable(activity),
  );
}
