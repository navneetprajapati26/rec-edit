import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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
  @override
  Widget build(BuildContext context) {
    final m = ref.watch(integrationProvider);
    final w = ref.watch(workspaceProvider);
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

    return ExpansionTile(
      title: const Text('MCP Integration'),
      subtitle: Text(
        m.problem ?? '${m.running ? "Listening" : "Off"} · ${m.endpoint}',
      ),
      children: [
        const Text(
          'Session only. Authorized clients can read project names and requested editing metadata. Audio stays local.',
        ),
        SwitchListTile(
          title: const Text('Enable MCP server'),
          value: m.running,
          onChanged: m.changing || !m.validPort
              ? null
              : (v) => v ? m.start() : m.stop(),
        ),
        TextFormField(
          initialValue: m.port.toString(),
          enabled: !m.running && !m.changing,
          decoration: InputDecoration(
            errorText: m.validPort ? null : 'Enter a port from 1024 to 65535',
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
        Wrap(
          children: [
            TextButton(
              onPressed: m.running && !m.changing ? m.stop : null,
              child: const Text('Stop server'),
            ),
            TextButton(
              onPressed: m.running && !m.changing ? () => m.start() : null,
              child: const Text('Restart server'),
            ),
            TextButton(
              onPressed: m.running && !m.changing
                  ? () => m.start(rotate: true)
                  : null,
              child: const Text('Regenerate credentials'),
            ),
            TextButton(
              onPressed: () => copy(true),
              child: const Text('Copy configuration'),
            ),
            TextButton(
              onPressed: m.running ? () => copy(false) : null,
              child: const Text('Copy secret token'),
            ),
          ],
        ),
        const Text(
          'A cloud-connected client may send returned video, webcam and timeline images to its provider. Grant only the access you need.',
          style: TextStyle(color: warn),
        ),
        ListTile(
          title: Text('Clients · ${m.server.clients.join(", ")}'),
          subtitle: Text(
            m.running ? 'Loopback listener active' : 'Server stopped',
          ),
        ),
        Wrap(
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
        ExpansionTile(
          title: const Text('Permissions'),
          children: [
            for (final (i, name) in rights.indexed)
              ListTile(
                title: Text(name),
                trailing: SizedBox(
                  width: 118,
                  child: choices<String>(
                    m.allowed.contains(i)
                        ? 'allow'
                        : m.ask.contains(i)
                        ? 'ask'
                        : 'off',
                    const {'allow': 'Allowed', 'ask': 'Ask', 'off': 'Disabled'},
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
          title: const Text('Include active project'),
          value: m.activeScope,
          onChanged: (v) {
            m.activeScope = v;
            m.update();
          },
        ),
        SwitchListTile(
          title: const Text('Apply edits and change history without asking'),
          value: m.automatic,
          onChanged: !m.allowed.contains(4)
              ? null
              : (v) {
                  m.automatic = v;
                  m.update();
                },
        ),
        SwitchListTile(
          title: const Text('Allow entire recording library'),
          value: m.library,
          onChanged: (v) {
            m.library = v;
            m.update();
          },
        ),
        if (!m.library)
          ExpansionTile(
            title: const Text('Authorized projects · open project included'),
            children: [
              for (final p in w.projects.where((p) => p['trash'] != true))
                CheckboxListTile(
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
              decoration: const InputDecoration(hintText: 'Search tools'),
              onChanged: (v) => setState(() => search = v),
            ),
            if (result.isNotEmpty) SelectableText(result, maxLines: 10),
            for (final block in blocks)
              Image.memory(base64Decode(block['data'])),
            for (final t in descriptions.entries.where(
              (t) => t.key.contains(search.toLowerCase()),
            ))
              ListTile(
                title: Text(t.key),
                subtitle: Text(t.value),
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
            for (final line in m.activity) ListTile(title: Text(line)),
          ],
        ),
      ],
    );
  }
}
