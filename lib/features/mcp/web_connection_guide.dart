import 'package:material_ui/material_ui.dart';

const bridgeProgram = 'bin/framecast_mcp_bridge.dart';

String get webBridgeCommand =>
    'dart run $bridgeProgram --allow-origin ${Uri.base.origin}';

class WebConnectionGuide extends StatelessWidget {
  const WebConnectionGuide({super.key});

  @override
  Widget build(BuildContext context) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: const Text('How to connect an MCP client'),
    children: [
      SelectableText(
        '1. Get the local bridge\n'
        'On the same computer as this browser, install Git and Dart 3.10 or newer (3.x). '
        'Open a terminal and run these commands. If you already have the source, '
        'start in its tools/framecast_mcp_bridge directory.\n\n'
        'git clone --branch master https://github.com/navneetprajapati26/rec-edit.git\n'
        'cd rec-edit/tools/framecast_mcp_bridge\n'
        '$webBridgeCommand\n\n'
        '2. Pair this tab\n'
        'Keep the terminal running. Copy its WebSocket URL and five-minute pairing code '
        'into the fields below and choose Pair with bridge. Allow local-network access '
        'if your browser asks. Look for Paired and leave this tab open.\n\n'
        '3. Connect your desktop MCP client\n'
        'Add a server named recedit using HTTP transport. Use the HTTP MCP endpoint '
        'printed in the terminal (normally http://127.0.0.1:8788/mcp). Set the '
        'Authorization header to Bearer followed by a space and the printed MCP '
        'Bearer token. Store the token in the client’s secret field when available.\n\n'
        'For a stdio-only client, stop the terminal bridge first. Set its command '
        'to the absolute path to dart and its arguments to run, the absolute path '
        'to the bridge Dart file, --stdio, --allow-origin, and ${Uri.base.origin}. '
        'Start that server in the client, find the pairing code in its stderr log, '
        'then pair this tab with that instance.\n\n'
        '4. Verify access\n'
        'Refresh the client’s tools and call get_available_capabilities. For editing, '
        'open the intended project and review Permissions below before approving requests.\n\n'
        'Troubleshooting\n'
        'Only bridge_status listed? Pair the tab, then refresh tools. HTTP 401? '
        'Check the Bearer header and use the current terminal token. Origin rejected? '
        'Copy the start command from this tab. Code expired? Stop the bridge with '
        'Ctrl+C, restart it, and use both new credentials. Port busy? Add --port 8789 '
        'and use both URLs printed by the bridge. A client running on another machine '
        'cannot reach this computer through its own loopback address.\n\n'
        'To end the session, choose Disconnect bridge and press Ctrl+C in the terminal.',
      ),
    ],
  );
}
