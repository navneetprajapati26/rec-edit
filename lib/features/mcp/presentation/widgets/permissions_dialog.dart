import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/desktop.dart';
import '../../application/integration.dart';
import '../../application/permissions.dart';
import '../../domain/tools.dart';

Future<void> showMcpPermissionsDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => Dialog(
    clipBehavior: Clip.antiAlias,
    insetPadding: EdgeInsets.all(
      MediaQuery.sizeOf(context).width < 600 ? 12 : 32,
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 660, maxHeight: 740),
      child: const McpPermissionsPanel(),
    ),
  ),
);

/// "4 allowed · 17 ask · 2 off", without the empty parts.
String accessSummary(McpState m, Iterable<int> among) {
  int count(McpAccess a) => among.where((i) => m.accessOf(i) == a).length;
  return [
    for (final (access, label) in [
      (McpAccess.allow, 'allowed'),
      (McpAccess.ask, 'ask'),
      (McpAccess.off, 'off'),
    ])
      if (count(access) > 0) '${count(access)} $label',
  ].join(' · ');
}

final _all = [for (final (i, _) in rights.indexed) i];

Color _color(ColorScheme scheme, McpAccess access) => switch (access) {
  McpAccess.allow => success,
  McpAccess.ask => warn,
  McpAccess.off => scheme.onSurfaceVariant,
};

class McpPermissionsPanel extends ConsumerStatefulWidget {
  const McpPermissionsPanel({super.key});
  @override
  ConsumerState<McpPermissionsPanel> createState() =>
      _McpPermissionsPanelState();
}

class _McpPermissionsPanelState extends ConsumerState<McpPermissionsPanel> {
  final _search = TextEditingController();
  final _openGroups = <String>{};
  final _openTools = <int>{};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle<T>(Set<T> open, T item) =>
      setState(() => open.remove(item) || open.add(item));

  @override
  Widget build(BuildContext context) {
    final notifier = ref.read(mcpProvider.notifier);
    final m = ref.watch(mcpProvider);
    final scheme = Theme.of(context).colorScheme;
    final small = TextStyle(
      fontSize: 12,
      height: 1.4,
      color: scheme.onSurfaceVariant,
    );
    final query = _search.text.trim().toLowerCase();
    bool named(int right) =>
        rights[right].toLowerCase().contains(query) ||
        permissionHints[right].toLowerCase().contains(query);
    List<String> found(int right) => [
      for (final tool in toolsByRight[right]!)
        if (tool.contains(query.replaceAll(' ', '_'))) tool,
    ];

    final groups = <Widget>[
      for (final group in permissionGroups)
        if ([
              for (final right in group.rights)
                if (query.isEmpty || named(right) || found(right).isNotEmpty)
                  right,
            ]
            case final shown when shown.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _GroupCard(
              group: group,
              summary: accessSummary(m, group.rights),
              open: query.isNotEmpty || _openGroups.contains(group.title),
              // While searching, a group shows only some of its permissions, so
              // changing all of them at once would be a surprise.
              onToggle: query.isNotEmpty
                  ? null
                  : () => _toggle(_openGroups, group.title),
              control: query.isNotEmpty
                  ? null
                  : _AccessControl(
                      label: group.title,
                      rights: group.rights,
                      state: m,
                      notifier: notifier,
                    ),
              children: [
                for (final right in shown)
                  _PermissionRow(
                    right: right,
                    state: m,
                    notifier: notifier,
                    tools: found(right).isEmpty
                        ? toolsByRight[right]!
                        : found(right),
                    open:
                        _openTools.contains(right) ||
                        query.isNotEmpty && found(right).isNotEmpty,
                    onToggle: () => _toggle(_openTools, right),
                  ),
              ],
            ),
          ),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'MCP permissions',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${rights.length} permissions control all ${descriptions.length} tools',
                      style: small,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ControlRow(
                control: _AccessControl(
                  label: 'All permissions',
                  rights: _all,
                  state: m,
                  notifier: notifier,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'All permissions',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(accessSummary(m, _all), style: small),
                    Text(
                      m.neverAsks
                          ? 'Edits apply and recordings start without asking.'
                          : 'Allow also applies edits and starts recordings without asking.',
                      style: small,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              _AccessBar(m),
              const SizedBox(height: 14),
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Search permissions and tools',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close_rounded, size: 16),
                          onPressed: () => setState(_search.clear),
                        ),
                ),
              ),
            ],
          ),
        ),
        const Divider(),
        Flexible(
          child: ColoredBox(
            color: scheme.surfaceContainerLowest,
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
              children: groups.isEmpty
                  ? [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Text(
                          'Nothing matches “${_search.text.trim()}”.',
                          textAlign: TextAlign.center,
                          style: small,
                        ),
                      ),
                    ]
                  : groups,
            ),
          ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  m.neverAsks
                      ? 'RECedit will not ask.'
                      : m.automatic
                      ? 'Auto-apply is on: allowed edits apply without asking.'
                      : 'RECedit still asks before it applies an edit or starts recording.',
                  style: small,
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: m.defaultPermissions ? null : notifier.resetPermissions,
                child: const Text('Reset to default'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The share of permissions that are allowed, ask first, and are off.
class _AccessBar extends StatelessWidget {
  const _AccessBar(this.state);
  final McpState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    int count(McpAccess a) =>
        _all.where((i) => state.accessOf(i) == a).length;
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: pillRadius,
        child: SizedBox(
          height: 4,
          child: LayoutBuilder(
            builder: (context, box) => Row(
              children: [
                for (final access in [McpAccess.allow, McpAccess.ask])
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut,
                    width: box.maxWidth * count(access) / rights.length,
                    color: _color(scheme, access),
                  ),
                Expanded(child: ColoredBox(color: scheme.outlineVariant)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Puts [control] beside [child], or below it on a narrow screen.
class _ControlRow extends StatelessWidget {
  const _ControlRow({required this.child, this.control, this.trailing});
  final Widget child;
  final Widget? control, trailing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final below = box.maxWidth < 420;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: child),
              if (control != null && !below) ...[
                const SizedBox(width: 12),
                control!,
              ],
              ?trailing,
            ],
          ),
          if (control != null && below) ...[
            const SizedBox(height: 8),
            control!,
          ],
        ],
      );
    },
  );
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.group,
    required this.summary,
    required this.open,
    required this.onToggle,
    required this.control,
    required this.children,
  });
  final PermissionGroup group;
  final String summary;
  final bool open;
  final VoidCallback? onToggle;
  final Widget? control;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: cardRadius,
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            expanded: open,
            child: InkWell(
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                child: _ControlRow(
                  control: control,
                  trailing: onToggle == null
                      ? null
                      : Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: AnimatedRotation(
                            turns: open ? .5 : 0,
                            duration: const Duration(milliseconds: 180),
                            child: Icon(
                              Icons.expand_more_rounded,
                              size: 20,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                  child: Row(
                    children: [
                      Icon(group.icon, size: 20, color: scheme.onSurfaceVariant),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              group.title,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              summary,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.4,
                                color: scheme.onSurfaceVariant,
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
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: open
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final child in children) ...[const Divider(), child],
                    ],
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.right,
    required this.state,
    required this.notifier,
    required this.tools,
    required this.open,
    required this.onToggle,
  });
  final int right;
  final McpState state;
  final McpNotifier notifier;
  final List<String> tools;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total = toolsByRight[right]!.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(46, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ControlRow(
            control: _AccessControl(
              label: rights[right],
              rights: [right],
              state: state,
              notifier: notifier,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  rights[right],
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  permissionHints[right],
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Semantics(
            button: true,
            expanded: open,
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      total == 1 ? '1 tool' : '$total tools',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Icon(
                      open
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final tool in tools) _ToolChip(tool, right)],
              ),
            ),
        ],
      ),
    );
  }
}

class _ToolChip extends StatelessWidget {
  const _ToolChip(this.tool, this.right);
  final String tool;
  final int right;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final others = rightsFor(tool).difference({right});
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        tool,
        style: timeStyle.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w400,
        ),
      ),
    );
    return others.isEmpty
        ? chip
        : Tooltip(
            message:
                'May also use: ${[for (final i in others) rights[i]].join(', ')}',
            child: chip,
          );
  }
}

/// Allow, Ask or Off for [rights]. Nothing is selected when they differ.
class _AccessControl extends StatelessWidget {
  const _AccessControl({
    required this.label,
    required this.rights,
    required this.state,
    required this.notifier,
  });
  final String label;
  final List<int> rights;
  final McpState state;
  final McpNotifier notifier;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final current = {for (final i in rights) state.accessOf(i)};
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (access, name, tip) in const [
            (McpAccess.allow, 'Allow', 'Use without a permission prompt'),
            (McpAccess.ask, 'Ask', 'Ask me each time'),
            (McpAccess.off, 'Off', 'Always refuse'),
          ])
            _segment(
              scheme,
              access,
              name,
              tip,
              current.length == 1 && current.first == access,
            ),
        ],
      ),
    );
  }

  Widget _segment(
    ColorScheme scheme,
    McpAccess access,
    String name,
    String tip,
    bool selected,
  ) {
    final color = _color(scheme, access);
    return Tooltip(
      message: tip,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        selected: selected,
        label: '$name, $label',
        excludeSemantics: true,
        onTap: () => notifier.setAccess(rights, access),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: ValueKey('$label/${access.name}'),
            borderRadius: BorderRadius.circular(8),
            onTap: () => notifier.setAccess(rights, access),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 50,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected
                    ? Color.alphaBlend(
                        color.withValues(alpha: .16),
                        scheme.surfaceBright,
                      )
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                name,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: !selected
                      ? scheme.onSurfaceVariant
                      : access == McpAccess.off
                      ? scheme.onSurface
                      : scheme.legible(color),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
