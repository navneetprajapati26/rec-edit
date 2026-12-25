import '../mcp/settings.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../generated/recorder.g.dart';
import '../setup/setup_controller.dart';
import '../editor/edit_model.dart';
import 'workspace.dart';

Future<void> savePreset(
  BuildContext context,
  Workspace model,
  Json layout, {
  String? rename,
  String initial = '',
}) async {
  final name = await askName(
    context,
    rename == null ? 'Save layout preset' : 'Rename preset',
    rename ?? initial,
  );
  if (name == null || name == rename || !context.mounted) return;
  if (model.presets.containsKey(name)) {
    message(context, 'Choose a different preset name.');
    return;
  }
  await model.preset(name, layout, previous: rename);
}

class PresetsScreen extends ConsumerWidget {
  const PresetsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(workspaceProvider);
    return ListView(
      children: [
        for (final entry in model.presets.entries)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.dashboard_customize_outlined),
            title: Text(entry.key),
            subtitle: Text(
              entry.key == model.defaultPreset
                  ? 'Recording default'
                  : builtins().containsKey(entry.key)
                  ? 'Built-in'
                  : 'Custom',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (model.defaultPreset != entry.key)
                  TextButton(
                    onPressed: () => model.setting('preset', entry.key),
                    child: const Text('Make default'),
                  ),
                tool(
                  'Duplicate preset',
                  Icons.copy_outlined,
                  () => savePreset(
                    context,
                    model,
                    entry.value,
                    initial: '${entry.key} copy',
                  ),
                ),
                if (!builtins().containsKey(entry.key)) ...[
                  tool(
                    'Rename preset',
                    Icons.edit_outlined,
                    () => savePreset(
                      context,
                      model,
                      entry.value,
                      rename: entry.key,
                    ),
                  ),
                  tool(
                    'Delete preset',
                    Icons.delete_outline,
                    () => model.preset(entry.key, null),
                  ),
                ],
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => model.setting('preset', tutorial),
            child: const Text('Restore YouTube Tutorial default'),
          ),
        ),
      ],
    );
  }
}

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workspace = ref.watch(workspaceProvider);
    final setup = ref.watch(setupProvider);
    final prefs = workspace.prefs;
    final storage = workspace.storage;
    String gb(dynamic value) => value == null || value < 0
        ? 'Unavailable'
        : '${(value / 1e9).toStringAsFixed(2)} GB';
    Widget option<T>(
      String label,
      String key,
      T fallback,
      Map<T, String> values,
    ) => ListTile(
      title: Text(label),
      trailing: SizedBox(
        width: 280,
        child: choices<T>(
          prefs[key] ?? fallback,
          values,
          (v) => workspace.setting(key, v),
        ),
      ),
    );
    Future<void> folder(FolderAction action) async {
      try {
        await workspace.api.storage(action);
        if (action != FolderAction.reveal) await workspace.reload();
      } catch (e) {
        if (context.mounted) message(context, e);
      }
    }

    return ListView(
      children: [
        const McpSettings(),
        const Text(
          'Recording defaults',
          style: TextStyle(color: accent, fontWeight: FontWeight.w600),
        ),
        option('Camera', 'camera', '', {
          '': 'Choose at recording',
          for (final d in setup.inventory?.cameras ?? <CameraDevice>[])
            d.id: d.name,
        }),
        option('Microphone', 'mic', '', {
          '': 'Choose at recording',
          for (final d in setup.inventory?.microphones ?? <MicrophoneDevice>[])
            d.id: d.name,
        }),
        option('Screen capture limit', 'capture', 2160, resolutions),
        option('Layout preset', 'preset', tutorial, {
          for (final name in workspace.presets.keys) name: name,
        }),
        const Divider(height: 28),
        const Text(
          'Export defaults',
          style: TextStyle(color: accent, fontWeight: FontWeight.w600),
        ),
        option('Resolution', 'height', 1080, resolutions),
        option('Codec', 'codec', 'H.264', {'H.264': 'H.264', 'HEVC': 'HEVC'}),
        option('Quality', 'quality', 'High', {
          'Standard': 'Standard',
          'High': 'High',
        }),
        const Divider(height: 28),
        const Text(
          'Project storage',
          style: TextStyle(color: accent, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 14),
        SelectableText(storage['path'] ?? 'Unavailable'),
        Text(
          '${gb(storage['used'])} used   ·   ${gb(storage['free'])} available',
          style: const TextStyle(color: muted),
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: () => folder(FolderAction.choose),
              child: const Text('Choose folder…'),
            ),
            TextButton(
              onPressed: () => folder(FolderAction.reveal),
              child: const Text('Reveal in Finder'),
            ),
            TextButton(
              onPressed: () => folder(FolderAction.useDefault),
              child: const Text('Restore default'),
            ),
          ],
        ),
        const Text('Existing projects stay in their original folders.'),
        const Divider(height: 28),
        const Text(
          'Keyboard shortcuts',
          style: TextStyle(color: accent, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        const Text(
          '⌘N  New recording      ⌘S  Save      ⌘E  Export      ⌘Z  Undo      ⇧⌘Z  Redo\nSpace  Play/pause      I / O  Mark in/out      ⌘B  Split      Delete  Remove selection\nArrows  Seek or move layer      Esc  Clear selection',
        ),
        const Divider(height: 28),
        FutureBuilder<String>(
          future: RecorderHostApi().getNativeVersion(),
          builder: (_, snapshot) =>
              Text('FrameCast ${snapshot.data ?? ''}  ·  macOS'),
        ),
      ],
    );
  }
}
