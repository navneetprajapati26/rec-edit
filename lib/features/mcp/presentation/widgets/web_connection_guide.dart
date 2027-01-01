import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/dialogs.dart';
import '../../data/open_link.dart';

const bridgeProgram = 'bin/recedit_mcp_bridge.dart';

/// `Uri.base` only has an origin in a browser.
String get bridgeOrigin => kIsWeb ? Uri.base.origin : '';

String get webBridgeCommand =>
    'dart run $bridgeProgram${kIsWeb ? ' --allow-origin $bridgeOrigin' : ''}';

/// Must match the version in the bridge's pubspec.yaml and its release tag.
const bridgeVersion = '1.1.0';

/// A fixed tag, so that "latest release" can stay the app itself.
const bridgeDownloadUrl =
    'https://github.com/navneetprajapati26/rec-edit/releases/download/'
    'mcp-bridge-v$bridgeVersion/recedit-mcp-bridge.zip';

/// `tar` opens a zip on macOS and Windows.
const bridgeUnpackCommands =
    'cd ~/Downloads\n'
    'tar -xf recedit-mcp-bridge.zip\n'
    'cd recedit-mcp-bridge';

/// The HTTP endpoint a bridge serves next to its WebSocket URL.
String bridgeHttpEndpoint(String socketUrl) {
  final uri = Uri.tryParse(socketUrl.trim());
  if (uri == null || uri.host.isEmpty) return 'http://127.0.0.1:8788/mcp';
  return uri.replace(scheme: 'http', path: '/mcp').toString();
}

/// Apps that can act as the MCP client, with their own setup format.
enum McpClientApp {
  claudeCode('Claude Code', 'Run this in a terminal.'),
  cursor('Cursor', 'Add this to ~/.cursor/mcp.json, then reload Cursor.'),
  vsCode(
    'VS Code',
    'Save as .vscode/mcp.json. VS Code asks for the token on first start.',
  ),
  other(
    'Other app',
    'Add a server named recedit with HTTP (Streamable HTTP) transport.',
  );

  const McpClientApp(this.label, this.instruction);
  final String label;
  final String instruction;

  String snippet(String endpoint) {
    const pretty = JsonEncoder.withIndent('  ');
    const token = 'Bearer YOUR_TOKEN';
    return switch (this) {
      claudeCode =>
        'claude mcp add --transport http recedit $endpoint '
            '--header "Authorization: $token"',
      cursor => pretty.convert({
        'mcpServers': {
          'recedit': {
            'url': endpoint,
            'headers': {'Authorization': token},
          },
        },
      }),
      vsCode => pretty.convert({
        'servers': {
          'recedit': {
            'type': 'http',
            'url': endpoint,
            'headers': {'Authorization': r'Bearer ${input:recedit-token}'},
          },
        },
        'inputs': [
          {
            'type': 'promptString',
            'id': 'recedit-token',
            'description': 'RECedit token',
            'password': true,
          },
        ],
      }),
      other => 'URL: $endpoint\nHeader: Authorization: $token',
    };
  }
}

/// Downloads the bridge in a browser; elsewhere it copies the link.
class BridgeDownloadButton extends StatelessWidget {
  const BridgeDownloadButton({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Align(
      alignment: Alignment.centerLeft,
      child: FilledButton.icon(
        icon: Icon(
          canOpenLinks ? Icons.download_rounded : Icons.link_rounded,
          size: 17,
        ),
        label: Text(
          canOpenLinks ? 'Download MCP bridge' : 'Copy download link',
        ),
        onPressed: () async {
          if (canOpenLinks) return openLink(bridgeDownloadUrl);
          await Clipboard.setData(const ClipboardData(text: bridgeDownloadUrl));
          if (context.mounted) message(context, 'Copied');
        },
      ),
    ),
  );
}

/// Selectable command or configuration with its own copy button.
class McpCodeBlock extends StatelessWidget {
  const McpCodeBlock(this.text, {super.key, this.label = 'Copy'});
  final String text;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: radius,
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: SelectableText(
              text,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                height: 1.5,
              ),
            ),
          ),
          IconButton(
            tooltip: label,
            icon: const Icon(Icons.copy_rounded, size: 16),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) message(context, 'Copied');
            },
          ),
        ],
      ),
    );
  }
}

/// One step of the setup: a header that opens its instructions.
class McpGuideStep {
  const McpGuideStep({
    required this.title,
    required this.summary,
    required this.done,
    required this.body,
  });
  final String title;
  final String summary;
  final bool done;
  final List<Widget> body;
}

/// Numbered setup steps with live progress. The first unfinished step opens by
/// itself until the user picks one.
class McpConnectGuide extends StatefulWidget {
  const McpConnectGuide({super.key, required this.steps});
  final List<McpGuideStep> steps;

  @override
  State<McpConnectGuide> createState() => _McpConnectGuideState();
}

class _McpConnectGuideState extends State<McpConnectGuide> {
  int? picked;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final steps = widget.steps;
    final completed = steps.where((step) => step.done).length;
    final next = steps.indexWhere((step) => !step.done);
    final open = picked ?? next;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Connect an AI assistant',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
              ),
            ),
            Text(
              '$completed of ${steps.length} done',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
            ),
          ],
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: completed / steps.length,
          color: success,
          borderRadius: pillRadius,
        ),
        const SizedBox(height: 6),
        for (final (i, step) in steps.indexed) ...[
          InkWell(
            borderRadius: radius,
            onTap: () => setState(() => picked = open == i ? -1 : i),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 13,
                    backgroundColor: step.done
                        ? success.withValues(alpha: 0.18)
                        : open == i
                        ? accent
                        : scheme.surfaceContainerHighest,
                    child: step.done
                        ? Icon(
                            Icons.check_rounded,
                            size: 16,
                            color: Theme.of(context).colorScheme
                                .legible(success),
                          )
                        : Text(
                            '${i + 1}',
                            style: TextStyle(
                              fontSize: 12,
                              color: open == i
                                  ? Colors.white
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          step.title,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          step.summary,
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    open == i
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          // Kept alive so typed values survive closing a step.
          Visibility(
            visible: open == i,
            maintainState: true,
            child: Padding(
              padding: const EdgeInsets.only(left: 38, bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: step.body,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Common problems, shown as questions.
class McpTroubleshooting extends StatelessWidget {
  const McpTroubleshooting({super.key, required this.bridge});
  final bool bridge;

  @override
  Widget build(BuildContext context) {
    final answers = [
      (
        'The app shows no RECedit tools',
        bridge
            ? 'Pair this tab, then refresh the tools in your app. Only bridge_status listed means no tab is paired.'
            : 'Check that the server is on, then refresh the tools in your app.',
      ),
      (
        'HTTP 401 or “unauthorized”',
        bridge
            ? 'Check the Bearer header and use the token the terminal printed this time.'
            : 'Copy the token again. Rotating it cancels the old one.',
      ),
      if (bridge) ...[
        (
          'Origin rejected',
          'Start the bridge with the command from step 1, which names this tab’s address.',
        ),
        (
          'Pairing code expired',
          'Stop the bridge with Ctrl+C, start it again and use both new values.',
        ),
        (
          'Port already in use',
          'Add --port 8789 to the command and use both URLs the bridge prints.',
        ),
      ] else
        (
          'The server cannot start',
          'Try another port, and allow Keychain access if macOS asks.',
        ),
      (
        'My assistant runs on another computer',
        'It cannot reach this one. The connection only listens on this computer.',
      ),
    ];
    return Column(
      children: [
        for (final (question, answer) in answers)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 10),
            expandedAlignment: Alignment.centerLeft,
            title: Text(question, style: const TextStyle(fontSize: 13)),
            children: [
              Text(
                answer,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ],
          ),
      ],
    );
  }
}
