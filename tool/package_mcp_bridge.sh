#!/bin/sh
# Zips the MCP bridge for a GitHub release: build/recedit-mcp-bridge.zip
set -eu
cd "$(dirname "$0")/.."
source=tools/framecast_mcp_bridge
out="$PWD/build/recedit-mcp-bridge.zip"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/recedit-mcp-bridge/bin" "$stage/recedit-mcp-bridge/lib" build
cp "$source/bin/framecast_mcp_bridge.dart" "$stage/recedit-mcp-bridge/bin/"
cp "$source/lib/bridge_server.dart" "$stage/recedit-mcp-bridge/lib/"
cp "$source/pubspec.yaml" "$source/README.md" LICENSE "$stage/recedit-mcp-bridge/"
rm -f "$out"
(cd "$stage" && zip -qrX "$out" recedit-mcp-bridge)
echo "$out"
