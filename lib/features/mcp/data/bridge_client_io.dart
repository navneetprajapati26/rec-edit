import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../domain/tools.dart';

/// Native WebSocket client for pairing RECedit macOS/Android with a local MCP bridge.
class McpBridgeClient {
  McpBridgeClient(this.invoke, {this.onChanged});
  final Invoke invoke;
  final void Function()? onChanged;

  WebSocket? _socket;
  String status = 'Disconnected';
  String? sessionId;
  String? lastError;
  final List<String> connectedClients = [];
  bool get connected => _socket != null;

  Future<void> connect({
    required String bridgeUrl,
    required String pairingCode,
    required String deviceLabel,
  }) async {
    await disconnect();
    lastError = null;
    status = 'Connecting…';
    onChanged?.call();
    try {
      final uri = Uri.parse(bridgeUrl);
      if (uri.host != '127.0.0.1' && uri.host != 'localhost') {
        throw const FormatException(
          'Bridge URL must use loopback (127.0.0.1 or localhost).',
        );
      }
      final ws = await WebSocket.connect(bridgeUrl)
          .timeout(const Duration(seconds: 8));
      _socket = ws;
      ws.add(
        jsonEncode({
          'type': 'pair',
          'code': pairingCode.trim(),
          'platform': Platform.operatingSystem,
          'label': deviceLabel,
        }),
      );
      ws.listen(
        (raw) => unawaited(_handleMessage(raw.toString())),
        onDone: () {
          _socket = null;
          sessionId = null;
          connectedClients.clear();
          status = 'Disconnected';
          onChanged?.call();
        },
        onError: (Object err) {
          lastError = err.toString();
          _socket = null;
          status = 'Error';
          onChanged?.call();
        },
      );
    } catch (e) {
      lastError = e.toString();
      status = 'Failed';
      onChanged?.call();
      rethrow;
    }
  }

  Future<void> _handleMessage(String raw) async {
    final msg = jsonDecode(raw) as Map<String, dynamic>;
    final type = msg['type'];
    if (type == 'paired') {
      sessionId = msg['sessionId'] as String?;
      status = 'Paired · ${sessionId ?? ''}';
      onChanged?.call();
      return;
    }
    if (type == 'error') {
      lastError = msg['message'] as String? ?? 'Bridge rejected pairing.';
      status = 'Rejected';
      onChanged?.call();
      await disconnect();
      return;
    }
    if (type == 'clients') {
      connectedClients
        ..clear()
        ..addAll(List<String>.from(msg['clients'] ?? const []));
      onChanged?.call();
      return;
    }
    if (type == 'tool_call') {
      final requestId = msg['requestId'];
      final client = msg['client'] as String? ?? 'Bridge Client';
      final name = msg['name'] as String;
      final args = Map<String, dynamic>.from(msg['arguments'] as Map? ?? {});
      try {
        final result = await invoke(client, name, args);
        _socket?.add(
          jsonEncode({
            'type': 'tool_result',
            'requestId': requestId,
            'ok': true,
            'result': result,
          }),
        );
      } catch (e) {
        _socket?.add(
          jsonEncode({
            'type': 'tool_result',
            'requestId': requestId,
            'ok': false,
            'error': e is FormatException ? e.message : e.toString(),
          }),
        );
      }
    }
  }

  Future<void> disconnect({bool notify = true}) async {
    final old = _socket;
    _socket = null;
    sessionId = null;
    connectedClients.clear();
    status = 'Disconnected';
    await old?.close();
    if (notify) onChanged?.call();
  }
}
