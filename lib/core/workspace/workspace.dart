import 'dart:convert';

import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/editor/domain/edit_model.dart';
import '../../features/editor/domain/track_model.dart';
import '../../generated/recorder.g.dart';
import '../platform/platform_selection.dart';

const resolutions = {720: '720p', 1080: '1080p', 1440: '1440p', 2160: '4K'};
final workspaceProvider = ChangeNotifierProvider(
  (ref) => Workspace(ref.read(platformBundleProvider).projectApi)..reload(),
);

class Workspace extends ChangeNotifier {
  Workspace(this.api);
  final ProjectApi api;
  List<Json> projects = [];
  Json prefs = {};
  Json storage = {};
  bool loading = false;
  String? error;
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

  Future<void> reload() async {
    if (loading) return;
    loading = true;
    error = null;
    notifyListeners();
    try {
      prefs = jsonDecode(await api.preferences());
      storage = jsonDecode(await api.storage(FolderAction.inspect));
      projects = [
        for (final raw in await api.projects()) jsonDecode(raw) as Json,
      ];
    } catch (e) {
      error = e.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  bool favorite(String id) => (prefs['favorites'] ?? []).contains(id);
  Future<void> star(String id, bool yes) {
    final ids = Set<String>.from(prefs['favorites'] ?? []);
    if (yes) {
      ids.add(id);
    } else {
      ids.remove(id);
    }
    return setting('favorites', ids.toList());
  }

  Future<void> setting(String key, dynamic value) async {
    prefs[key] = value;
    notifyListeners();
    try {
      await api.setPreferences(jsonEncode(prefs));
    } catch (e) {
      error = e.toString();
      notifyListeners();
    }
  }

  Future<void> preset(String name, Json? layout, {String? previous}) async {
    final custom = Map<String, dynamic>.from(prefs['presets'] ?? {});
    if (previous != null) custom.remove(previous);
    if (layout == null) {
      custom.remove(name);
    } else {
      custom[name] = clone(layout);
    }
    if (defaultPreset == (previous ?? name)) {
      prefs['preset'] = layout == null ? tutorial : name;
    }
    await setting('presets', custom);
  }
}

/// The canvas, screen and camera of a preset, without its track slots.
Json presetLayout(Json preset) => clone(preset)..remove('slots');
