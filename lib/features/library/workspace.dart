import 'dart:convert';

import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/media_widgets.dart';
import '../../core/platform/platform_selection.dart';
import '../../generated/recorder.g.dart';
import '../editor/edit_model.dart';
import '../editor/track_model.dart';

export 'desktop.dart';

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

void message(BuildContext context, Object error) {
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(error.toString())));
  }
}

/// Formats a duration in milliseconds concisely as `M:SS` or `H:MM:SS`.
String formatShortMs(int ms) {
  final totalSeconds = (ms < 0 ? 0 : ms) ~/ 1000;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  if (hours > 0) return '$hours:${two(minutes)}:${two(seconds)}';
  return '$minutes:${two(seconds)}';
}

/// Extracts a project ID from `ProjectApi.createEmptyProject`, supporting both
/// a raw UUID string and a JSON object containing an `id` field.
String extractCreatedProjectId(String raw) {
  final trimmed = raw.trim();
  if (trimmed.startsWith('{')) {
    final decoded = jsonDecode(trimmed);
    if (decoded is Map && decoded['id'] is String) {
      return (decoded['id'] as String).trim();
    }
  }
  return trimmed;
}

Future<String?> askName(
  BuildContext context,
  String title,
  String initial,
) async {
  var name = initial;
  return showDialog<String>(
    context: context,
    builder: (context) {
      void submit() {
        if (name.trim().isNotEmpty) Navigator.pop(context, name.trim());
      }

      return AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 340,
          child: TextFormField(
            autofocus: true,
            initialValue: initial,
            onChanged: (v) => name = v,
            onFieldSubmitted: (_) => submit(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(onPressed: submit, child: const Text('Save')),
        ],
      );
    },
  );
}

Widget tool(
  String label,
  IconData icon,
  VoidCallback? action, {
  Color? color,
}) => IconButton(
  tooltip: label,
  onPressed: action,
  constraints: const BoxConstraints.tightFor(width: 32, height: 32),
  padding: const EdgeInsets.all(4),
  visualDensity: VisualDensity.compact,
  icon: Icon(icon, size: 18, color: color),
);

Widget choices<T>(
  T? selected,
  Map<T, String> values,
  ValueChanged<T> pick, {
  String hint = 'Select',
}) => DropdownButtonHideUnderline(
  child: DropdownButton<T>(
    value: values.containsKey(selected) ? selected : null,
    hint: Text(hint),
    isExpanded: true,
    isDense: true,
    borderRadius: BorderRadius.circular(4),
    items: [
      for (final entry in values.entries)
        DropdownMenuItem(
          value: entry.key,
          child: Text(
            entry.value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
    onChanged: (v) {
      if (v != null) pick(v);
    },
  ),
);

class Thumbnail extends StatefulWidget {
  const Thumbnail(
    this.api,
    this.id, {
    required super.key,
    this.time = -1,
    this.token = 0,
  });
  final ProjectApi api;
  final String id;
  final int time, token;
  @override
  State<Thumbnail> createState() => _ThumbnailState();
}

class _ThumbnailState extends State<Thumbnail> {
  late final path = loadThumbnail();
  Future<String> loadThumbnail() async {
    final file = await widget.api.thumbnail(
      widget.id,
      widget.time,
      widget.token,
    );
    if (widget.time < 0 && file.isNotEmpty) await evictPlatformImage(file);
    return file;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: path,
    builder: (context, snapshot) {
      if (!snapshot.hasData || snapshot.data!.isEmpty) {
        return ColoredBox(
          color: Color(0xff17191e),
          child: Center(
            child: Icon(
              Icons.movie_outlined,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        );
      }
      return platformImage(
        snapshot.data!,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
      );
    },
  );
}
