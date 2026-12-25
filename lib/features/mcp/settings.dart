import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/platform_selection.dart';
import '../library/workspace.dart';
import 'integration.dart';
import 'tools.dart';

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
  @override
  Widget build(BuildContext context) {
    final m = ref.watch(integrationProvider);
    final w = ref.watch(workspaceProvider);
    final caps = ref.watch(platformCapabilitiesProvider).asData?.value ??
        ref.read(platformBundleProvider).capabilities;
    final canEmbedServer = caps.embeddedMcpServer;

    Future<void> pairBridge() async {
      if (pairing || pairingCode.trim().isEmpty) return;
      setState(() => pairing = true);
      try {
        await m.bridge.connect(
          bridgeUrl: bridgeUrl.trim(),
          pairingCode: pairingCode.trim(),
          deviceLabel: 'FrameCast ${caps.displayName}',
        );
        if (context.mounted) message(context, 'Connected to local MCP bridge');
      } catch (e) {
        if (context.mounted) message(context, e);
      } finally {
        if (mounted) setState(() => pairing = false);
      }
    }

    Future<void> copy(bool config) async {
      try {
        final value = config
            ? const JsonEncoder.withIndent('  ').convert({
                'servers': {
                  'framecast': {
                    'type': 'http',
                    'url': m.endpoint,
                    'headers': {
                      'Authorization': r'Bearer ${input:framecast-token}',
                    },
                  },
                },
                'inputs': [
                  {
                    'type': 'promptString',
                    'id': 'framecast-token',
                    'description': 'FrameCast token',
                    'password': true,
                  },
                ],
              })
            : await w.api.mcpCredential(false);
        await Clipboard.setData(ClipboardData(text: value));
        if (context.mounted) {
          message(
            context,
            config
                ? 'VS Code configuration copied'
                : 'Private token copied. Clear your clipboard after use.',
          );
        }
      } catch (_) {
        if (context.mounted) message(context, 'Keychain unavailable');
      }
    }

    final isLive = canEmbedServer ? m.running : m.bridge.connected;

    return Container(
      decoration: BoxDecoration(
        color: secondary,
        borderRadius: cardRadius,
        border: Border.all(color: line),
      ),
      child: ExpansionTile(
        initiallyExpanded: !canEmbedServer || m.running,
        leading: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: (isLive ? success : accent).withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            Icons.hub_rounded,
            color: isLive ? success : accent,
            size: 19,
          ),
        ),
        title: const Text(
          'MCP Integration',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
        subtitle: Text(
          canEmbedServer
              ? (m.problem ??
                    '${m.running ? "Listening" : "Off"} · ${m.endpoint}')
              : 'Bridge · ${m.bridge.status}',
          style: const TextStyle(color: muted, fontSize: 12),
        ),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              canEmbedServer
                  ? 'Session only. Authorized clients can read project names and requested editing metadata. Audio stays local.'
                  : 'Browsers cannot host a local TCP server. Run the standalone Dart MCP bridge locally and pair with its short-lived code.',
              style: const TextStyle(color: muted, fontSize: 12, height: 1.4),
            ),
          ),
          const SizedBox(height: 12),
          if (!canEmbedServer) ...[
            TextFormField(
              initialValue: bridgeUrl,
              enabled: !m.bridge.connected && !pairing,
              decoration: const InputDecoration(
                labelText: 'Loopback bridge WebSocket URL',
              ),
              onChanged: (v) => bridgeUrl = v,
            ),
            const SizedBox(height: 10),
            TextFormField(
              initialValue: pairingCode,
              enabled: !m.bridge.connected && !pairing,
              decoration: const InputDecoration(
                labelText: 'One-time pairing code',
              ),
              onChanged: (v) => pairingCode = v,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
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
                    m.bridge.connected
                        ? 'Disconnect bridge'
                        : 'Pair with bridge',
                  ),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.copy_rounded, size: 15),
                  onPressed: () async {
                    await Clipboard.setData(
                      const ClipboardData(
                        text:
                            'dart run tools/framecast_mcp_bridge/bin/framecast_mcp_bridge.dart',
                      ),
                    );
                    if (context.mounted) {
                      message(context, 'Bridge start command copied');
                    }
                  },
                  label: const Text('Copy command'),
                ),
              ],
            ),
            if (m.bridge.lastError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  m.bridge.lastError!,
                  style: const TextStyle(color: warn, fontSize: 12),
                ),
              ),
            const SizedBox(height: 10),
            StatusPill(
              label:
                  'Clients: ${m.bridge.connectedClients.isEmpty ? "none" : m.bridge.connectedClients.join(", ")}',
              color: m.bridge.connected ? success : muted,
            ),
          ] else ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Enable MCP server'),
              value: m.running,
              onChanged: m.changing || !m.validPort
                  ? null
                  : (v) => v ? m.start() : m.stop(),
            ),
            const SizedBox(height: 6),
            TextFormField(
              initialValue: m.port.toString(),
              enabled: !m.running && !m.changing,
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
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: m.running && !m.changing ? m.stop : null,
                  child: const Text('Stop server'),
                ),
                OutlinedButton(
                  onPressed: m.running && !m.changing ? () => m.start() : null,
                  child: const Text('Restart'),
                ),
                OutlinedButton(
                  onPressed: m.running && !m.changing
                      ? () => m.start(rotate: true)
                      : null,
                  child: const Text('Rotate token'),
                ),
                TextButton(
                  onPressed: () => copy(true),
                  child: const Text('Copy config'),
                ),
                TextButton(
                  onPressed: m.running ? () => copy(false) : null,
                  child: const Text('Copy token'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'A cloud-connected client may send returned video, webcam and timeline images to its provider.',
              style: TextStyle(color: warn, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton(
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
                  child: const Text('Test connection'),
                ),
                TextButton(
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
          const Divider(height: 20),
          ExpansionTile(
            title: const Text('Permissions'),
            children: [
              for (final (i, name) in rights.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(name, style: const TextStyle(fontSize: 12)),
                  trailing: SizedBox(
                    width: 112,
                    child: choices<String>(
                      m.allowed.contains(i)
                          ? 'allow'
                          : m.ask.contains(i)
                          ? 'ask'
                          : 'off',
                      const {
                        'allow': 'Allowed',
                        'ask': 'Ask',
                        'off': 'Disabled',
                      },
                      (v) {
                        m.allowed.remove(i);
                        m.ask.remove(i);
                        if (v == 'allow') m.allowed.add(i);
                        if (v == 'ask') m.ask.add(i);
                        if (v != 'allow') m.automatic = false;
                        m.update();
                      },
                    ),
                  ),
                ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Include active project',
              style: TextStyle(fontSize: 13),
            ),
            value: m.activeScope,
            onChanged: (v) {
              m.activeScope = v;
              m.update();
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Auto-apply edits without asking',
              style: TextStyle(fontSize: 13),
            ),
            value: m.automatic,
            onChanged: !m.allowed.contains(4)
                ? null
                : (v) {
                    m.automatic = v;
                    m.update();
                  },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Allow entire recording library',
              style: TextStyle(fontSize: 13),
            ),
            value: m.library,
            onChanged: (v) {
              m.library = v;
              m.update();
            },
          ),
          if (!m.library)
            ExpansionTile(
              title: const Text('Authorized projects'),
              children: [
                for (final p in w.projects.where((p) => p['trash'] != true))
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
          ExpansionTile(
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
                    style: const TextStyle(fontSize: 11, color: muted),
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
            title: const Text('Recent activity'),
            children: [
              if (m.activity.isEmpty)
                const Text(
                  'No tool calls yet.',
                  style: TextStyle(color: muted, fontSize: 12),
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
  }
}
