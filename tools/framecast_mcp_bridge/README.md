# RECedit MCP bridge

Connects an AI assistant on this computer to RECedit running in your browser. It
listens on this computer only (127.0.0.1) and uses no packages besides Dart itself.

## 1. Install Dart 3.10 or newer (once)

Check with `dart --version`. If you have Flutter, you already have Dart.
Otherwise follow https://dart.dev/get-dart

## 2. Start the bridge

In this folder, run the command shown in RECedit under **Settings → MCP integration**.
For the public web app it is:

    dart run bin/framecast_mcp_bridge.dart --allow-origin https://navneetprajapati26.github.io

Keep the terminal open. It prints a pairing URL, a one-time pairing code (valid for
5 minutes), the MCP endpoint and a Bearer token.

## 3. Pair the tab and add your AI app

Enter the URL and code in RECedit, press Pair, then copy the setup for your AI app
from the same page. Stop the bridge with Ctrl+C.

Keep the token private. A new one is made each time the bridge starts.
