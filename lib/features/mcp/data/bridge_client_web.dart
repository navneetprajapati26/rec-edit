import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import '../domain/tools.dart';

@JS('WebSocket')
extension type _JSWebSocket._(JSObject _) implements JSObject {
  external factory _JSWebSocket(String url);
  external void send(String data);
  external void close([int code, String reason]);
  external set onopen(JSFunction? handler);
  external set onmessage(JSFunction? handler);
  external set onclose(JSFunction? handler);
  external set onerror(JSFunction? handler);
}

extension type _JSMessageEvent._(JSObject _) implements JSObject {
  external JSAny? get data;
}

/// Browser WebSocket client connecting OUT to the standalone local Dart MCP bridge.
/// Enforces loopback host check and explicit user-initiated pairing code exchange.
class McpBridgeClient {
  McpBridgeClient(this.invoke, {this.onChanged});
  final Invoke invoke;
  final void Function()? onChanged;

  _JSWebSocket? _socket;
  String status = 'Disconnected';
  String? sessionId;
  String? lastError;
  final List<String> connectedClients = [];
  bool get connected => sessionId != null;

  Future<void> connect({
    required String bridgeUrl,
    required String pairingCode,
    required String deviceLabel,
  }) async {
    await disconnect();
    lastError = null;
    status = 'Connecting…';
    onChanged?.call();
    final uri = Uri.parse(bridgeUrl);
    if (uri.host != '127.0.0.1' && uri.host != 'localhost') {
      lastError = 'Bridge URL must use loopback (127.0.0.1 or localhost).';
      status = 'Blocked';
      onChanged?.call();
      throw FormatException(lastError!);
    }
    final opened = Completer<void>();
    final ws = _JSWebSocket(bridgeUrl);
    _socket = ws;
    ws.onopen = (() {
      ws.send(
        jsonEncode({
          'type': 'pair',
          'code': pairingCode.trim(),
          'platform': 'web',
          'label': deviceLabel,
        }),
      );
    }).toJS;
    ws.onmessage = ((_JSMessageEvent event) {
      final raw = event.data?.dartify()?.toString();
      if (raw == null || !identical(ws, _socket)) return;
      unawaited(
        _handleMessage(raw).then(
          (_) {
            if (opened.isCompleted) return;
            if (sessionId != null) opened.complete();
            if (lastError != null) opened.completeError(StateError(lastError!));
          },
          onError: (Object error) {
            if (!opened.isCompleted) opened.completeError(error);
          },
        ),
      );
    }).toJS;
    ws.onclose = (() {
      if (!identical(ws, _socket)) return;
      _socket = null;
      sessionId = null;
      connectedClients.clear();
      if (status != 'Rejected') status = 'Disconnected';
      if (!opened.isCompleted) {
        opened.completeError(StateError('Bridge connection closed'));
      }
      onChanged?.call();
    }).toJS;
    ws.onerror = (() {
      lastError = 'Could not connect to local bridge. Confirm it is running and check browser local-network / mixed-content policies.';
      status = 'Failed';
      if (!opened.isCompleted) opened.completeError(StateError(lastError!));
      onChanged?.call();
    }).toJS;
    try {
      await opened.future.timeout(const Duration(seconds: 8));
    } catch (_) {
      if (identical(ws, _socket)) await disconnect();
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
        _socket?.send(
          jsonEncode({
            'type': 'tool_result',
            'requestId': requestId,
            'ok': true,
            'result': result,
          }),
        );
      } catch (e) {
        _socket?.send(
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
    if (status != 'Rejected') status = 'Disconnected';
    try {
      old?.close(1000, 'Client disconnect');
    } catch (_) {}
    if (notify) onChanged?.call();
  }
}
