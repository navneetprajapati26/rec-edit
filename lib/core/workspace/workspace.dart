import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/editor/domain/edit_model.dart';
import '../../features/editor/domain/track_model.dart';
import '../../generated/recorder.g.dart';
import '../platform/platform_selection.dart';

const resolutions = {720: '720p', 1080: '1080p', 1440: '1440p', 2160: '4K'};

/// Not `autoDispose`: the workspace lives as long as the app.
final workspaceProvider = NotifierProvider<WorkspaceNotifier, WorkspaceState>(
  WorkspaceNotifier.new,
);

/// One snapshot of the saved settings and the project list. It never changes:
/// [WorkspaceNotifier] replaces it, so read the provider again after an `await`
/// or an action.
@immutable
class WorkspaceState {
  WorkspaceState({
    Json prefs = const {},
    Json storage = const {},
    List<Json> projects = const [],
    this.loading = false,
    this.error,
  }) : prefs = Map.unmodifiable(prefs),
       storage = Map.unmodifiable(storage),
       projects = List.unmodifiable(projects);

  const WorkspaceState._({
    required this.prefs,
    required this.storage,
    required this.projects,
    required this.loading,
    required this.error,
  });

  final Json prefs;
  final Json storage;
  final List<Json> projects;
  final bool loading;
  final String? error;

  /// `error` takes a function, so that `error: () => null` (clear it) differs
  /// from leaving it out (keep it). A map or list that is left out stays the
  /// same object, so `select` on it does not report a change.
  WorkspaceState copyWith({
    Json? prefs,
    Json? storage,
    List<Json>? projects,
    bool? loading,
    ValueGetter<String?>? error,
  }) => WorkspaceState._(
    prefs: prefs == null ? this.prefs : Map.unmodifiable(prefs),
    storage: storage == null ? this.storage : Map.unmodifiable(storage),
    projects: projects == null ? this.projects : List.unmodifiable(projects),
    loading: loading ?? this.loading,
    error: error == null ? this.error : error(),
  );

  /// Built-in and saved presets. Every call returns new copies.
  Map<String, Json> get presets => {
    ...builtins(),
    if (prefs['presets'] case final Map saved)
      for (final entry in saved.entries)
        '${entry.key}': ?_readPreset(entry.value),
  };

  /// A saved preset with unusable slots left out, or null when it has no usable
  /// canvas. The stored preferences are not changed.
  static Json? _readPreset(dynamic raw) {
    if (raw is! Map ||
        !['width', 'height'].every(
          (k) => raw[k] is num && raw[k] >= 64 && raw[k] <= 8192,
        ) ||
        !isValidLayerStyle(raw['screen']) ||
        !isValidLayerStyle(raw['camera'])) {
      return null;
    }
    final preset = clone(Map<String, dynamic>.from(raw));
    final slots = preset.remove('slots');
    if (slots is! List) return preset;
    final usable = [
      for (final s in slots)
        if (s is Map &&
            s['name'] is String &&
            (s['name'] as String).trim().isNotEmpty &&
            trackKinds.contains(s['kind']) &&
            (s['suggestedRole'] == null ||
                sourceRoles.contains(s['suggestedRole'])) &&
            (s['frame'] == null ||
                s['kind'] == 'video' && isValidLayerStyle(s['frame'])))
          s,
    ];
    if (usable.isNotEmpty) preset['slots'] = usable.take(maxTracks).toList();
    return preset;
  }

  String get defaultPreset =>
      presets.containsKey(prefs['preset']) ? prefs['preset'] : tutorial;

  bool favorite(String id) => (prefs['favorites'] ?? []).contains(id);
}

/// Makes the new preferences from the current ones. Running it again on its own
/// result must change nothing, because a load can repeat it.
typedef _Change = Json Function(Json prefs);

class WorkspaceNotifier extends Notifier<WorkspaceState> {
  /// Tests pass their own [api], and [load] false to start with nothing loaded.
  WorkspaceNotifier({ProjectApi? api, this.load = true}) : _givenApi = api;

  final ProjectApi? _givenApi;
  final bool load;
  late ProjectApi _api;
  bool _quiet = false;

  /// Changes whose save has not finished.
  final _unsaved = <_Change>[];

  /// While the preferences are being read: the changes the answer may not have.
  List<_Change>? _missing;

  /// Completes when the first read ends. Until then the other settings are not
  /// known, and a save would remove them.
  Completer<void>? _firstRead;

  /// Keeps working after the provider is gone, unlike `ref`.
  ProjectApi get api => _api;

  @override
  WorkspaceState build() {
    _api = _givenApi ?? ref.read(platformBundleProvider).projectApi;
    // `state` cannot change before build() returns, so load right after it.
    // Loading is already true here: call _load, because reload() would do
    // nothing.
    if (load) {
      _firstRead = Completer();
      Future.microtask(_load);
    }
    return WorkspaceState(loading: load);
  }

  @override
  bool updateShouldNotify(WorkspaceState previous, WorkspaceState next) =>
      !_quiet && super.updateShouldNotify(previous, next);

  Future<void> reload() async {
    if (!ref.mounted || state.loading) return;
    state = state.copyWith(loading: true, error: () => null);
    await _load();
  }

  /// Keeps each answer as soon as it is there, so the preferences stay when the
  /// project list fails. Listeners hear about it once, at the end.
  Future<void> _load() async {
    String? failure;
    try {
      await _loadPreferences();
      if (!ref.mounted) return;
      final storage =
          jsonDecode(await _api.storage(FolderAction.inspect)) as Json;
      if (!ref.mounted) return;
      _keep(state.copyWith(storage: storage));
      final projects = [
        for (final raw in await _api.projects()) jsonDecode(raw) as Json,
      ];
      if (!ref.mounted) return;
      _keep(state.copyWith(projects: projects));
    } catch (e) {
      failure = e.toString();
    }
    if (!ref.mounted) return;
    // Without a failure, keep the error of a setting that could not be saved
    // in the meantime.
    state = state.copyWith(
      loading: false,
      error: failure == null ? null : () => failure,
    );
  }

  /// The answer can be older than a change made in the meantime, so those
  /// changes are made again on top of it.
  Future<void> _loadPreferences() async {
    final missing = _missing = [..._unsaved];
    try {
      var prefs = jsonDecode(await _api.preferences()) as Json;
      if (!ref.mounted) return;
      for (final change in missing) {
        prefs = change(prefs);
      }
      _keep(state.copyWith(prefs: prefs));
    } finally {
      _missing = null;
      _firstRead?.complete();
      _firstRead = null;
    }
  }

  /// Stores [next] without telling listeners.
  void _keep(WorkspaceState next) {
    _quiet = true;
    try {
      state = next;
    } finally {
      _quiet = false;
    }
  }

  Future<void> star(String id, bool yes) => _save((prefs) {
    final ids = Set<String>.from(prefs['favorites'] ?? []);
    if (yes) {
      ids.add(id);
    } else {
      ids.remove(id);
    }
    return {...prefs, 'favorites': ids.toList()};
  });

  Future<void> setting(String key, dynamic value) =>
      _save((prefs) => {...prefs, key: value});

  /// Changes the screen first and saves after.
  Future<void> _save(_Change change) async {
    if (!ref.mounted) return;
    _unsaved.add(change);
    _missing?.add(change);
    state = state.copyWith(prefs: change(state.prefs));
    try {
      // Any other save starts at once, so that closing the app cannot lose it.
      if (_firstRead case final first?) {
        await first.future;
        if (!ref.mounted) return;
      }
      // Read `state` again: a listener may have changed another setting.
      await _api.setPreferences(jsonEncode(state.prefs));
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(error: e.toString);
    } finally {
      _unsaved.remove(change);
    }
  }

  Future<void> preset(String name, Json? layout, {String? previous}) {
    final saved = layout == null ? null : clone(layout);
    return _save((prefs) {
      final custom = Map<String, dynamic>.from(prefs['presets'] ?? {});
      final wasDefault =
          WorkspaceState(prefs: prefs).defaultPreset == (previous ?? name);
      if (previous != null) custom.remove(previous);
      if (saved == null) {
        custom.remove(name);
      } else {
        custom[name] = saved;
      }
      return {
        ...prefs,
        'presets': custom,
        if (wasDefault) 'preset': saved == null ? tutorial : name,
      };
    });
  }
}

/// The canvas, screen and camera of a preset, without its track slots.
Json presetLayout(Json preset) => clone(preset)..remove('slots');
