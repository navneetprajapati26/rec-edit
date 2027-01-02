import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/brand_logo.dart';
import '../../../../core/platform/platform_selection.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/controls.dart';
import '../../../../core/widgets/dialogs.dart';
import '../../../../core/workspace/workspace.dart';
import '../../../../generated/recorder.g.dart';
import '../../../editor/domain/edit_model.dart';
import '../../../editor/domain/track_model.dart';
import '../../../editor/presentation/widgets/track_header.dart';
import '../../../mcp/presentation/widgets/settings.dart';
import '../../../setup/presentation/controllers/setup_controller.dart';
import '../../../instagram/presentation/widgets/instagram_settings.dart';
import '../../../linkedin/presentation/widgets/linkedin_settings.dart';
import '../../../youtube/presentation/widgets/youtube_settings.dart';

Future<void> savePreset(
  BuildContext context,
  WidgetRef ref,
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
  // Read now, not before the question: the presets may have changed.
  if (ref.read(workspaceProvider).presets.containsKey(name)) {
    message(context, 'Choose a different preset name.');
    return;
  }
  await ref
      .read(workspaceProvider.notifier)
      .preset(name, layout, previous: rename);
}

class PresetsSection extends ConsumerWidget {
  const PresetsSection({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(workspaceProvider);
    final actions = ref.read(workspaceProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
                                  : Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                            ),
                            StatusPill(
                              label:
                                  '${(entry.value['width'] as num).round()}×${(entry.value['height'] as num).round()}',
                              color:
                                  (entry.value['height'] as num) >
                                      (entry.value['width'] as num)
                                  ? success
                                  : Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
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
                        actions.setting('preset', entry.key);
                      } else if (action == 'duplicate') {
                        savePreset(
                          context,
                          ref,
                          entry.value,
                          initial: '${entry.key} copy',
                        );
                      } else if (action == 'rename') {
                        savePreset(
                          context,
                          ref,
                          entry.value,
                          rename: entry.key,
                        );
                      } else if (action == 'delete') {
                        actions.preset(entry.key, null);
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
            onPressed: () => actions.setting('preset', tutorial),
            label: const Text('Restore YouTube Tutorial default'),
          ),
        ),
      ],
    );
  }
}

/// Categories of the Settings page, in the order they are listed.
enum SettingsSection {
  general('General', Icons.tune_rounded, 'Appearance and keyboard shortcuts'),
  recording(
    'Recording',
    Icons.videocam_rounded,
    'Devices and layout a new recording starts with',
  ),
  export('Export', Icons.ios_share_rounded, 'Defaults for exported videos'),
  presets(
    'Layout presets',
    Icons.dashboard_rounded,
    'Saved canvas sizes, tracks and frames',
  ),
  storage('Storage', Icons.folder_rounded, 'Where projects are kept'),
  youTube(
    'YouTube',
    Icons.smart_display_rounded,
    'Connect your channel once to upload from any project',
    Brand.youTube,
  ),
  instagram(
    'Instagram',
    Icons.photo_camera_rounded,
    'Connect your account once to publish Reels from any project',
    Brand.instagram,
  ),
  linkedIn(
    'LinkedIn',
    Icons.work_rounded,
    'Connect your profile once to post from any project',
    Brand.linkedIn,
  ),
  mcp(
    'MCP integration',
    Icons.hub_rounded,
    'Connect AI assistants to your editor, locally',
  ),
  about('About', Icons.info_outline_rounded, 'Version and device support');

  const SettingsSection(this.title, this.icon, this.description, [this.brand]);
  final String title;
  final IconData icon;
  final String description;

  /// Shown in place of the icon.
  final Brand? brand;

  Widget mark({required double size, Color? color}) => brand == null
      ? Icon(icon, size: size, color: color)
      : BrandLogo(brand!, size: size);
}

/// Category list beside the content when wide, a chip row above it when narrow.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({this.initial = SettingsSection.general, super.key});
  final SettingsSection initial;
  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late var section = widget.initial;

  PlatformCapabilities get caps =>
      ref.watch(platformCapabilitiesProvider).asData?.value ??
      ref.read(platformBundleProvider).capabilities;

  void open(SettingsSection next) => setState(() => section = next);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final sections = [
        for (final item in SettingsSection.values)
          if (switch (item) {
            SettingsSection.youTube => caps.supportsYouTube,
            SettingsSection.instagram => caps.supportsInstagram,
            SettingsSection.linkedIn => caps.supportsLinkedIn,
            _ => true,
          })
            item,
      ];
      final wide = constraints.maxWidth >= 720;
      final scheme = Theme.of(context).colorScheme;
      final content = SingleChildScrollView(
        // A new key starts every category at the top.
        key: ValueKey(section),
        padding: const EdgeInsets.only(bottom: 88),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  section.title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                Text(
                  section.description,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 16),
                _body(context),
              ],
            ),
          ),
        ),
      );

      if (!wide) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final item in sections)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        avatar: item.mark(size: 16),
                        showCheckmark: false,
                        label: Text(item.title),
                        selected: item == section,
                        onSelected: (_) => open(item),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Expanded(child: content),
          ],
        );
      }

      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 220,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in sections)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: ListTile(
                        dense: true,
                        selected: item == section,
                        selectedTileColor: scheme.secondaryContainer,
                        selectedColor: scheme.onSurface,
                        shape: const RoundedRectangleBorder(
                          borderRadius: radius,
                        ),
                        leading: item.mark(
                          size: 19,
                          color: item == section
                              ? accent
                              : scheme.onSurfaceVariant,
                        ),
                        title: Text(item.title),
                        onTap: () => open(item),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 24),
          Expanded(child: content),
        ],
      );
    },
  );

  Widget _body(BuildContext context) {
    final workspace = ref.watch(workspaceProvider);
    final actions = ref.read(workspaceProvider.notifier);
    final caps = this.caps;
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 12);
    final prefs = workspace.prefs;

    Widget card(List<Widget> children, {String? title}) => ModernCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
            const SizedBox(height: 10),
          ],
          ...children,
        ],
      ),
    );

    Widget option<T>(
      String label,
      String key,
      T fallback,
      Map<T, String> values, {
      String? hint,
    }) {
      final text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          if (hint != null) ...[
            const SizedBox(height: 2),
            Text(hint, style: muted),
          ],
        ],
      );
      final control = Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: radius,
          border: Border.all(color: scheme.outline),
        ),
        child: choices<T>(
          prefs[key] ?? fallback,
          values,
          (v) => actions.setting(key, v),
        ),
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth < 420
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [text, const SizedBox(height: 6), control],
                )
              : Row(
                  children: [
                    Expanded(child: text),
                    const SizedBox(width: 16),
                    SizedBox(width: 260, child: control),
                  ],
                ),
        ),
      );
    }

    switch (section) {
      case SettingsSection.general:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            card([
              option<String>('Appearance', 'appearance', 'system', {
                'system': 'System',
                'light': 'Light',
                'dark': 'Dark',
              }, hint: 'System follows your device'),
            ]),
            const SizedBox(height: 14),
            card(title: 'Keyboard shortcuts', [
              for (final (keys, action) in const [
                ('⌘/Ctrl + N', 'New recording'),
                ('⌘/Ctrl + S', 'Save'),
                ('⌘/Ctrl + E', 'Export'),
                ('⌘/Ctrl + Z', 'Undo'),
                ('Space', 'Play or pause'),
                ('I / O', 'Mark in or out'),
                ('⌘/Ctrl + B', 'Split'),
                ('Delete', 'Remove range'),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(child: Text(action, style: muted)),
                      StatusPill(label: keys, color: scheme.onSurfaceVariant),
                    ],
                  ),
                ),
            ]),
          ],
        );
      case SettingsSection.recording:
        final devices = ref.watch(
          setupProvider.select((setup) => setup.inventory),
        );
        return card([
          option('Camera', 'camera', '', {
            '': 'Choose at recording',
            for (final d in devices?.cameras ?? <CameraDevice>[]) d.id: d.name,
          }),
          option('Microphone', 'mic', '', {
            '': 'Choose at recording',
            for (final d in devices?.microphones ?? <MicrophoneDevice>[])
              d.id: d.name,
          }),
          option('Screen limit', 'capture', 2160, resolutions),
          option('Layout preset', 'preset', tutorial, {
            for (final name in workspace.presets.keys) name: name,
          }),
        ]);
      case SettingsSection.export:
        return card([
          option('Resolution', 'height', 1080, resolutions),
          option('Codec', 'codec', 'H.264', {
            'H.264': 'H.264',
            'HEVC': 'HEVC',
          }, hint: 'H.264 plays almost everywhere'),
          option('Quality', 'quality', 'High', {
            'Standard': 'Standard',
            'High': 'High',
          }),
        ]);
      case SettingsSection.presets:
        return const PresetsSection();
      case SettingsSection.storage:
        final storage = workspace.storage;
        String gb(dynamic value) => value == null || value < 0
            ? 'Unavailable'
            : '${(value / 1e9).toStringAsFixed(2)} GB';
        Future<void> folder(FolderAction action) async {
          try {
            await actions.api.storage(action);
            if (action != FolderAction.reveal) await actions.reload();
          } catch (e) {
            if (context.mounted) message(context, e);
          }
        }

        return card(title: 'Project folder', [
          SelectableText(
            storage['path'] ?? caps.storageLabel,
            style: TextStyle(fontSize: 12, color: scheme.onSurface),
          ),
          const SizedBox(height: 4),
          Text(
            '${gb(storage['used'])} used  ·  ${gb(storage['free'])} available',
            style: muted,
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
            style: caps.isWeb
                ? muted.copyWith(
                    color: Theme.of(context).colorScheme.legible(warn),
                  )
                : muted,
          ),
        ]);
      case SettingsSection.youTube:
        return const YouTubeSettings();
      case SettingsSection.instagram:
        return const InstagramSettings();
      case SettingsSection.linkedIn:
        return const LinkedInSettings();
      case SettingsSection.mcp:
        return const McpSettings();
      case SettingsSection.about:
        return card(title: 'This device', [
          FutureBuilder<String>(
            future: ref
                .read(platformBundleProvider)
                .recorderApi
                .getNativeVersion(),
            builder: (_, snapshot) => Text(
              'RECedit ${snapshot.data ?? ''}  ·  ${caps.displayName}',
              style: muted,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _capChip(context, 'Screen', caps.screenCapture),
              _capChip(context, 'Camera', caps.cameraCapture),
              _capChip(context, 'Mic', caps.microphoneCapture),
              _capChip(context, 'H.264', caps.h264Encoding),
              _capChip(context, 'HEVC', caps.hevcEncoding),
              _capChip(context, 'WebCodecs', caps.webCodecsAvailable),
              _capChip(context, 'OPFS', caps.supportsOpfs),
              _capChip(context, 'Embedded MCP', caps.embeddedMcpServer),
              _capChip(context, 'MCP Bridge', caps.mcpBridgeAvailable),
            ],
          ),
          if (caps.backgroundRecordingNote.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(caps.backgroundRecordingNote, style: muted),
          ],
        ]);
    }
  }
}

Widget _capChip(
  BuildContext context,
  String label,
  bool available,
) => StatusPill(
  label: label,
  color: available ? success : Theme.of(context).colorScheme.onSurfaceVariant,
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

    Widget frameBox(Json slot) {
      final f = slot['frame'] as Json;
      return Positioned(
        left: (f['x'] as num).toDouble() * scale,
        top: (f['y'] as num).toDouble() * scale,
        width: (f['width'] as num).toDouble() * scale,
        height: (f['height'] as num).toDouble() * scale,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: trackColor(context, slot).withValues(alpha: 0.7),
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
            color: Theme.of(context).colorScheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(
              color: active
                  ? accent
                  : Theme.of(context).colorScheme.outlineVariant,
              width: active ? 1.5 : 1,
            ),
          ),
          child: Stack(
            children: [
              for (final slot in slotsOf(layout).reversed)
                if (slot['kind'] == 'video' &&
                    slot['frame'] is Map &&
                    slot['frame']['visible'] != false)
                  frameBox(slot),
            ],
          ),
        ),
      ),
    );
  }
}
