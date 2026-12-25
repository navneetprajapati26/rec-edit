import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/platform_selection.dart';
import '../../generated/recorder.g.dart';
import '../editor/edit_model.dart';
import '../mcp/settings.dart';
import '../setup/setup_controller.dart';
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
      padding: const EdgeInsets.only(bottom: 88),
      children: [
        for (final entry in model.presets.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: ModernCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  _PresetPreviewBadge(
                    layout: entry.value,
                    active: entry.key == model.defaultPreset,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.key,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            StatusPill(
                              label: entry.key == model.defaultPreset
                                  ? 'Default'
                                  : builtins().containsKey(entry.key)
                                  ? 'Built-in'
                                  : 'Custom',
                              color: entry.key == model.defaultPreset
                                  ? accent
                                  : muted,
                            ),
                            StatusPill(
                              label:
                                  '${(entry.value['width'] as num).round()}×${(entry.value['height'] as num).round()}',
                              color: (entry.value['height'] as num) >
                                      (entry.value['width'] as num)
                                  ? success
                                  : muted,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Preset actions',
                    icon: const Icon(Icons.more_horiz_rounded),
                    onSelected: (action) {
                      if (action == 'default') {
                        model.setting('preset', entry.key);
                      } else if (action == 'duplicate') {
                        savePreset(
                          context,
                          model,
                          entry.value,
                          initial: '${entry.key} copy',
                        );
                      } else if (action == 'rename') {
                        savePreset(
                          context,
                          model,
                          entry.value,
                          rename: entry.key,
                        );
                      } else if (action == 'delete') {
                        model.preset(entry.key, null);
                      }
                    },
                    itemBuilder: (_) => [
                      if (model.defaultPreset != entry.key)
                        const PopupMenuItem(
                          value: 'default',
                          child: Text('Make default'),
                        ),
                      const PopupMenuItem(
                        value: 'duplicate',
                        child: Text('Duplicate'),
                      ),
                      if (!builtins().containsKey(entry.key)) ...[
                        const PopupMenuItem(
                          value: 'rename',
                          child: Text('Rename'),
                        ),
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('Delete'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.restore_rounded, size: 17),
            onPressed: () => model.setting('preset', tutorial),
            label: const Text('Restore YouTube Tutorial default'),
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
    final caps = ref.watch(platformCapabilitiesProvider).asData?.value ??
        ref.read(platformBundleProvider).capabilities;
    final prefs = workspace.prefs;
    final storage = workspace.storage;
    String gb(dynamic value) => value == null || value < 0
        ? 'Unavailable'
        : '${(value / 1e9).toStringAsFixed(2)} GB';

    Widget sectionTitle(String label, IconData icon) => Padding(
      padding: const EdgeInsets.only(bottom: 10, top: 6),
      child: Row(
        children: [
          Icon(icon, size: 16, color: accent),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              color: textPrimary,
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );

    Widget option<T>(
      String label,
      String key,
      T fallback,
      Map<T, String> values,
    ) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: const TextStyle(fontSize: 13)),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: elevated,
                borderRadius: radius,
                border: Border.all(color: line),
              ),
              child: choices<T>(
                prefs[key] ?? fallback,
                values,
                (v) => workspace.setting(key, v),
              ),
            ),
          ),
        ],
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
      padding: const EdgeInsets.only(bottom: 88),
      children: [
        const McpSettings(),
        const SizedBox(height: 16),
        ModernCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              sectionTitle('Recording defaults', Icons.videocam_rounded),
              option('Camera', 'camera', '', {
                '': 'Choose at recording',
                for (final d in setup.inventory?.cameras ?? <CameraDevice>[])
                  d.id: d.name,
              }),
              option('Microphone', 'mic', '', {
                '': 'Choose at recording',
                for (final d
                    in setup.inventory?.microphones ?? <MicrophoneDevice>[])
                  d.id: d.name,
              }),
              option('Screen limit', 'capture', 2160, resolutions),
              option('Layout preset', 'preset', tutorial, {
                for (final name in workspace.presets.keys) name: name,
              }),
            ],
          ),
        ),
        const SizedBox(height: 14),
        ModernCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              sectionTitle('Export defaults', Icons.ios_share_rounded),
              option('Resolution', 'height', 1080, resolutions),
              option('Codec', 'codec', 'H.264', {
                'H.264': 'H.264',
                'HEVC': 'HEVC',
              }),
              option('Quality', 'quality', 'High', {
                'Standard': 'Standard',
                'High': 'High',
              }),
            ],
          ),
        ),
        const SizedBox(height: 14),
        ModernCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              sectionTitle('Platform capabilities', Icons.memory_rounded),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _capChip('Screen', caps.screenCapture),
                  _capChip('Camera', caps.cameraCapture),
                  _capChip('Mic', caps.microphoneCapture),
                  _capChip('H.264', caps.h264Encoding),
                  _capChip('HEVC', caps.hevcEncoding),
                  _capChip('WebCodecs', caps.webCodecsAvailable),
                  _capChip('OPFS', caps.supportsOpfs),
                  _capChip('Embedded MCP', caps.embeddedMcpServer),
                  _capChip('MCP Bridge', caps.mcpBridgeAvailable),
                ],
              ),
              if (caps.backgroundRecordingNote.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  caps.backgroundRecordingNote,
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        ModernCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              sectionTitle('Project storage', Icons.folder_rounded),
              SelectableText(
                storage['path'] ?? caps.storageLabel,
                style: const TextStyle(fontSize: 12, color: textPrimary),
              ),
              const SizedBox(height: 4),
              Text(
                '${gb(storage['used'])} used  ·  ${gb(storage['free'])} available',
                style: const TextStyle(color: muted, fontSize: 12),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (caps.supportsFileSystemPicker)
                    OutlinedButton(
                      onPressed: () => folder(FolderAction.choose),
                      child: const Text('Choose folder…'),
                    ),
                  if (caps.supportsRevealInFileManager)
                    OutlinedButton(
                      onPressed: () => folder(FolderAction.reveal),
                      child: Text(caps.fileManagerLabel),
                    ),
                  TextButton(
                    onPressed: () => folder(FolderAction.useDefault),
                    child: const Text('Restore default'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                caps.isWeb
                    ? 'Browser-managed recordings remain in OPFS/IndexedDB. Clearing browser site data removes them.'
                    : 'Existing projects stay in their original folders.',
                style: TextStyle(
                  color: caps.isWeb ? warn : muted,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        ModernCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              sectionTitle('Keyboard shortcuts', Icons.keyboard_rounded),
              const Text(
                '⌘/Ctrl+N  New recording    ·    ⌘/Ctrl+S  Save\n⌘/Ctrl+E  Export    ·    ⌘/Ctrl+Z  Undo\nSpace  Play/pause    ·    I / O  Mark in/out\n⌘/Ctrl+B  Split    ·    Delete  Remove range',
                style: TextStyle(color: muted, fontSize: 12, height: 1.6),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Center(
          child: FutureBuilder<String>(
            future: ref
                .read(platformBundleProvider)
                .recorderApi
                .getNativeVersion(),
            builder: (_, snapshot) => Text(
              'FrameCast ${snapshot.data ?? ''}  ·  ${caps.displayName}',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ),
        ),
      ],
    );
  }
}

Widget _capChip(String label, bool available) => StatusPill(
  label: label,
  color: available ? success : muted,
  icon: available ? Icons.check_circle_rounded : Icons.remove_circle_outline,
);

/// Flat miniature wireframe showing canvas aspect ratio, screen, and webcam frames.
class _PresetPreviewBadge extends StatelessWidget {
  const _PresetPreviewBadge({required this.layout, required this.active});
  final Json layout;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final cw = (layout['width'] as num).toDouble();
    final ch = (layout['height'] as num).toDouble();
    const boxSize = 46.0;
    final scale = cw >= ch ? boxSize / cw : boxSize / ch;
    final drawW = cw * scale;
    final drawH = ch * scale;

    Widget frameBox(String key, Color fill) {
      final f = layout[key] as Json;
      if (f['visible'] != true) return const SizedBox.shrink();
      return Positioned(
        left: (f['x'] as num).toDouble() * scale,
        top: (f['y'] as num).toDouble() * scale,
        width: (f['width'] as num).toDouble() * scale,
        height: (f['height'] as num).toDouble() * scale,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(
              f['shape'] == 'circle'
                  ? 999
                  : f['shape'] == 'rectangle'
                  ? 0
                  : 3,
            ),
          ),
        ),
      );
    }

    return SizedBox(
      width: 50,
      height: 50,
      child: Center(
        child: Container(
          width: drawW,
          height: drawH,
          decoration: BoxDecoration(
            color: appBackground,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(
              color: active ? accent : line,
              width: active ? 1.5 : 1,
            ),
          ),
          child: Stack(
            children: [
              frameBox('screen', accent.withValues(alpha: 0.55)),
              frameBox('camera', success.withValues(alpha: 0.8)),
            ],
          ),
        ),
      ),
    );
  }
}
