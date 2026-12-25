import '../mcp/integration.dart';
import '../mcp/settings.dart';

import 'dart:convert';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../generated/recorder.g.dart';
import '../editor/edit_model.dart';
import '../editor/editor_screen.dart';
import '../studio/studio_screen.dart';
import 'workspace.dart';
import 'settings.dart';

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
    Icons.video_library_outlined,
    Icons.schedule,
    Icons.dashboard_outlined,
    Icons.delete_outline,
    Icons.settings_outlined,
    Icons.star_border,
    Icons.hub_outlined,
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
          title: const Text('Permanently delete recording?'),
          content: Text(
            '“$title” and its managed media will be deleted. This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Delete permanently'),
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

  Widget card(Json item) {
    final trash = item['trash'] as bool;
    final ready = item['status'] == 'ready';
    final modified = DateTime.fromMillisecondsSinceEpoch(
      (item['modified'] * 1000).round(),
    );
    final date = MaterialLocalizations.of(context).formatMediumDate(modified);
    final id = item['id'] as String;
    final options = <Object, String>{
      if (!trash && ready) ...{
        'open': 'Open',
        'favorite': workspace.favorite(id)
            ? 'Remove from Favorites'
            : 'Add to Favorites',
        'export': 'Export…',
        'info': 'Project Properties',
      },
      if (!trash && ready) ...{
        LibraryAction.rename: 'Rename',
        LibraryAction.duplicate: 'Duplicate',
      },
      if (!ready) LibraryAction.recover: 'Recover project',
      LibraryAction.reveal: 'Reveal in Finder',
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
        workspace.star(id, !workspace.favorite(id));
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
            '${item["width"]} × ${item["height"]}   ·   ${timestamp(item["duration"], precise: true)}\n${item["flat"] ? "Flattened" : "Layered"}   ·   ${item["bytes"]} bytes\nModified  $modified',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    }

    final thumbnail = ClipRRect(
      borderRadius: radius,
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
            const Center(
              child: Icon(
                Icons.warning_amber_rounded,
                color: Colors.orangeAccent,
              ),
            ),
          Positioned(
            bottom: 6,
            right: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                timestamp(item['duration']),
                style: const TextStyle(fontSize: 11),
              ),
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
                  fontSize: 15,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                ready
                    ? '$date  ·  ${item['width'] ?? 0}×${item['height'] ?? 0}  ·  ${((item['bytes'] ?? 0) / 1048576).toStringAsFixed(1)} MB'
                    : 'Recovery needed · ${item['status']}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ready ? muted : Colors.orangeAccent,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        if (ready && !trash)
          tool(
            'Favorite',
            workspace.favorite(id) ? Icons.star : Icons.star_border,
            () => workspace.star(id, !workspace.favorite(id)),
            color: workspace.favorite(id) ? warn : muted,
          ),
        PopupMenuButton<Object>(
          tooltip: 'Recording actions',
          icon: const Icon(Icons.more_horiz),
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
        color: panel,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: open,
          onDoubleTap: open,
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
                      SizedBox(width: 130, child: thumbnail),
                      const SizedBox(width: 16),
                      Expanded(child: info),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget library(Workspace model) {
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
        Row(
          children: [
            Expanded(
              child: TextField(
                onChanged: (value) => setState(() => query = value),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search, size: 19),
                  hintText: 'Search recordings',
                ),
              ),
            ),
            const SizedBox(width: 22),
            SizedBox(
              width: 140,
              child: choices(sort, {
                for (final s in ['Last modified', 'Newest', 'Oldest', 'Name'])
                  s: s,
              }, (v) => setState(() => sort = v)),
            ),
            TextButton.icon(
              onPressed: entries.isEmpty || page == 3
                  ? null
                  : () => run(() => edit(entries.first['id'])),
              icon: const Icon(Icons.folder_open, size: 16),
              label: const Text('Open Project'),
            ),
            tool(
              grid ? 'List view' : 'Grid view',
              grid ? Icons.view_list_outlined : Icons.grid_view,
              () => setState(() => grid = !grid),
            ),
            tool('Refresh library', Icons.refresh, model.reload),
          ],
        ),
        const SizedBox(height: 22),
        Expanded(
          child: entries.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        page == 3
                            ? Icons.delete_outline
                            : Icons.video_library_outlined,
                        size: 48,
                        color: muted,
                      ),
                      const SizedBox(height: 18),
                      Text(
                        query.isNotEmpty
                            ? 'No matching recordings'
                            : page == 3
                            ? 'Trash is empty'
                            : 'Your recordings will appear here',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      if (page != 3 && query.isEmpty) ...[
                        const SizedBox(height: 8),
                        const Text(
                          'Start a recording or import a local MOV or MP4.',
                          style: TextStyle(color: muted),
                        ),
                      ],
                    ],
                  ),
                )
              : grid
              ? GridView.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 380,
                    mainAxisExtent: 236,
                    mainAxisSpacing: 18,
                    crossAxisSpacing: 18,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (_, i) => card(entries[i]),
                )
              : ListView.separated(
                  itemCount: entries.length,
                  itemBuilder: (_, i) =>
                      SizedBox(height: 96, child: card(entries[i])),
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final model = ref.watch(workspaceProvider);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true): record,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Row(
            children: [
              Container(
                width: 195,
                decoration: const BoxDecoration(color: panel),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 16,
                ),
                child: Column(
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(left: 12, bottom: 18),
                      child: Row(
                        children: [
                          Icon(
                            Icons.filter_center_focus,
                            color: accent,
                            size: 26,
                          ),
                          SizedBox(width: 10),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'FrameCast',
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    for (var i = 0; i < sections.length; i++) ...[
                      if (i == 4) const Divider(),
                      Material(
                        color: panel,
                        child: ListTile(
                          selected: i == page,
                          selectedTileColor: accent.withValues(alpha: .12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                          ),
                          leading: Icon(icons[i], size: 20),
                          title: Text(
                            sections[i],
                            style: const TextStyle(fontSize: 14),
                          ),
                          onTap: () => setState(() {
                            page = i;
                            query = '';
                            sort = 'Last modified';
                          }),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(26),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              sections[page],
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                          ),
                          TextButton.icon(
                            onPressed: busy
                                ? null
                                : () => run(() async {
                                    final id = await model.api.importMovie();
                                    if (id != null && mounted) await edit(id);
                                  }),
                            icon: const Icon(Icons.file_upload_outlined),
                            label: const Text('Import'),
                          ),
                          const SizedBox(width: 12),
                          FilledButton.icon(
                            onPressed: busy || model.loading ? null : record,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('New Recording'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      if (model.error != null)
                        SelectableText(
                          model.error!,
                          style: const TextStyle(color: Colors.orangeAccent),
                        ),
                      if ((model.storage['offline'] as List?)?.isNotEmpty ==
                          true)
                        const Text(
                          'A library is offline. Reconnect it or choose a folder in Settings.',
                        ),
                      Expanded(
                        child: busy || model.loading
                            ? const Center(child: CircularProgressIndicator())
                            : page == 2
                            ? const PresetsScreen()
                            : page == 6
                            ? const SingleChildScrollView(child: McpSettings())
                            : page == 4
                            ? const SettingsScreen()
                            : KeyedSubtree(
                                key: ValueKey(page),
                                child: library(model),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
