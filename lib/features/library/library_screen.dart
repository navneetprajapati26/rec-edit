import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/platform_selection.dart';
import '../../core/platform/responsive.dart';
import '../../generated/recorder.g.dart';
import '../editor/edit_model.dart';
import '../editor/editor_screen.dart';
import '../mcp/integration.dart';
import '../mcp/settings.dart';
import '../studio/studio_screen.dart';
import 'settings.dart';
import 'workspace.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});
  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  late final integration = ref.read(integrationProvider);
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
  static const sections = [
    'All Recordings',
    'Recent',
    'Layout Presets',
    'Trash',
    'Settings',
    'Favorites',
    'MCP Integration',
  ];
  static const icons = [
    Icons.video_library_rounded,
    Icons.schedule_rounded,
    Icons.dashboard_rounded,
    Icons.delete_outline_rounded,
    Icons.settings_rounded,
    Icons.star_rounded,
    Icons.hub_rounded,
  ];
  Workspace get workspace => ref.read(workspaceProvider);

  Future<void> run(Future<void> Function() work) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await work();
    } catch (e) {
      if (mounted) message(context, e);
    } finally {
      if (mounted) {
        await workspace.reload();
        if (mounted) setState(() => busy = false);
      }
    }
  }

  Future<void> edit(
    String id, {
    bool export = false,
    Completer<void>? opened,
  }) async {
    final api = workspace.api;
    final data = jsonDecode(await api.openProject(id)) as Json;
    if (!mounted) {
      await api.closeProject();
      opened?.completeError(const FormatException('Library closed'));
      return;
    }
    final closed = Navigator.push(
      context,
      MaterialPageRoute<String>(
        builder: (_) => EditorScreen({...data, 'export': export}),
      ),
    );
    if (opened != null) {
      await WidgetsBinding.instance.endOfFrame;
      opened.complete();
    }
    final next = await closed;
    if (!mounted || next == null) return;
    if (next == '@record') {
      await recordFlow();
    } else {
      await edit(next);
    }
  }

  void record() => run(recordFlow);
  Future<void> recordFlow() async {
    final id = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const StudioScreen()),
    );
    if (id != null && mounted) await edit(id);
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
        await workspace.api.manage(item['id'], action, name);
      });
    }
  }

  Widget _primaryRecordButton({String label = 'New Recording'}) {
    return Container(
      decoration: const BoxDecoration(
        color: accent,
        borderRadius: radius,
      ),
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
                const Icon(Icons.fiber_manual_record, color: Colors.white, size: 14),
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
        workspace.star(id, !isFav);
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

    final thumbnail = ClipRRect(
      borderRadius: const BorderRadius.all(Radius.circular(12)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (ready)
            Thumbnail(
              workspace.api,
              id,
              key: ValueKey('$id-${item['modified']}'),
            )
          else
            const ColoredBox(
              color: elevated,
              child: Center(
                child: Icon(Icons.warning_amber_rounded, color: warn, size: 32),
              ),
            ),
          Positioned(
            bottom: 8,
            right: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: appBackground.withValues(alpha: 0.85),
                borderRadius: pillRadius,
                border: Border.all(color: Colors.white12),
              ),
              child: Text(
                timestamp(item['duration']),
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: textPrimary,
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
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: textPrimary,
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
                  color: ready ? muted : warn,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        if (!isCompact && !grid && ready && !trash)
          IconButton(
            tooltip: isFav ? 'Remove favorite' : 'Favorite',
            onPressed: () => workspace.star(id, !isFav),
            icon: Icon(
              isFav ? Icons.star_rounded : Icons.star_border_rounded,
              color: isFav ? warn : muted,
              size: 19,
            ),
          ),
        PopupMenuButton<Object>(
          tooltip: 'More actions',
          icon: const Icon(Icons.more_horiz_rounded, color: muted),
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
        color: secondary,
        shape: RoundedRectangleBorder(
          borderRadius: cardRadius,
          side: const BorderSide(color: line),
        ),
        child: InkWell(
          borderRadius: cardRadius,
          hoverColor: elevated.withValues(alpha: 0.6),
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
                      SizedBox(
                        width: isCompact ? 116 : 148,
                        child: thumbnail,
                      ),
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
    final isTrash = page == 3;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: ModernCard(
          color: panel,
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: accentSoft,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(
                  isTrash
                      ? Icons.delete_outline_rounded
                      : Icons.videocam_rounded,
                  size: 30,
                  color: isTrash ? muted : accent,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                query.isNotEmpty
                    ? 'No matching recordings'
                    : isTrash
                    ? 'Trash is empty'
                    : 'Ready to record?',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                query.isNotEmpty
                    ? 'Try a different keyword or clear the search filter.'
                    : isTrash
                    ? 'Deleted projects stay here until you permanently remove them.'
                    : 'Capture your screen, webcam, and microphone — or import an existing video.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: muted, fontSize: 13, height: 1.4),
              ),
              if (!isTrash && query.isEmpty) ...[
                const SizedBox(height: 24),
                _primaryRecordButton(label: 'Start Recording'),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget library(Workspace model, {bool compact = false}) {
    final entries = model.projects
        .where(
          (p) =>
              p['trash'] == (page == 3) &&
              (page != 5 || model.favorite(p['id'])) &&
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
    if (page == 1 && entries.length > 12) {
      entries.removeRange(12, entries.length);
    }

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
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final chip in const [
                  (0, 'All'),
                  (1, 'Recent'),
                  (5, 'Favorites'),
                  (3, 'Trash'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(chip.$2),
                      selected: page == chip.$1,
                      onSelected: (_) => setState(() => page = chip.$1),
                    ),
                  ),
                const SizedBox(width: 4),
                ActionChip(
                  avatar: Icon(
                    grid ? Icons.view_list_rounded : Icons.grid_view_rounded,
                    size: 16,
                  ),
                  label: Text(grid ? 'List' : 'Grid'),
                  onPressed: () => setState(() => grid = !grid),
                ),
              ],
            ),
          ),
        ] else
          Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (value) => setState(() => query = value),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded, size: 19),
                    hintText: 'Search recordings…',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 152,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: secondary,
                  borderRadius: radius,
                  border: Border.all(color: line),
                ),
                child: choices(sort, {
                  for (final s in ['Last modified', 'Newest', 'Oldest', 'Name'])
                    s: s,
                }, (v) => setState(() => sort = v)),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: grid ? 'List view' : 'Grid view',
                onPressed: () => setState(() => grid = !grid),
                icon: Icon(
                  grid ? Icons.view_list_rounded : Icons.grid_view_rounded,
                  size: 19,
                ),
              ),
              const SizedBox(width: 6),
              IconButton.outlined(
                tooltip: 'Refresh library',
                onPressed: model.reload,
                icon: const Icon(Icons.refresh_rounded, size: 19),
              ),
            ],
          ),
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

    final bodyContent = busy || model.loading
        ? const Center(child: CircularProgressIndicator())
        : page == 2
        ? const PresetsScreen()
        : page == 6
        ? const SingleChildScrollView(child: McpSettings())
        : page == 4
        ? const SettingsScreen()
        : KeyedSubtree(
            key: ValueKey(page),
            child: library(model, compact: isCompact),
          );

    if (isCompact) {
      const mobileDestinations = [0, 2, 6, 4];
      const mobileLabels = ['Library', 'Presets', 'MCP', 'Settings'];
      final selectedIndex = mobileDestinations.indexOf(page);
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 16,
          title: Row(
            children: const [
              BrandMark(size: 30),
              SizedBox(width: 10),
              Text(
                'FrameCast',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Import video',
              onPressed: busy
                  ? null
                  : () => run(() async {
                      final id = await model.api.importMovie();
                      if (id != null && mounted) await edit(id);
                    }),
              icon: const Icon(Icons.file_upload_outlined),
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
                          const Icon(Icons.info_outline, color: warn, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              model.error!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, color: warn),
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
        floatingActionButton: FloatingActionButton.extended(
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
          decoration: const BoxDecoration(
            color: panel,
            border: Border(top: BorderSide(color: line)),
          ),
          child: NavigationBar(
            selectedIndex: selectedIndex >= 0 ? selectedIndex : 0,
            onDestinationSelected: (i) => setState(() {
              page = mobileDestinations[i];
              query = '';
              sort = 'Last modified';
            }),
            destinations: [
              for (var i = 0; i < mobileDestinations.length; i++)
                NavigationDestination(
                  icon: Icon(icons[mobileDestinations[i]]),
                  label: mobileLabels[i],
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
                  decoration: const BoxDecoration(
                    color: panel,
                    border: Border(right: BorderSide(color: line)),
                  ),
                  child: NavigationRail(
                    selectedIndex: page,
                    onDestinationSelected: (i) => setState(() {
                      page = i;
                      query = '';
                      sort = 'Last modified';
                    }),
                    leading: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: BrandMark(size: 34),
                    ),
                    labelType: NavigationRailLabelType.none,
                    destinations: [
                      for (var i = 0; i < sections.length; i++)
                        NavigationRailDestination(
                          icon: Tooltip(
                            message: sections[i],
                            child: Icon(icons[i]),
                          ),
                          label: Text(sections[i]),
                        ),
                    ],
                  ),
                )
              else
                Container(
                  width: 224,
                  decoration: const BoxDecoration(
                    color: panel,
                    border: Border(right: BorderSide(color: line)),
                  ),
                  padding: const EdgeInsets.fromLTRB(14, 20, 14, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(left: 8, bottom: 24),
                        child: Row(
                          children: [
                            BrandMark(size: 32),
                            SizedBox(width: 12),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'FrameCast',
                                  style: TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      for (var i = 0; i < sections.length; i++) ...[
                        if (i == 4)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Divider(),
                          ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Material(
                            color: i == page ? accentSoft : Colors.transparent,
                            borderRadius: radius,
                            child: InkWell(
                              borderRadius: radius,
                              onTap: () => setState(() {
                                page = i;
                                query = '';
                                sort = 'Last modified';
                              }),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      icons[i],
                                      size: 19,
                                      color: i == page ? accent : muted,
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
                                              ? textPrimary
                                              : muted,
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
                                  style: Theme.of(
                                    context,
                                  ).textTheme.headlineSmall,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  page == 4
                                      ? 'Defaults, storage, capabilities & shortcuts'
                                      : page == 6
                                      ? 'Connect AI assistants locally & securely'
                                      : '${model.projects.where((p) => p['trash'] != true).length} ${model.projects.where((p) => p['trash'] != true).length == 1 ? "recording" : "recordings"} in your local library',
                                  style: const TextStyle(
                                    color: muted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: busy
                                ? null
                                : () => run(() async {
                                    final id = await model.api.importMovie();
                                    if (id != null && mounted) await edit(id);
                                  }),
                            icon: const Icon(
                              Icons.file_upload_outlined,
                              size: 18,
                            ),
                            label: const Text('Import'),
                          ),
                          const SizedBox(width: 12),
                          _primaryRecordButton(),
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
                              style: const TextStyle(color: warn, fontSize: 12),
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
