# 13 — MCP Bridge Architecture

```mermaid
sequenceDiagram
  participant AI as External AI Client
  participant BR as Dart MCP Bridge (127.0.0.1:8788)
  participant WEB as RECedit Web / Android
  WEB->>BR: WebSocket /ws { type: "pair", code: "XXXXXXXX" }
  BR-->>WEB: { type: "paired", sessionId: "web-..." }
  AI->>BR: POST /mcp (Bearer token) or stdio tools/call
  BR->>WEB: { type: "tool_call", requestId, name, arguments }
  WEB-->>BR: { type: "tool_result", requestId, ok, result (+ _images) }
  BR-->>AI: JSON-RPC 2.0 CallToolResult (text + image blocks)
```

- Standalone pure-Dart package at [tools/recedit_mcp_bridge/](file:///Users/navneetprajapati/experiment/me/sr_tool/tools/recedit_mcp_bridge/lib/bridge_server.dart).
- Loopback-only (`127.0.0.1`), short-lived one-time pairing code (5 min TTL), Origin validation, constant-time Bearer token comparison, 16 MB max payload limit, and multi-session IDs.
- Client code lives in `lib/features/mcp/data/bridge_client_io.dart` and `bridge_client_web.dart`.
- Existing macOS embedded `HttpServer` remains untouched inside `lib/features/mcp/data/server_io.dart`.
