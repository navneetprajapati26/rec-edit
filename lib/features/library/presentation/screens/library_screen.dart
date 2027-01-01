import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/brand_logo.dart';
import '../../../../core/platform/platform_selection.dart';
import '../../../../core/platform/responsive.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/dialogs.dart';
import '../../../../core/widgets/thumbnail.dart';
import '../../../../core/workspace/workspace.dart';
import '../../../../generated/recorder.g.dart';
import '../../../editor/domain/edit_model.dart';
import '../../../editor/presentation/screens/editor_screen.dart';
import '../../../mcp/application/integration.dart';
import '../../../phone_camera/presentation/screens/webcam_screen.dart';
import '../../../studio/presentation/screens/studio_screen.dart';
import '../../../youtube/presentation/controllers/youtube_controller.dart';
import '../../../youtube/presentation/screens/youtube_screen.dart';
import 'settings.dart';

/// Quick-start option selected inside the "New Project" container dialog.
enum NewProjectQuickStart { empty, recordScreenCamera, aiPlaceholder }

/// Result returned from [showNewProjectDialog].
class NewProjectChoice {
  const NewProjectChoice({required this.name, required this.quickStart});
  final String name;
  final NewProjectQuickStart quickStart;
}

/// Shows the multi-clip "New Project" container creation dialog.
///
/// When [supportsMultiClip] is `false`, container creation is disabled and
/// [unavailableReason] is displayed honestly inside the dialog.
Future<NewProjectChoice?> showNewProjectDialog(
  BuildContext context, {
  String initialName = 'Untitled Project',
  bool supportsMultiClip = true,
  String? unavailableReason,
}) {
  return showDialog<NewProjectChoice>(
    context: context,
    builder: (_) => _NewProjectDialog(
      initialName: initialName,
      supportsMultiClip: supportsMultiClip,
      unavailableReason: unavailableReason,
    ),
  );
}

class _NewProjectDialog extends StatefulWidget {
  const _NewProjectDialog({
    required this.initialName,
    required this.supportsMultiClip,
    this.unavailableReason,
  });

  final String initialName;
  final bool supportsMultiClip;
  final String? unavailableReason;

  @override
  State<_NewProjectDialog> createState() => _NewProjectDialogState();
}

class _NewProjectDialogState extends State<_NewProjectDialog> {
  late final TextEditingController _nameController = TextEditingController(
    text: widget.initialName,
  );
  NewProjectQuickStart _selected = NewProjectQuickStart.empty;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!widget.supportsMultiClip) return;
    final trimmed = _nameController.text.trim();
    if (trimmed.isEmpty) return;
    Navigator.pop(
      context,
      NewProjectChoice(name: trimmed, quickStart: _selected),
    );
  }

  @override
  Widget build(BuildContext context) {
    final disabledReason =
        widget.unavailableReason ??
        'Multi-clip projects are currently supported on macOS.';

    Widget optionCard({
      required NewProjectQuickStart value,
      required IconData icon,
      required String title,
      required String description,
    }) {
      final selected = _selected == value;
      final enabled = widget.supportsMultiClip;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: selected && enabled
              ? Theme.of(context).colorScheme.secondaryContainer
              : Theme.of(context).colorScheme.surfaceBright,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: enabled ? () => setState(() => _selected = value) : null,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: selected && enabled
                      ? accent
                      : Theme.of(context).colorScheme.outlineVariant,
                  width: selected && enabled ? 1.4 : 1,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      selected
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      size: 18,
                      color: !enabled
                          ? Theme.of(context).colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.45)
                          : (selected
                                ? accent
                                : Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Icon(
                    icon,
                    size: 19,
                    color: !enabled
                        ? Theme.of(context).colorScheme.onSurfaceVariant
                              .withValues(alpha: 0.45)
                        : (selected
                              ? accent
                              : Theme.of(context).colorScheme.onSurface),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: enabled
                                ? Theme.of(context).colorScheme.onSurface
                                : Theme.of(context).colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.6),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          description,
                          style: TextStyle(
                            fontSize: 12,
                            color: enabled
                                ? Theme.of(context).colorScheme.onSurfaceVariant
                                : Theme.of(context).colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.5),
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return AlertDialog(
      title: const Text('New Project'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Project name',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _nameController,
                autofocus: true,
                enabled: widget.supportsMultiClip,
                decoration: const InputDecoration(hintText: 'Untitled Project'),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 16),
              Text(
                'Quick start',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              optionCard(
                value: NewProjectQuickStart.empty,
                icon: Icons.folder_open_rounded,
                title: 'Empty Project',
                description: 'Open a blank multi-clip project container and add recordings, imports, or AI slots later.',
              ),
              optionCard(
                value: NewProjectQuickStart.recordScreenCamera,
                icon: Icons.screen_share_rounded,
                title: 'Start with Screen + Camera Recording',
                description: 'Record directly into this project’s media pool and open it in the editor.',
              ),
              optionCard(
                value: NewProjectQuickStart.aiPlaceholder,
                icon: Icons.auto_awesome_outlined,
                title: 'Start with AI Placeholder',
                description: 'Create a 5-second AI visual slot inside the project so you can plan or generate media via MCP.',
              ),
              if (!widget.supportsMultiClip) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: warn.withValues(alpha: 0.12),
                    borderRadius: radius,
                    border: Border.all(color: warn.withValues(alpha: 0.35)),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 16,
                        color: Theme.of(context).colorScheme.legible(warn),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          disabledReason,
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context).colorScheme.legible(warn),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: widget.supportsMultiClip ? _submit : null,
          child: const Text('Create Project'),
        ),
      ],
    );
  }
}

/// Views of "All Recordings".
enum RecordingFilter {
  all('All', Icons.video_library_outlined),
  recent('Recent', Icons.schedule_rounded),
  favorites('Favorites', Icons.star_outline_rounded);

  const RecordingFilter(this.label, this.icon);
  final String label;
  final IconData icon;
}

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});
  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  late final integration = ref.read(mcpProvider.notifier).service;
  @override
  void initState() {
    super.initState();
    integration.libraryContext = context;
    integration.open = (id) async {
      if (busy || ModalRoute.of(context)?.isCurrent != true) {
        throw const FormatException('Return to library first');
      }
      final opened = Completer<void>();
      unawaited(
        run(() async {
          try {
            await edit(id, opened: opened);
          } catch (error, stack) {
            if (!opened.isCompleted) opened.completeError(error, stack);
            rethrow;
          }
        }),
      );
      await opened.future;
    };
  }

  @override
  void dispose() {
    integration.libraryContext = null;
    integration.open = null;
    super.dispose();
  }

  int page = 0;
  bool grid = true;
  String query = '', sort = 'Last modified';
  bool busy = false;
  RecordingFilter filter = RecordingFilter.all;
  static const allPage = 0, trashPage = 1, youTubePage = 2, settingsPage = 3;
  static const sections = ['All Recordings', 'Trash', 'YouTube', 'Settings'];
  static const icons = [
    Icons.video_library_rounded,
    Icons.delete_outline_rounded,
    Icons.smart_display_rounded,
    Icons.settings_rounded,
  ];

  static Widget _mark(int page, {double? size, Color? color}) =>
      page == youTubePage
      ? BrandLogo(Brand.youTube, size: size)
      : Icon(icons[page], size: size, color: color);

  /// Pages that show no recordings.
  bool get otherPage => page == youTubePage || page == settingsPage;

  void go(int next) => setState(() {
    page = next;
    query = '';
    sort = 'Last modified';
    filter = RecordingFilter.all;
  });

  /// Projects for the current page. "Recent" is the 12 last modified.
  List<Json> _visible(WorkspaceState model, RecordingFilter filter) {
    var entries = model.projects
        .where((p) => p['trash'] == (page == trashPage))
        .toList();
    if (page == allPage && filter == RecordingFilter.recent) {
      entries.sort((a, b) => b['modified'].compareTo(a['modified']) as int);
      entries = entries.take(12).toList();
    } else if (page == allPage && filter == RecordingFilter.favorites) {
      entries = entries.where((p) => model.favorite(p['id'])).toList();
    }
    return entries;
  }

  Widget _filters(WorkspaceState model) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final value in RecordingFilter.values)
        ChoiceChip(
          avatar: Icon(value.icon, size: 16),
          showCheckmark: false,
          label: Text('${value.label}  ${_visible(model, value).length}'),
          selected: filter == value,
          onSelected: (_) => setState(() => filter = value),
        ),
    ],
  );

  /// A snapshot: read it again after every change or `await`.
  WorkspaceState get workspace => ref.read(workspaceProvider);
  WorkspaceNotifier get actions => ref.read(workspaceProvider.notifier);

  Future<void> run(Future<void> Function() work) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await work();
    } catch (e) {
      if (mounted) message(context, e);
    } finally {
      if (mounted) {
        await actions.reload();
        if (mounted) setState(() => busy = false);
      }
    }
  }

  Future<void> edit(
    String id, {
    bool export = false,
    String? firstTakeId,
    Completer<void>? opened,
  }) async {
    final api = actions.api;
    final data = jsonDecode(await api.openProject(id)) as Json;
    if (!mounted) {
      await api.closeProject();
      opened?.completeError(const FormatException('Library closed'));
      return;
    }
    final closed = Navigator.push(
      context,
      MaterialPageRoute<String>(
        builder: (_) => EditorScreen({
          ...data,
          'export': export,
          'firstTakeId': ?firstTakeId,
        }),
      ),
    );
    if (opened != null) {
      await WidgetsBinding.instance.endOfFrame;
      opened.complete();
    }
    final next = await closed;
    if (!mounted || next == null) return;
    await edit(next);
  }

  void record() => run(recordFlow);
  Future<void> recordFlow() async {
    final id = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const StudioScreen()),
    );
    if (id != null && mounted) await edit(id);
  }

  void newProject() {
    final caps =
        ref.read(platformCapabilitiesProvider).asData?.value ??
        ref.read(platformBundleProvider).capabilities;
    run(() => newProjectFlow(caps));
  }

  Future<void> newProjectFlow(PlatformCapabilities caps) async {
    final choice = await showNewProjectDialog(
      context,
      supportsMultiClip: caps.supportsMultiClipProjects,
      unavailableReason: caps.reasonUnavailable('multiClipProjects'),
    );
    if (choice == null || !mounted || !caps.supportsMultiClipProjects) return;

    final api = actions.api;
    final createdRaw = await api.createEmptyProject(choice.name, null, null);
    final projectId = extractCreatedProjectId(createdRaw);
    if (projectId.isEmpty || !mounted) return;

    switch (choice.quickStart) {
      case NewProjectQuickStart.empty:
        await edit(projectId);
      case NewProjectQuickStart.recordScreenCamera:
        final captured = await Navigator.push<Object?>(
          context,
          MaterialPageRoute(
            builder: (_) => StudioScreen(
              targetProjectId: projectId,
              targetProjectName: choice.name,
              initialCaptureMode: CaptureMode.screenCamera,
              returnAssetOnFinish: true,
            ),
          ),
        );
        if (!mounted) return;
        if (captured is StudioCaptureResult && captured.assetId.isNotEmpty) {
          await api.finalizeRecordedAsset(
            captured.projectId,
            captured.assetId,
            'Screen + Camera Recording',
            captured.captureModeWire,
          );
          if (mounted) await edit(projectId, firstTakeId: captured.assetId);
        }
      case NewProjectQuickStart.aiPlaceholder:
        await api.createAiPlaceholder(
          projectId,
          'AI Intro Clip',
          5000,
          1920,
          1080,
          null,
          null,
          null,
        );
        if (mounted) await edit(projectId);
    }
  }

  Future<void> action(Json item, LibraryAction action) async {
    final title = item['name'] as String;
    String name = title;
    if (action == LibraryAction.rename) {
      final next = await askName(context, 'Rename recording', title);
      if (next == null) return;
      name = next;
    }
    if (mounted && action == LibraryAction.deletePermanently) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Permanently delete?'),
          content: Text(
            '“$title” and its media will be permanently removed. This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: recordRed),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (yes != true) return;
    }
    if (mounted) {
      await run(() async {
        await actions.api.manage(item['id'], action, name);
      });
    }
  }

  Widget _newProjectButton({
    String label = 'New Project',
    bool iconOnly = false,
  }) {
    final caps =
        ref.watch(platformCapabilitiesProvider).asData?.value ??
        ref.read(platformBundleProvider).capabilities;
    final supported = caps.supportsMultiClipProjects;
    final tooltip = supported
        ? 'Create a multi-clip project container'
        : (caps.reasonUnavailable('multiClipProjects') ??
              'Multi-clip projects are currently supported on macOS.');
    if (iconOnly) {
      return _toolbarButton(
        supported ? label : tooltip,
        Icons.create_new_folder_outlined,
        busy || workspace.loading ? null : newProject,
      );
    }
    return Tooltip(
      message: tooltip,
      child: OutlinedButton.icon(
        onPressed: busy || workspace.loading ? null : newProject,
        icon: Icon(
          Icons.create_new_folder_outlined,
          size: 18,
          color: supported
              ? Theme.of(context).colorScheme.onSurface
              : Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        label: Text(
          label,
          style: TextStyle(
            color: supported
                ? Theme.of(context).colorScheme.onSurface
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  bool get _canBeWebcam =>
      ref.read(platformBundleProvider).capabilities.canBeWebcam;

  void _useAsWebcam() => unawaited(
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => WebcamScreen()),
    ),
  );

  Widget _webcamButton() => OutlinedButton.icon(
    onPressed: busy ? null : _useAsWebcam,
    icon: const Icon(Icons.phonelink_rounded, size: 17),
    label: const Text('Use as webcam'),
  );

  Widget _primaryRecordButton({String label = 'New Recording'}) {
    return Container(
      decoration: const BoxDecoration(color: accent, borderRadius: radius),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: radius,
          onTap: busy || workspace.loading ? null : record,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.fiber_manual_record,
                  color: Colors.white,
                  size: 14,
                ),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget card(Json item, {bool isCompact = false}) {
    final trash = item['trash'] as bool;
    final ready = item['status'] == 'ready';
    final modified = DateTime.fromMillisecondsSinceEpoch(
      ((item['modified'] as num) * 1000).round(),
    );
    final date = MaterialLocalizations.of(context).formatMediumDate(modified);
    final id = item['id'] as String;
    final isFav = workspace.favorite(id);
    final options = <Object, String>{
      if (!trash && ready) ...{
        'open': 'Open in editor',
        'favorite': isFav ? 'Remove from Favorites' : 'Add to Favorites',
        'export': 'Export…',
        'info': 'Project info',
      },
      if (!trash && ready) ...{
        LibraryAction.rename: 'Rename',
        LibraryAction.duplicate: 'Duplicate',
      },
      if (!ready) LibraryAction.recover: 'Recover project',
      LibraryAction.reveal: ref
          .read(platformBundleProvider)
          .capabilities
          .fileManagerLabel,
      if (trash) ...{
        LibraryAction.restore: 'Restore',
        LibraryAction.deletePermanently: 'Delete permanently',
      } else
        LibraryAction.trash: 'Move to Trash',
    };
    void open() {
      if (trash) return;
      if (ready) {
        run(() => edit(id));
      } else {
        action(item, LibraryAction.recover);
      }
    }

    void dispatch(Object selection) {
      if (selection is LibraryAction) {
        action(item, selection);
        return;
      }
      if (selection == 'open') {
        open();
        return;
      }
      if (selection == 'favorite') {
        actions.star(id, !isFav);
        return;
      }
      if (selection == 'export') {
        run(() => edit(id, export: true));
        return;
      }
      showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(item['name']),
          content: SelectableText(
            '${item["width"]} × ${item["height"]}  ·  ${timestamp(item["duration"], precise: true)}\n${item["flat"] == true ? "Single track" : "Multi-layer"}  ·  ${((item["bytes"] ?? 0) / 1048576).toStringAsFixed(1)} MB\nModified $date',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    }

    final hasClips = ((item['version'] as num?) ?? 0) >= 2;
    final assetCount = (item['assetCount'] as num?)?.toInt() ?? 0;
    final clipCount = (item['clipCount'] as num?)?.toInt() ?? 0;
    final showCountPill = hasClips && (assetCount > 1 || clipCount > 1);
    final countLabel = assetCount > 1 && clipCount > 0
        ? '$assetCount assets · $clipCount clips'
        : assetCount > 1
        ? '$assetCount assets'
        : '$clipCount clips';

    final thumbnail = ClipRRect(
      borderRadius: const BorderRadius.all(Radius.circular(12)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (ready)
            Thumbnail(actions.api, id, key: ValueKey('$id-${item['modified']}'))
          else
            ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              child: Center(
                child: Icon(
                  Icons.warning_amber_rounded,
                  color: Theme.of(context).colorScheme.legible(warn),
                  size: 32,
                ),
              ),
            ),
          if (showCountPill)
            Positioned(
              top: 8,
              right: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.mediaBadge
                      .withValues(alpha: 0.85),
                  borderRadius: pillRadius,
                  border: Border.all(color: accent.withValues(alpha: 0.45)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.layers_outlined, size: 11, color: accent),
                    const SizedBox(width: 4),
                    Text(
                      countLabel,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Positioned(
            bottom: 8,
            right: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.mediaBadge
                    .withValues(alpha: 0.85),
                borderRadius: pillRadius,
                border: Border.all(color: Colors.white12),
              ),
              child: Text(
                timestamp(item['duration']),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.onSurface,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          if (ready && !trash && isFav)
            const Positioned(
              top: 8,
              left: 8,
              child: CircleAvatar(
                radius: 12,
                backgroundColor: Color(0xcc0b0e14),
                child: Icon(Icons.star_rounded, color: warn, size: 14),
              ),
            ),
        ],
      ),
    );

    final info = Row(
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item['name'],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                ready
                    ? '$date  ·  ${item['width'] ?? 0}×${item['height'] ?? 0}  ·  ${((item['bytes'] ?? 0) / 1048576).toStringAsFixed(1)} MB'
                    : 'Recovery needed',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ready
                      ? Theme.of(context).colorScheme.onSurfaceVariant
                      : Theme.of(context).colorScheme.legible(warn),
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        if (!isCompact && !grid && ready && !trash)
          IconButton(
            tooltip: isFav ? 'Remove favorite' : 'Favorite',
            onPressed: () => actions.star(id, !isFav),
            icon: Icon(
              isFav ? Icons.star_rounded : Icons.star_border_rounded,
              color: isFav
                  ? Theme.of(context).colorScheme.legible(warn)
                  : Theme.of(context).colorScheme.onSurfaceVariant,
              size: 19,
            ),
          ),
        PopupMenuButton<Object>(
          tooltip: 'More actions',
          icon: Icon(
            Icons.more_horiz_rounded,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          onSelected: dispatch,
          itemBuilder: (_) => [
            for (final e in options.entries)
              PopupMenuItem(value: e.key, child: Text(e.value)),
          ],
        ),
      ],
    );

    return GestureDetector(
      onSecondaryTapDown: (details) async {
        final point = details.globalPosition;
        final selection = await showMenu<Object>(
          context: context,
          position: RelativeRect.fromSize(
            point & Size.zero,
            MediaQuery.sizeOf(context),
          ),
          items: [
            for (final e in options.entries)
              PopupMenuItem(value: e.key, child: Text(e.value)),
          ],
        );
        if (selection != null && mounted) dispatch(selection);
      },
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: cardRadius,
          side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: InkWell(
          borderRadius: cardRadius,
          hoverColor: Theme.of(context).colorScheme.surfaceContainerHigh
              .withValues(alpha: 0.6),
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: grid
                ? Column(
                    children: [
                      Expanded(child: thumbnail),
                      const SizedBox(height: 10),
                      info,
                    ],
                  )
                : Row(
                    children: [
                      SizedBox(width: isCompact ? 116 : 148, child: thumbnail),
                      const SizedBox(width: 14),
                      Expanded(child: info),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _emptyState(BuildContext context) {
    final isTrash = page == trashPage;
    final isFavorites = filter == RecordingFilter.favorites;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: ModernCard(
          color: Theme.of(context).colorScheme.surface,
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ExcludeSemantics(child: BrandMark(size: 56)),
              const SizedBox(height: 20),
              Text(
                query.isNotEmpty
                    ? 'No matching recordings'
                    : isTrash
                    ? 'Trash is empty'
                    : isFavorites
                    ? 'No favorites yet'
                    : 'Ready to record?',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                query.isNotEmpty
                    ? 'Try a different keyword or clear the search filter.'
                    : isFavorites
                    ? 'Use a recording’s menu to add it to Favorites.'
                    : isTrash
                    ? 'Deleted projects stay here until you permanently remove them.'
                    : 'Capture your screen, webcam, and microphone — or import an existing video.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              if (!isTrash && !isFavorites && query.isEmpty) ...[
                const SizedBox(height: 24),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    _primaryRecordButton(label: 'Start Recording'),
                    _newProjectButton(label: 'New Project'),
                    if (_canBeWebcam) _webcamButton(),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// One height for everything in the row above the recordings.
  static const _toolbarHeight = 40.0;

  Widget _toolbarButton(String tip, IconData icon, VoidCallback? onPressed) =>
      IconButton.outlined(
        tooltip: tip,
        onPressed: onPressed,
        style: IconButton.styleFrom(
          fixedSize: const Size.square(_toolbarHeight),
          minimumSize: const Size.square(_toolbarHeight),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
          side: BorderSide(color: Theme.of(context).colorScheme.outline),
          shape: RoundedRectangleBorder(borderRadius: radius),
        ),
        icon: Icon(icon, size: 19),
      );

  Widget _sortMenu() {
    final colors = Theme.of(context).colorScheme;
    const width = 160.0;
    return PopupMenuButton<String>(
      key: const ValueKey('sort-recordings'),
      tooltip: 'Sort recordings',
      initialValue: sort,
      position: PopupMenuPosition.under,
      offset: const Offset(0, 4),
      constraints: const BoxConstraints.tightFor(width: width),
      borderRadius: radius,
      onSelected: (value) => setState(() => sort = value),
      itemBuilder: (_) => [
        for (final s in ['Last modified', 'Newest', 'Oldest', 'Name'])
          PopupMenuItem(
            value: s,
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Expanded(child: Text(s, overflow: TextOverflow.ellipsis)),
                if (s == sort)
                  const Icon(Icons.check_rounded, size: 17, color: accent),
              ],
            ),
          ),
      ],
      child: Container(
        width: width,
        padding: const EdgeInsets.only(left: 14, right: 8),
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          borderRadius: radius,
          border: Border.all(color: colors.outline),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                sort,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colors.onSurface,
                ),
              ),
            ),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 19,
              color: colors.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  Widget library(WorkspaceState model, {bool compact = false}) {
    final entries = _visible(model, filter)
        .where(
          (p) =>
              (p['name'] as String).toLowerCase().contains(query.toLowerCase()),
        )
        .toList();
    entries.sort(
      (a, b) => switch (sort) {
        'Name' =>
          a['name'].toLowerCase().compareTo(b['name'].toLowerCase()) as int,
        'Oldest' => a['created'].compareTo(b['created']) as int,
        'Newest' => b['created'].compareTo(a['created']) as int,
        _ => b['modified'].compareTo(a['modified']) as int,
      },
    );

    return Column(
      children: [
        if (compact) ...[
          TextField(
            onChanged: (value) => setState(() => query = value),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded, size: 19),
              hintText: 'Search recordings…',
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: page == allPage
                    ? _filters(model)
                    : const SizedBox.shrink(),
              ),
              IconButton(
                tooltip: grid ? 'List view' : 'Grid view',
                onPressed: () => setState(() => grid = !grid),
                icon: Icon(
                  grid ? Icons.view_list_rounded : Icons.grid_view_rounded,
                  size: 19,
                ),
              ),
            ],
          ),
        ] else
          SizedBox(
            height: _toolbarHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (value) => setState(() => query = value),
                    textAlignVertical: TextAlignVertical.center,
                    decoration: const InputDecoration(
                      constraints: BoxConstraints.tightFor(
                        height: _toolbarHeight,
                      ),
                      contentPadding: EdgeInsets.only(right: 14),
                      prefixIcon: Icon(Icons.search_rounded, size: 19),
                      prefixIconConstraints: BoxConstraints.tightFor(
                        width: 42,
                        height: _toolbarHeight,
                      ),
                      hintText: 'Search recordings…',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _sortMenu(),
                const SizedBox(width: 8),
                _toolbarButton(
                  grid ? 'List view' : 'Grid view',
                  grid ? Icons.view_list_rounded : Icons.grid_view_rounded,
                  () => setState(() => grid = !grid),
                ),
                const SizedBox(width: 8),
                _toolbarButton(
                  'Refresh library',
                  Icons.refresh_rounded,
                  actions.reload,
                ),
              ],
            ),
          ),
        if (!compact && page == allPage) ...[
          const SizedBox(height: 12),
          Align(alignment: Alignment.centerLeft, child: _filters(model)),
        ],
        SizedBox(height: compact ? 14 : 20),
        Expanded(
          child: entries.isEmpty
              ? _emptyState(context)
              : grid
              ? GridView.builder(
                  padding: EdgeInsets.only(bottom: compact ? 88 : 16),
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: compact ? 420 : 380,
                    mainAxisExtent: compact ? 256 : 244,
                    mainAxisSpacing: compact ? 12 : 16,
                    crossAxisSpacing: compact ? 12 : 16,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (_, i) => card(entries[i], isCompact: compact),
                )
              : ListView.separated(
                  padding: EdgeInsets.only(bottom: compact ? 88 : 16),
                  itemCount: entries.length,
                  itemBuilder: (_, i) => SizedBox(
                    height: compact ? 92 : 104,
                    child: card(entries[i], isCompact: compact),
                  ),
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final model = ref.watch(workspaceProvider);
    final metrics = ResponsiveMetrics.of(context);
    final isCompact = metrics.isCompact;
    final showRail = !isCompact && metrics.size.width < 960;

    // The webcam button takes the room the labels need on most tablets.
    final tight = _canBeWebcam && metrics.size.width < 1040;
    void importMovie() => run(() async {
      final id = await actions.api.importMovie();
      if (id != null && mounted) await edit(id);
    });

    // Without a connection there is nothing to show. The page stays while it is open, so that it can
    // say why the connection ended.
    final connected =
        ref.read(platformBundleProvider).capabilities.supportsYouTube &&
        ref.watch(youTubeConnectedProvider);
    final pages = [
      allPage,
      trashPage,
      if (connected || page == youTubePage) youTubePage,
      settingsPage,
    ];

    final bodyContent = busy || model.loading
        ? const Center(child: CircularProgressIndicator())
        : page == settingsPage
        ? const SettingsScreen()
        : page == youTubePage
        ? YouTubeScreen(
            projects: {
              for (final project in model.projects)
                if (project['trash'] != true) project['id'] as String,
            },
            onEdit: (id) => unawaited(run(() => edit(id))),
          )
        : KeyedSubtree(
            key: ValueKey(page),
            child: library(model, compact: isCompact),
          );

    if (isCompact) {
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 16,
          title: const BrandMark(size: 30),
          actions: [
            if (_canBeWebcam)
              IconButton(
                tooltip: 'Use as webcam',
                onPressed: busy ? null : _useAsWebcam,
                icon: const Icon(Icons.phonelink_rounded),
              ),
            PopupMenuButton<String>(
              tooltip: 'More actions',
              enabled: !busy,
              icon: const Icon(Icons.add_box_outlined),
              onSelected: (choice) {
                if (choice == 'project') {
                  newProject();
                } else if (choice == 'import') {
                  run(() async {
                    final id = await actions.api.importMovie();
                    if (id != null && mounted) await edit(id);
                  });
                }
              },
              itemBuilder: (_) {
                final caps =
                    ref.read(platformCapabilitiesProvider).asData?.value ??
                    ref.read(platformBundleProvider).capabilities;
                return [
                  PopupMenuItem(
                    value: 'project',
                    child: Row(
                      children: [
                        Icon(
                          Icons.create_new_folder_outlined,
                          size: 18,
                          color: caps.supportsMultiClipProjects
                              ? Theme.of(context).colorScheme.onSurface
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'New Project',
                          style: TextStyle(
                            color: caps.supportsMultiClipProjects
                                ? Theme.of(context).colorScheme.onSurface
                                : Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'import',
                    child: Row(
                      children: [
                        Icon(Icons.file_upload_outlined, size: 18),
                        SizedBox(width: 10),
                        Text('Import video'),
                      ],
                    ),
                  ),
                ];
              },
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            child: Column(
              children: [
                if (model.error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: ModernCard(
                      padding: const EdgeInsets.all(12),
                      borderColor: warn.withValues(alpha: 0.4),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline,
                            color: Theme.of(context).colorScheme.legible(warn),
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              model.error!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(context).colorScheme
                                    .legible(warn),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Expanded(child: bodyContent),
              ],
            ),
          ),
        ),
        floatingActionButton: otherPage
            ? null
            : FloatingActionButton.extended(
                elevation: 2,
                backgroundColor: accent,
                foregroundColor: Colors.white,
                onPressed: busy || model.loading ? null : record,
                icon: const Icon(Icons.fiber_manual_record, size: 14),
                label: const Text(
                  'Record',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border(
              top: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
          child: NavigationBar(
            selectedIndex: pages.indexOf(page),
            onDestinationSelected: (i) => go(pages[i]),
            destinations: [
              for (final i in pages)
                NavigationDestination(
                  icon: _mark(i),
                  label: i == allPage ? 'Library' : sections[i],
                ),
            ],
          ),
        ),
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true): record,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: Row(
              children: [
                if (showRail)
                  Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface,
                      border: Border(
                        right: BorderSide(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                    ),
                    child: NavigationRail(
                      selectedIndex: pages.indexOf(page),
                      onDestinationSelected: (i) => go(pages[i]),
                      leading: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: BrandMark(size: 34),
                      ),
                      labelType: NavigationRailLabelType.none,
                      destinations: [
                        for (final i in pages)
                          NavigationRailDestination(
                            icon: Tooltip(
                              message: sections[i],
                              child: _mark(i),
                            ),
                            label: Text(sections[i]),
                          ),
                      ],
                    ),
                  )
                else
                  Container(
                    width: 224,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface,
                      border: Border(
                        right: BorderSide(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                    ),
                    padding: const EdgeInsets.fromLTRB(14, 20, 14, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(left: 8, bottom: 24),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: BrandMark(size: 32),
                          ),
                        ),
                        for (final i in pages) ...[
                          if (i == settingsPage)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Divider(),
                            ),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Material(
                              color: i == page
                                  ? Theme.of(context)
                                        .colorScheme
                                        .secondaryContainer
                                  : Colors.transparent,
                              borderRadius: radius,
                              child: InkWell(
                                borderRadius: radius,
                                onTap: () => go(i),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    children: [
                                      _mark(
                                        i,
                                        size: 19,
                                        color: i == page
                                            ? accent
                                            : Theme.of(context)
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          sections[i],
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: i == page
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                            color: i == page
                                                ? Theme.of(context)
                                                      .colorScheme
                                                      .onSurface
                                                : Theme.of(context)
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.all(metrics.pagePadding),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    sections[page],
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineSmall,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    page == settingsPage
                                        ? 'Defaults, layouts, storage and AI assistants'
                                        : page == youTubePage
                                        ? 'Your channel, scheduled videos and latest uploads'
                                        : page == trashPage
                                        ? 'Restore or permanently delete projects'
                                        : '${model.projects.where((p) => p['trash'] != true).length} ${model.projects.where((p) => p['trash'] != true).length == 1 ? "recording" : "recordings"} in your local library',
                                    style: TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!otherPage) ...[
                              if (tight)
                                _toolbarButton(
                                  'Import',
                                  Icons.file_upload_outlined,
                                  busy ? null : importMovie,
                                )
                              else
                                OutlinedButton.icon(
                                  onPressed: busy ? null : importMovie,
                                  icon: const Icon(
                                    Icons.file_upload_outlined,
                                    size: 18,
                                  ),
                                  label: const Text('Import'),
                                ),
                              const SizedBox(width: 8),
                              if (_canBeWebcam) ...[
                                if (tight)
                                  _toolbarButton(
                                    'Use as webcam',
                                    Icons.phonelink_rounded,
                                    busy ? null : _useAsWebcam,
                                  )
                                else
                                  _webcamButton(),
                                const SizedBox(width: 8),
                              ],
                              _newProjectButton(
                                iconOnly: tight && metrics.size.width < 720,
                              ),
                              const SizedBox(width: 10),
                              _primaryRecordButton(),
                            ],
                          ],
                        ),
                        const SizedBox(height: 22),
                        if (model.error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: ModernCard(
                              padding: const EdgeInsets.all(12),
                              borderColor: warn.withValues(alpha: 0.45),
                              child: SelectableText(
                                model.error!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme
                                      .legible(warn),
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                        if ((model.storage['offline'] as List?)?.isNotEmpty ==
                            true)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 12),
                            child: StatusPill(
                              label: 'A library folder is offline',
                              color: warn,
                              icon: Icons.folder_off_outlined,
                            ),
                          ),
                        Expanded(child: bodyContent),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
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
