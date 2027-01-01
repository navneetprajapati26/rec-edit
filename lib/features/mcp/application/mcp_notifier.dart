part of 'integration.dart';

/// Not `autoDispose`: the permissions and the service live as long as the app.
final mcpProvider = NotifierProvider<McpNotifier, McpState>(McpNotifier.new);

/// Owns the permissions, and the [service] that runs the tools with them.
///
/// Nothing that protects the user waits for a listener: [service] reads
/// [current] for every check, and [update] rejects the calls in progress itself.
class McpNotifier extends Notifier<McpState> {
  /// Made once, with the provider, which never runs [build] again.
  late final Integration service;
  late final ProviderContainer _container;
  late final ProviderSubscription<WorkspaceState> _workspaceChanges;
  bool _quiet = false;

  // Preferences load after this object exists. Until then nothing is saved, and
  // _touched remembers what the user already chose so loading cannot undo it.
  bool _restored = false;
  String? _savedAccess;
  final _touched = <String>{};

  @override
  McpState build() {
    _container = ref.container;
    service = Integration._(
      this,
      _container,
      capabilities: ref.read(platformBundleProvider).capabilities,
    );
    // Called in the same step that ends loading, before any other code runs, so
    // no call can use the default access once the saved one is known. The
    // container listens, so this does not depend on who watches this provider.
    _workspaceChanges = _container.listen(
      workspaceProvider,
      (_, _) => _restoreAccess(),
    );
    ref.onDispose(() {
      service._epoch++;
      _workspaceChanges.close();
      service._dispose();
    });
    final first = McpState();
    if (_container.read(workspaceProvider).prefs.isEmpty) return first;
    // `state` cannot change before build() returns, so restore into the first.
    final restored = _readSaved(first);
    if (restored == null) return first;
    _savedAccess = jsonEncode(restored.saved);
    if (_savedAccess != jsonEncode(first.saved)) service._epoch++;
    return restored;
  }

  @override
  bool updateShouldNotify(McpState previous, McpState next) =>
      !_quiet && super.updateShouldNotify(previous, next);

  /// The state as it is now. After the app closed nothing is permitted.
  McpState get current => ref.mounted ? state : McpState.closed;

  /// Stores [next] without telling listeners: [_publish] does that.
  void _keep(McpState next) {
    if (!ref.mounted) return;
    _quiet = true;
    try {
      state = next;
    } finally {
      _quiet = false;
    }
  }

  /// Tells the screen, also when only the server or the bridge changed.
  void _publish() {
    if (!ref.mounted) return;
    final bridge = service.bridge;
    state = state.copyWith(
      serverPort: () => service.server.port,
      bridge: (
        connected: bridge.connected,
        status: bridge.status,
        clients: List.unmodifiable(bridge.connectedClients),
        lastError: bridge.lastError,
      ),
    );
  }

  /// [now] with the saved access, or null before it is loaded and after the
  /// first time.
  McpState? _readSaved(McpState now) {
    if (_restored) return null;
    final workspace = _container.read(workspaceProvider);
    final loaded =
        !workspace.loading &&
        (workspace.prefs.isNotEmpty || workspace.error == null);
    if (!loaded) return null;
    _restored = true;
    _workspaceChanges.close();
    final saved = workspace.prefs['mcpAccess'];
    return saved is Map ? now.withSaved(saved, _touched) : now;
  }

  void _restoreAccess() {
    if (!ref.mounted) return;
    final before = state, restored = _readSaved(before);
    if (restored == null) return;
    _keep(restored);
    final text = jsonEncode(restored.saved);
    final chosenEarly = _touched.isNotEmpty;
    _savedAccess = chosenEarly ? null : text;
    if (chosenEarly) _saveAccess();
    if (text != jsonEncode(before.saved)) {
      service._epoch++;
      _publish();
    }
  }

  void _saveAccess() {
    _restoreAccess();
    if (!_restored || !ref.mounted) return;
    final next = state.saved, text = jsonEncode(next);
    if (text == _savedAccess) return;
    _savedAccess = text;
    unawaited(service.workspace.setting('mcpAccess', next));
  }

  /// Nothing was taken away, so calls in progress stay valid.
  void _accessWidened() {
    _saveAccess();
    _publish();
  }

  /// Access or the open project changed: calls in progress are rejected.
  void update() {
    service._epoch++;
    if (service.editor case final e? when !service.permits(e.id)) {
      service._cancelRemoteJobs();
    }
    _saveAccess();
    _publish();
  }

  void setActiveScope(bool value) {
    _keep(current.copyWith(activeScope: value));
    _touched.add('activeScope');
    update();
  }

  void setLibrary(bool value) {
    _keep(current.copyWith(library: value));
    _touched.add('library');
    update();
  }

  /// Needs "Apply timeline changes" set to allow, as in the settings page.
  void setAutomatic(bool value) {
    _keepAutomatic(value && current.allowed.contains(4));
    update();
  }

  void _keepAutomatic(bool value) {
    _keep(current.copyWith(automatic: value));
    _touched.add('automatic');
  }

  void setShowAllTools(bool value) {
    _keep(current.copyWith(showAllTools: value));
    _touched.add('showAllTools');
    _accessWidened();
  }

  /// Lets clients use project [id] also when it is not open, or not any more.
  void setAuthorized(String id, bool value) {
    _keep(
      current.copyWith(
        authorized: value
            ? {...current.authorized, id}
            : ({...current.authorized}..remove(id)),
      ),
    );
    _touched.add(McpState.projectKey(id));
    update();
  }

  /// The port for the next start. A port that is not usable, or null, keeps the
  /// last one but stops the server from starting.
  void setPort(int? port) {
    final valid = port != null && port >= 1024 && port <= 65535;
    _keep(current.copyWith(port: valid ? port : null, validPort: valid));
    update();
  }

  /// Gives every permission in [changed] the same access, in one update.
  /// Allowing everything also turns automatic application on.
  void setAccess(Iterable<int> changed, McpAccess access) {
    final rest = changed.toSet();
    _keep(
      current.copyWith(
        allowed: {
          ...current.allowed.difference(rest),
          if (access == McpAccess.allow) ...rest,
        },
        ask: {
          ...current.ask.difference(rest),
          if (access == McpAccess.ask) ...rest,
        },
      ),
    );
    _touched.addAll([for (final right in rest) rights[right]]);
    if (access != McpAccess.allow) {
      _keepAutomatic(false);
    } else if (rest.length == rights.length) {
      _keepAutomatic(true);
    }
    update();
  }

  void allowAllPermissions() =>
      setAccess([for (final (i, _) in rights.indexed) i], McpAccess.allow);

  void resetPermissions() {
    _keep(
      current.copyWith(
        allowed: McpState.defaultAllowed,
        ask: McpState.defaultAsk,
      ),
    );
    _touched.addAll(rights);
    _keepAutomatic(false);
    update();
  }

  /// The user chose "Always allow". The caller then calls [_accessWidened].
  void _keepAllowed(Set<int> asked) {
    _keep(
      current.copyWith(
        allowed: {...current.allowed, ...asked},
        ask: current.ask.difference(asked),
      ),
    );
    _touched.addAll([for (final right in asked) rights[right]]);
  }

  void _addActivity(String line) {
    _keep(current.copyWith(activity: [line, ...current.activity.take(49)]));
    _publish();
  }
}
