import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

const int maxPayloadBytes = 16 * 1024 * 1024; // 16 MB for bounded PNG/JPEG frames

String generateSecret(int bytes) {
  final rng = Random.secure();
  final data = List<int>.generate(bytes, (_) => rng.nextInt(256));
  return data.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

String generatePairingCode() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final rng = Random.secure();
  return List.generate(8, (_) => alphabet[rng.nextInt(alphabet.length)]).join();
}

bool _constantTimeEquals(String a, String b) {
  var diff = a.length ^ b.length;
  for (var i = 0; i < b.length; i++) {
    diff |= b.codeUnitAt(i) ^ (i < a.length ? a.codeUnitAt(i) : 0);
  }
  return diff == 0;
}

class PairedSession {
  PairedSession({
    required this.sessionId,
    required this.socket,
    required this.platform,
    required this.label,
  });

  final String sessionId;
  final WebSocket socket;
  final String platform;
  final String label;
  final DateTime connectedAt = DateTime.now();
  final Map<String, Completer<Map<String, dynamic>>> pending = {};

  Future<Map<String, dynamic>> callTool(
    String client,
    String name,
    Map<String, dynamic> arguments, {
    // A call can wait its turn or for the user to answer a question.
    Duration timeout = const Duration(seconds: 130),
  }) async {
    final requestId = generateSecret(8);
    final completer = Completer<Map<String, dynamic>>();
    pending[requestId] = completer;
    socket.add(
      jsonEncode({
        'type': 'tool_call',
        'requestId': requestId,
        'client': client,
        'name': name,
        'arguments': arguments,
      }),
    );
    try {
      return await completer.future.timeout(timeout);
    } finally {
      pending.remove(requestId);
    }
  }

  void handleToolResult(Map<String, dynamic> msg) {
    final id = msg['requestId']?.toString();
    if (id == null) return;
    final completer = pending.remove(id);
    if (completer == null || completer.isCompleted) return;
    if (msg['ok'] == true) {
      completer.complete(
        Map<String, dynamic>.from(msg['result'] as Map? ?? {}),
      );
    } else {
      completer.completeError(
        FormatException(msg['error']?.toString() ?? 'Tool execution failed'),
      );
    }
  }

  Future<void> close() async {
    for (final c in pending.values) {
      if (!c.isCompleted) {
        c.completeError(StateError('Paired session disconnected'));
      }
    }
    pending.clear();
    await socket.close(1000, 'Bridge shutdown');
  }
}

/// Loopback-only authenticated MCP bridge.
/// - WebSocket endpoint `/ws` accepts outgoing paired connections from RECedit Web / Android.
/// - HTTP MCP endpoint `/mcp` serves JSON-RPC 2.0 MCP requests authorized by Bearer token.
/// - `handleJsonRpc()` can also be driven directly from stdin/stdout (`--stdio`).
class RECeditBridgeServer {
  RECeditBridgeServer({
    Set<String>? allowedOrigins,
    String? bearerToken,
    String? pairingCode,
    Duration pairingTtl = const Duration(minutes: 5),
  }) : allowedOrigins = allowedOrigins ?? const {},
       bearerToken = bearerToken ?? generateSecret(24),
       _pairingCode = pairingCode ?? generatePairingCode(),
       _pairingExpiry = DateTime.now().add(pairingTtl);

  final Set<String> allowedOrigins;
  final String bearerToken;
  String _pairingCode;
  DateTime _pairingExpiry;
  HttpServer? _server;
  final Map<String, PairedSession> sessions = {};
  final Set<String> activeMcpClients = {};

  int? get port => _server?.port;
  String get pairingCode => _pairingCode;
  DateTime get pairingExpiry => _pairingExpiry;

  String rotatePairingCode({Duration ttl = const Duration(minutes: 5)}) {
    _pairingCode = generatePairingCode();
    _pairingExpiry = DateTime.now().add(ttl);
    return _pairingCode;
  }

  bool isAllowedOrigin(String? origin) {
    if (origin == null || origin.isEmpty) return true;
    final uri = Uri.tryParse(origin);
    if (uri == null) return false;
    if (uri.host == '127.0.0.1' || uri.host == 'localhost') return true;
    return allowedOrigins.contains(origin);
  }

  Future<void> start({int port = 8788}) async {
    if (_server != null) throw StateError('Bridge already running');
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _server!.listen(_handleHttp);
  }

  Future<void> _handleHttp(HttpRequest req) async {
    final res = req.response;
    try {
      final origin = req.headers.value('origin');
      if (!isAllowedOrigin(origin)) {
        res.statusCode = 403;
        res.write('Origin rejected');
        return;
      }

      if (req.uri.path == '/ws') {
        if (!WebSocketTransformer.isUpgradeRequest(req)) {
          res.statusCode = 400;
          res.write('WebSocket upgrade required');
          return;
        }
        final ws = await WebSocketTransformer.upgrade(req);
        _handleWebSocket(ws);
        return;
      }

      if (req.uri.path == '/health') {
        res.headers.contentType = ContentType.json;
        res.write(
          jsonEncode({
            'ok': true,
            'sessions': [
              for (final s in sessions.values)
                {
                  'sessionId': s.sessionId,
                  'platform': s.platform,
                  'label': s.label,
                },
            ],
          }),
        );
        return;
      }

      if (req.uri.path == '/mcp') {
        final auth = req.headers.value('authorization') ?? '';
        if (!_constantTimeEquals(auth, 'Bearer $bearerToken')) {
          res.statusCode = 401;
          res.headers.set('www-authenticate', 'Bearer');
          return;
        }
        if (req.method != 'POST') {
          res.statusCode = 405;
          res.headers.set('allow', 'POST');
          return;
        }
        final bytes = <int>[];
        await for (final chunk in req.timeout(const Duration(seconds: 15))) {
          if (bytes.length + chunk.length > maxPayloadBytes) {
            res.statusCode = 413;
            return;
          }
          bytes.addAll(chunk);
        }
        final packet = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        final reply = await handleJsonRpc(
          packet,
          clientName: req.headers.value('x-mcp-client') ?? 'HTTP MCP Client',
          targetSessionId: req.headers.value('x-recedit-session') ??
              req.headers.value('x-framecast-session'),
        );
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(reply));
        return;
      }

      res.statusCode = 404;
    } catch (_) {
      res.statusCode = 400;
    } finally {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  void _handleWebSocket(WebSocket ws) {
    PairedSession? paired;
    ws.listen(
      (raw) {
        try {
          final text = raw.toString();
          if (text.length > maxPayloadBytes) return;
          final msg = jsonDecode(text) as Map<String, dynamic>;
          final type = msg['type'];
          if (type == 'pair') {
            final code = (msg['code']?.toString() ?? '').trim().toUpperCase();
            if (DateTime.now().isAfter(_pairingExpiry) ||
                !_constantTimeEquals(code, _pairingCode)) {
              ws.add(
                jsonEncode({
                  'type': 'error',
                  'message': 'Invalid or expired pairing code.',
                }),
              );
              ws.close(4001, 'Invalid pairing code');
              return;
            }
            if (sessions.length >= 8) {
              ws.add(
                jsonEncode({
                  'type': 'error',
                  'message': 'Maximum paired sessions reached.',
                }),
              );
              ws.close(4002, 'Too many sessions');
              return;
            }
            final platform = (msg['platform']?.toString() ?? 'web');
            final sid = '$platform-${generateSecret(4)}';
            paired = PairedSession(
              sessionId: sid,
              socket: ws,
              platform: platform,
              label: msg['label']?.toString() ?? 'RECedit $platform',
            );
            sessions[sid] = paired!;
            ws.add(
              jsonEncode({'type': 'paired', 'sessionId': sid}),
            );
            _broadcastClients();
            return;
          }
          if (paired == null) {
            ws.close(4003, 'Not paired');
            return;
          }
          if (type == 'tool_result') {
            paired!.handleToolResult(msg);
          }
        } catch (_) {
          // Ignore malformed message safely.
        }
      },
      onDone: () {
        if (paired != null) {
          sessions.remove(paired!.sessionId);
          for (final c in paired!.pending.values) {
            if (!c.isCompleted) {
              c.completeError(StateError('Session disconnected'));
            }
          }
          paired!.pending.clear();
        }
      },
    );
  }

  void _broadcastClients() {
    final msg = jsonEncode({
      'type': 'clients',
      'clients': activeMcpClients.toList(),
    });
    for (final s in sessions.values) {
      try {
        s.socket.add(msg);
      } catch (_) {}
    }
  }

  PairedSession? _resolveSession(String? targetSessionId) {
    if (sessions.isEmpty) return null;
    if (targetSessionId != null && sessions.containsKey(targetSessionId)) {
      return sessions[targetSessionId];
    }
    return sessions.values.first;
  }

  /// The tools the app advertises, with their descriptions and arguments. The
  /// app decides: its core tools, or all of them when the user asked for that.
  Future<List<Map<String, dynamic>>> _advertisedTools(
    PairedSession session,
    String client,
  ) async {
    Future<Map<String, dynamic>> read(Map<String, dynamic> args) =>
        session.callTool(client, 'get_available_capabilities', args);
    Map<String, dynamic> caps;
    try {
      caps = await read({'includeSchemas': true});
    } on FormatException catch (e) {
      // An app from before this argument existed.
      if (!e.message.contains('Invalid arguments')) rethrow;
      caps = await read({});
    }
    final described = caps['toolList'];
    if (described is List) {
      return [for (final tool in described) Map<String, dynamic>.from(tool)];
    }
    return [
      for (final name in caps['tools'] as List? ?? const [])
        {
          'name': '$name',
          'description': 'RECedit tool forwarded to ${session.label}.',
          'inputSchema': {'type': 'object'},
        },
    ];
  }

  Future<Map<String, dynamic>> handleJsonRpc(
    Map<String, dynamic> packet, {
    String clientName = 'MCP Client',
    String? targetSessionId,
  }) async {
    final id = packet['id'];
    final method = packet['method']?.toString() ?? '';
    final params = Map<String, dynamic>.from(packet['params'] as Map? ?? {});
    activeMcpClients.add(clientName);

    if (method == 'initialize') {
      return {
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'protocolVersion': '2025-11-25',
          'capabilities': {'tools': {}},
          'serverInfo': {'name': 'RECedit MCP Bridge', 'version': '1.0.0'},
        },
      };
    }

    if (method == 'ping') {
      return {'jsonrpc': '2.0', 'id': id, 'result': {}};
    }

    if (method == 'tools/list') {
      final session = _resolveSession(targetSessionId);
      if (session == null) {
        return {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'tools': [
              {
                'name': 'bridge_status',
                'description':
                    'Returns connected RECedit sessions paired with this bridge.',
                'inputSchema': {'type': 'object', 'properties': {}},
              },
            ],
          },
        };
      }
      try {
        final tools = await _advertisedTools(session, clientName);
        return {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'tools': tools,
          },
        };
      } catch (e) {
        return {
          'jsonrpc': '2.0',
          'id': id,
          'error': {'code': -32000, 'message': e.toString()},
        };
      }
    }

    if (method == 'tools/call') {
      final name = params['name']?.toString() ?? '';
      final args = Map<String, dynamic>.from(params['arguments'] as Map? ?? {});
      if (name == 'bridge_status') {
        return {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'content': [
              {
                'type': 'text',
                'text': jsonEncode({
                  'sessions': [
                    for (final s in sessions.values)
                      {
                        'sessionId': s.sessionId,
                        'platform': s.platform,
                        'label': s.label,
                      },
                  ],
                }),
              },
            ],
          },
        };
      }
      final session = _resolveSession(targetSessionId);
      if (session == null) {
        return {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'isError': true,
            'content': [
              {
                'type': 'text',
                'text':
                    'No RECedit browser or Android session is paired. Open RECedit Settings → MCP Integration and pair with code $_pairingCode.',
              },
            ],
          },
        };
      }
      try {
        final raw = await session.callTool(clientName, name, args);
        final body = Map<String, dynamic>.from(raw);
        final images = List<dynamic>.from(body.remove('_images') ?? const []);
        return {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'isError': false,
            'content': [
              {'type': 'text', 'text': jsonEncode(body)},
              for (final img in images)
                {
                  'type': 'image',
                  'data': img['data'],
                  'mimeType': img['mimeType'],
                },
            ],
            'structuredContent': body,
          },
        };
      } catch (e) {
        return {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'isError': true,
            'content': [
              {
                'type': 'text',
                'text': e is FormatException ? e.message : e.toString(),
              },
            ],
          },
        };
      }
    }

    return {
      'jsonrpc': '2.0',
      'id': id,
      'error': {'code': -32601, 'message': 'Method not found: $method'},
    };
  }

  Future<void> revokeSession(String sessionId) async {
    final session = sessions.remove(sessionId);
    await session?.close();
  }

  Future<void> stop() async {
    for (final s in sessions.values.toList()) {
      await s.close();
    }
    sessions.clear();
    final old = _server;
    _server = null;
    await old?.close(force: true);
  }
}
