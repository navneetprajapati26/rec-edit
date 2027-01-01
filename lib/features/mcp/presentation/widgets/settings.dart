import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/platform_selection.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/dialogs.dart';
import '../../../../core/workspace/workspace.dart';
import '../../../../generated/recorder.g.dart';
import '../../application/integration.dart';
import '../../domain/tools.dart';
import 'permissions_dialog.dart';
import 'web_connection_guide.dart';

Future<void> copyMcpConnectionPrompt(
  BuildContext context,
  Integration m,
  ProjectApi api,
) async {
  try {
    final token = await api.mcpCredential(false);
    await Clipboard.setData(
      ClipboardData(text: m.buildConnectionPrompt(token)),
    );
    if (context.mounted) {
      message(
        context,
        'MCP connection prompt + config + token copied. Clear your clipboard after use.',
      );
    }
  } catch (_) {
    if (context.mounted) message(context, 'Keychain unavailable');
  }
}

class McpTopBarControls extends ConsumerWidget {
  const McpTopBarControls({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(integrationProvider);
    final api = ref.read(workspaceProvider.notifier).api;
    final caps =
        ref.watch(platformCapabilitiesProvider).asData?.value ??
        ref.read(platformBundleProvider).capabilities;
    final canEmbed = caps.embeddedMcpServer;
    final running = canEmbed ? m.running : m.bridge.connected;
    final compact = MediaQuery.sizeOf(context).width < 1500;

    Widget compactIcon(
      String tip,
      IconData icon,
      VoidCallback? onPressed, {
      Color? color,
    }) => IconButton(
      tooltip: tip,
      icon: Icon(icon, size: 17, color: color),
      onPressed: onPressed,
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: const Size(28, 28),
        maximumSize: const Size(28, 28),
        padding: EdgeInsets.zero,
      ),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (kIsWeb)
          compactIcon('Connect an MCP client', Icons.link_rounded, () {
            showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Connect an MCP client'),
                content: const SizedBox(
                  width: 560,
                  child: SingleChildScrollView(child: McpSettings()),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ],
              ),
            );
          }),
        if (canEmbed && compact)
          compactIcon(
            running
                ? 'Stop MCP server (${m.endpoint})'
                : 'Enable MCP server on ${m.endpoint}',
            running
                ? Icons.stop_circle_outlined
                : Icons.power_settings_new_rounded,
            m.changing || !m.validPort
                ? null
                : () => running ? m.stop() : m.start(),
            color: running
                ? Theme.of(context).colorScheme.legible(success)
                : null,
          )
        else if (canEmbed)
          Tooltip(
            message: running
                ? 'Stop MCP server (${m.endpoint})'
                : 'Enable MCP server on ${m.endpoint}',
            child: TextButton.icon(
              icon: Icon(
                running
                    ? Icons.stop_circle_outlined
                    : Icons.power_settings_new_rounded,
                size: 16,
                color: running
                    ? Theme.of(context).colorScheme.legible(success)
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              label: Text(
                m.changing ? 'MCP…' : (running ? 'MCP On' : 'MCP Off'),
                style: TextStyle(
                  fontSize: 12,
                  color: running
                      ? Theme.of(context).colorScheme.legible(success)
                      : Theme.of(context).colorScheme.onSurface,
                ),
              ),
              onPressed: m.changing || !m.validPort
                  ? null
                  : () => running ? m.stop() : m.start(),
            ),
          ),
        if (canEmbed)
          compactIcon(
            'Copy MCP prompt (includes config & token)',
            Icons.content_copy_rounded,
            () => copyMcpConnectionPrompt(context, m, api),
          ),
        compactIcon(
          'MCP Permissions (${m.allowed.length}/${rights.length} allowed)',
          Icons.verified_user_outlined,
          () => showMcpPermissionsDialog(context),
          color: m.allPermissionsAllowed
              ? Theme.of(context).colorScheme.legible(success)
              : null,
        ),
        compactIcon(
          'MCP Integration',
          Icons.hub_outlined,
          () => showDialog<void>(
            context: context,
            builder: (_) => const Dialog(
              child: SizedBox(
                width: 520,
                child: SingleChildScrollView(child: McpSettings()),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class McpSettings extends ConsumerStatefulWidget {
  const McpSettings({super.key});
  @override
  ConsumerState<McpSettings> createState() => _McpSettingsState();
}

class _McpSettingsState extends ConsumerState<McpSettings> {
  String search = '', result = '';
  List blocks = [];
  String bridgeUrl = 'ws://127.0.0.1:8788/ws';
  String pairingCode = '';
  bool pairing = false;
  McpClientApp client = McpClientApp.claudeCode;

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(integrationProvider);
    final api = ref.read(workspaceProvider.notifier).api;
    final projects = ref.watch(
      workspaceProvider.select((workspace) => workspace.projects),
    );
    final caps =
        ref.watch(platformCapabilitiesProvider).asData?.value ??
        ref.read(platformBundleProvider).capabilities;
    final embedded = caps.embeddedMcpServer;
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(
      color: scheme.onSurfaceVariant,
      fontSize: 12,
      height: 1.4,
    );
    final live = embedded ? m.running : m.bridge.connected;
    final endpoint = embedded ? m.endpoint : bridgeHttpEndpoint(bridgeUrl);
    // Calls from the built-in tool explorer do not prove an app is connected.
    final called = m.activity.any((line) => !line.contains('Local explorer'));

    Future<void> pairBridge() async {
      if (pairing || pairingCode.trim().isEmpty) return;
      setState(() => pairing = true);
      try {
        await m.bridge.connect(
          bridgeUrl: bridgeUrl.trim(),
          pairingCode: pairingCode.trim(),
          deviceLabel: 'RECedit ${caps.displayName}',
        );
        if (context.mounted) message(context, 'Connected to local MCP bridge');
      } catch (e) {
        if (context.mounted) message(context, e);
      } finally {
        if (mounted) setState(() => pairing = false);
      }
    }

    Future<void> copyToken() async {
      try {
        final token = await api.mcpCredential(false);
        await Clipboard.setData(ClipboardData(text: token));
        if (context.mounted) {
          message(
            context,
            'Private token copied. Clear your clipboard after use.',
          );
        }
      } catch (_) {
        if (context.mounted) message(context, 'Keychain unavailable');
      }
    }

    Widget card(Widget child) => ModernCard(
      child: Material(type: MaterialType.transparency, child: child),
    );

    Widget toggle(
      String title,
      String subtitle,
      bool value,
      ValueChanged<bool>? change,
    ) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title, style: const TextStyle(fontSize: 13)),
      subtitle: Text(subtitle, style: muted),
      value: value,
      onChanged: change,
    );

    final status = card(
      Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: (live ? success : accent).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.hub_rounded,
              color: live
                  ? Theme.of(context).colorScheme.legible(success)
                  : accent,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  embedded
                      ? (m.running ? 'Server is on' : 'Server is off')
                      : 'Bridge · ${m.bridge.status}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  embedded
                      ? (m.problem ?? m.endpoint)
                      : m.bridge.connectedClients.isEmpty
                      ? 'Clients: none'
                      : 'Clients: ${m.bridge.connectedClients.join(", ")}',
                  style: embedded && m.problem != null
                      ? muted.copyWith(
                          color: Theme.of(context).colorScheme.legible(warn),
                        )
                      : muted,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          StatusPill(
            label: live ? 'Ready' : 'Not connected',
            color: live ? success : scheme.onSurfaceVariant,
          ),
        ],
      ),
    );

    final about = Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: cardRadius,
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Text(
        'MCP lets an AI assistant on this computer read your timeline and suggest edits. '
        'Try asking it to “remove the long pauses” or “describe my timeline”.\n'
        '${embedded ? 'The server is session only and listens on this computer only. Audio stays local.' : 'Browsers cannot host a server, so a small Dart bridge on this computer passes requests to this tab.'} '
        'A cloud-connected assistant may send the images and editing data it receives to its provider.',
        style: muted,
      ),
    );

    final addApp = McpGuideStep(
      title: 'Add RECedit to your AI app',
      summary: 'Choose your app and copy its setup',
      done: called,
      body: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final app in McpClientApp.values)
              ChoiceChip(
                label: Text(app.label),
                selected: client == app,
                onSelected: (_) => setState(() => client = app),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(client.instruction, style: muted),
        McpCodeBlock(client.snippet(endpoint)),
        if (embedded) ...[
          Text(
            client == McpClientApp.vsCode
                ? 'Paste the token when VS Code asks for it.'
                : 'Replace YOUR_TOKEN with your private token.',
            style: muted,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.key_rounded, size: 16),
                onPressed: m.running ? copyToken : null,
                label: const Text('Copy token'),
              ),
              TextButton.icon(
                icon: const Icon(Icons.auto_awesome_outlined, size: 15),
                onPressed: () => copyMcpConnectionPrompt(context, m, api),
                label: const Text('Copy prompt with token'),
              ),
            ],
          ),
        ] else ...[
          Text(
            client == McpClientApp.vsCode
                ? 'Use the MCP Bearer token printed in the bridge terminal.'
                : 'Replace YOUR_TOKEN with the MCP Bearer token printed in the bridge terminal.',
            style: muted,
          ),
          if (client == McpClientApp.other) ...[
            const SizedBox(height: 8),
            Text(
              'For a stdio-only app, stop the terminal bridge and let the app start it instead: '
              'command dart, arguments run, the full path to $bridgeProgram, --stdio'
              '${kIsWeb ? ', --allow-origin, $bridgeOrigin' : ''}. '
              'The pairing code appears in the app’s server log.',
              style: muted,
            ),
          ],
        ],
      ],
    );

    final verify = McpGuideStep(
      title: 'Check that it works',
      summary: called
          ? 'Your assistant has called RECedit'
          : 'Ask your assistant something',
      done: called,
      body: [
        Text('Refresh the tools in your app, then send this:', style: muted),
        const McpCodeBlock(
          'Use RECedit: call get_available_capabilities and tell me what you can do with my project.',
        ),
        Text(
          'Open a project first if you want edits. Its first call shows up in Recent activity below.',
          style: muted,
        ),
        if (embedded) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.network_check_rounded, size: 16),
              onPressed: m.running
                  ? () async {
                      try {
                        final response = await m.server.testConnection();
                        if (context.mounted) message(context, response);
                      } catch (_) {
                        if (context.mounted) {
                          message(context, 'MCP handshake failed');
                        }
                      }
                    }
                  : null,
              label: const Text('Test connection'),
            ),
          ),
        ],
      ],
    );

    final steps = <McpGuideStep>[
      if (embedded)
        McpGuideStep(
          title: 'Turn on the server',
          summary: m.running ? 'Listening on port ${m.port}' : 'One switch',
          done: m.running,
          body: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Enable MCP server'),
              value: m.running,
              onChanged: m.changing || !m.validPort
                  ? null
                  : (v) => v ? m.start() : m.stop(),
            ),
            TextFormField(
              initialValue: m.port.toString(),
              enabled: !m.running && !m.changing,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                errorText: m.validPort
                    ? null
                    : 'Enter a port from 1024 to 65535',
                labelText: 'Local port (1024–65535)',
              ),
              onChanged: (s) {
                final port = int.tryParse(s);
                if (port != null && port >= 1024 && port <= 65535) {
                  m.port = port;
                }
                m.validPort = port != null && port >= 1024 && port <= 65535;
                m.update();
              },
            ),
          ],
        )
      else ...[
        McpGuideStep(
          title: 'Start the local bridge',
          summary: 'Download it and run it in a terminal',
          done: m.bridge.connected,
          body: [
            Text(
              'On this computer, install Dart 3.10 or newer (dart.dev/get-dart; '
              'Flutter includes it). Then download the bridge:',
              style: muted,
            ),
            const BridgeDownloadButton(),
            Text(
              'Open a terminal and unpack it. If your browser already did, '
              'skip the tar line. On Linux use unzip instead.',
              style: muted,
            ),
            const McpCodeBlock(bridgeUnpackCommands, label: 'Copy commands'),
            Text('Start it and keep the terminal open:', style: muted),
            McpCodeBlock(webBridgeCommand, label: 'Copy command'),
          ],
        ),
        McpGuideStep(
          title: 'Pair this tab',
          summary: m.bridge.connected
              ? 'Paired'
              : 'Enter the code the terminal shows',
          done: m.bridge.connected,
          body: [
            TextFormField(
              initialValue: bridgeUrl,
              enabled: !m.bridge.connected && !pairing,
              decoration: const InputDecoration(
                labelText: 'Loopback bridge WebSocket URL',
              ),
              onChanged: (v) => setState(() => bridgeUrl = v),
            ),
            const SizedBox(height: 10),
            TextFormField(
              initialValue: pairingCode,
              enabled: !m.bridge.connected && !pairing,
              decoration: const InputDecoration(
                labelText: 'One-time pairing code',
                helperText: 'The code lasts five minutes.',
              ),
              onChanged: (v) => pairingCode = v,
              onFieldSubmitted: (_) => pairBridge(),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                icon: Icon(
                  m.bridge.connected
                      ? Icons.link_off_rounded
                      : Icons.link_rounded,
                  size: 17,
                ),
                onPressed: pairing
                    ? null
                    : m.bridge.connected
                    ? () => m.bridge.disconnect()
                    : pairBridge,
                label: Text(
                  m.bridge.connected ? 'Disconnect bridge' : 'Pair with bridge',
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Allow local network access if your browser asks, and leave this tab open.',
              style: muted,
            ),
            if (m.bridge.lastError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  m.bridge.lastError!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.legible(warn),
                    fontSize: 12,
                  ),
                ),
              ),
          ],
        ),
      ],
      addApp,
      verify,
    ];

    final access = card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'What assistants can access',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          ),
          toggle(
            'Include active project',
            'The project open in the editor',
            m.activeScope,
            (v) {
              m.activeScope = v;
              m.update();
            },
          ),
          toggle(
            'Allow entire recording library',
            'Every project, not only the ones you pick',
            m.library,
            (v) {
              m.library = v;
              m.update();
            },
          ),
          toggle(
            'Auto-apply edits without asking',
            'Needs “Apply timeline changes” set to Allow',
            m.automatic,
            !m.allowed.contains(4) ? null : m.setAutomatic,
          ),
          toggle(
            'Show every tool',
            'Off: AI apps see the main tools and look up the others when needed',
            m.showAllTools,
            m.setShowAllTools,
          ),
          if (!m.library)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Authorized projects'),
              children: [
                if (projects.every((p) => p['trash'] == true))
                  Text('No projects yet.', style: muted),
                for (final p in projects.where((p) => p['trash'] != true))
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(p['name']),
                    value: m.permits(p['id']),
                    onChanged: m.editor?.id == p['id']
                        ? null
                        : (v) {
                            if (v == true) {
                              m.authorized.add(p['id']);
                            } else {
                              m.authorized.remove(p['id']);
                            }
                            m.update();
                          },
                  ),
              ],
            ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Permissions'),
            subtitle: Text(
              accessSummary(m, [for (final (i, _) in rights.indexed) i]),
              style: muted,
            ),
            trailing: const Icon(Icons.chevron_right_rounded, size: 20),
            onTap: () => showMcpPermissionsDialog(context),
          ),
        ],
      ),
    );

    final advanced = card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Help and advanced',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          ),
          McpTroubleshooting(bridge: !embedded),
          if (embedded)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              expandedAlignment: Alignment.centerLeft,
              title: const Text('Server actions'),
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: m.running && !m.changing
                          ? () => m.start()
                          : null,
                      child: const Text('Restart'),
                    ),
                    OutlinedButton(
                      onPressed: m.running && !m.changing
                          ? () => m.start(rotate: true)
                          : null,
                      child: const Text('Rotate token'),
                    ),
                    OutlinedButton(
                      onPressed: m.running
                          ? () {
                              m.server.disconnect();
                              m.update();
                            }
                          : null,
                      child: const Text('Disconnect clients'),
                    ),
                  ],
                ),
              ],
            ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('Tool explorer · ${descriptions.length}'),
            children: [
              TextField(
                decoration: const InputDecoration(hintText: 'Search tools…'),
                onChanged: (v) => setState(() => search = v),
              ),
              if (result.isNotEmpty) SelectableText(result, maxLines: 10),
              for (final block in blocks)
                Image.memory(base64Decode(block['data'])),
              for (final t in descriptions.entries.where(
                (t) => t.key.contains(search.toLowerCase()),
              ))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(t.key, style: const TextStyle(fontSize: 12)),
                  subtitle: Text(
                    t.value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  onTap: () async {
                    var raw = jsonEncode({
                      if (schema(t.key)['required'].contains('projectId'))
                        'projectId': m.editor?.id,
                    });
                    final run = await showDialog<bool>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: Text(t.key),
                        content: SizedBox(
                          width: 440,
                          child: SingleChildScrollView(
                            child: Column(
                              children: [
                                SelectableText(
                                  jsonEncode(schema(t.key)),
                                  maxLines: 6,
                                ),
                                const SizedBox(height: 8),
                                TextFormField(
                                  initialValue: raw,
                                  onChanged: (v) => raw = v,
                                  minLines: 3,
                                  maxLines: 10,
                                ),
                              ],
                            ),
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c, false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(c, true),
                            child: const Text('Run tool'),
                          ),
                        ],
                      ),
                    );
                    if (run != true || !mounted) return;
                    try {
                      final reply = await m.invoke(
                        'Local explorer',
                        t.key,
                        jsonDecode(raw),
                      );
                      blocks = reply.remove('_images') ?? [];
                      result = jsonEncode(reply);
                    } catch (err) {
                      blocks = [];
                      result = err.toString();
                    }
                    if (mounted) setState(() {});
                  },
                ),
            ],
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Recent activity'),
            children: [
              if (m.activity.isEmpty)
                Text(
                  'No tool calls yet.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              for (final line in m.activity)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(line, style: const TextStyle(fontSize: 11)),
                ),
            ],
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        status,
        const SizedBox(height: 12),
        about,
        const SizedBox(height: 12),
        card(McpConnectGuide(steps: steps)),
        const SizedBox(height: 12),
        access,
        const SizedBox(height: 12),
        if (caps.supportsMediaFolders) ...[
          card(McpMediaFolders(api)),
          const SizedBox(height: 12),
        ],
        advanced,
      ],
    );
  }
}

/// The two folders AI apps may use, chosen in the system dialog.
class McpMediaFolders extends StatefulWidget {
  const McpMediaFolders(this.api, {super.key});
  final ProjectApi api;
  @override
  State<McpMediaFolders> createState() => _McpMediaFoldersState();
}

class _McpMediaFoldersState extends State<McpMediaFolders> {
  final _folders = <MediaFolder, MediaFolderInfo?>{};
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    unawaited(
      _run(() async {
        for (final folder in MediaFolder.values) {
          _folders[folder] = await widget.api.mediaFolder(folder);
        }
      }),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    _busy = true;
    try {
      await action();
    } catch (error) {
      if (mounted) message(context, error);
    }
    if (mounted) setState(() => _busy = false);
  }

  void _change(Future<void> Function() action) {
    unawaited(_run(action));
    setState(() {});
  }

  void _choose(MediaFolder folder) => _change(() async {
    final chosen = await widget.api.chooseMediaFolder(folder);
    if (chosen != null) _folders[folder] = chosen;
  });

  void _remove(MediaFolder folder) => _change(() async {
    await widget.api.forgetMediaFolder(folder);
    _folders[folder] = null;
  });

  Widget _row(MediaFolder folder, String title, String purpose) {
    final scheme = Theme.of(context).colorScheme;
    final small = TextStyle(
      color: scheme.onSurfaceVariant,
      fontSize: 12,
      height: 1.4,
    );
    final info = _folders[folder];
    final missing = info != null && !info.available;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 13)),
          Text(purpose, style: small),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(
                missing ? Icons.folder_off_outlined : Icons.folder_outlined,
                size: 16,
                color: missing ? scheme.legible(warn) : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  info == null
                      ? 'No folder'
                      : missing
                      ? '${info.name} · Folder not available'
                      : info.name,
                  overflow: TextOverflow.ellipsis,
                  style: small.copyWith(
                    color: missing ? scheme.legible(warn) : scheme.onSurface,
                  ),
                ),
              ),
              if (info != null)
                TextButton(
                  onPressed: _busy ? null : () => _remove(folder),
                  child: const Text('Remove'),
                ),
              TextButton(
                onPressed: _busy ? null : () => _choose(folder),
                child: const Text('Choose…'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Folders for AI apps',
        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      ),
      _row(
        MediaFolder.imports,
        'Import folder',
        'AI apps can list the media in it and copy files into a project.',
      ),
      _row(
        MediaFolder.exports,
        'Export folder',
        'AI apps can save exported videos in it without a save window.',
      ),
    ],
  );
}
