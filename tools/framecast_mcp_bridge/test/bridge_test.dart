import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: avoid_relative_lib_imports
import '../lib/bridge_server.dart';

void expect(bool cond, String message) {
  if (!cond) throw StateError('ASSERTION FAILED: $message');
}

Future<void> main() async {
  final bridge = FrameCastBridgeServer(
    allowedOrigins: {'https://framecast.example'},
  );
  await bridge.start(port: 0);
  final port = bridge.port!;
  try {
    // 1. Origin validation
    expect(bridge.isAllowedOrigin('http://localhost:8080'), 'localhost allowed');
    expect(bridge.isAllowedOrigin('http://127.0.0.1:3000'), 'loopback allowed');
    expect(
      bridge.isAllowedOrigin('https://framecast.example'),
      'explicit origin allowed',
    );
    expect(
      !bridge.isAllowedOrigin('https://evil.example'),
      'unauthorized origin blocked',
    );

    // 2. HTTP Bearer auth check
    final client = HttpClient();
    final badReq = await client.postUrl(Uri.parse('http://127.0.0.1:$port/mcp'));
    badReq.headers.contentType = ContentType.json;
    badReq.write(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': 'ping'}));
    final badRes = await badReq.close();
    await badRes.drain<void>();
    expect(badRes.statusCode == 401, 'unauthenticated MCP rejected with 401');

    // 3. Bad pairing code rejected
    final badWs = await WebSocket.connect('ws://127.0.0.1:$port/ws');
    final badReply = Completer<Map<String, dynamic>>();
    badWs.listen((raw) {
      if (!badReply.isCompleted) {
        badReply.complete(jsonDecode(raw.toString()) as Map<String, dynamic>);
      }
    });
    badWs.add(
      jsonEncode({
        'type': 'pair',
        'code': 'WRONGCDE',
        'platform': 'web',
        'label': 'Bad Browser',
      }),
    );
    expect((await badReply.future)['type'] == 'error', 'bad pairing rejected');
    await badWs.close();

    // 4. Valid WebSocket pairing + MCP tool call + image forwarding
    final ws = await WebSocket.connect('ws://127.0.0.1:$port/ws');
    final paired = Completer<String>();
    ws.listen((raw) {
      final msg = jsonDecode(raw.toString()) as Map<String, dynamic>;
      if (msg['type'] == 'paired') {
        paired.complete(msg['sessionId'] as String);
      } else if (msg['type'] == 'tool_call') {
        if (msg['name'] == 'get_available_capabilities') {
          ws.add(
            jsonEncode({
              'type': 'tool_result',
              'requestId': msg['requestId'],
              'ok': true,
              'result': {
                'tools': ['get_video_frame', 'get_active_project'],
              },
            }),
          );
        } else {
          ws.add(
            jsonEncode({
              'type': 'tool_result',
              'requestId': msg['requestId'],
              'ok': true,
              'result': {
                'requestedMs': msg['arguments']['timestampMs'],
                '_images': [
                  {'mimeType': 'image/png', 'data': 'iVBORw0KGgo='},
                ],
              },
            }),
          );
        }
      }
    });
    ws.add(
      jsonEncode({
        'type': 'pair',
        'code': bridge.pairingCode,
        'platform': 'web',
        'label': 'Chrome Test',
      }),
    );
    final sid = await paired.future;
    expect(sid.startsWith('web-'), 'paired session ID includes platform');

    // Call tools/list over authenticated HTTP MCP
    Future<Map<String, dynamic>> postMcp(Map<String, dynamic> body) async {
      final req = await client.postUrl(Uri.parse('http://127.0.0.1:$port/mcp'));
      req.headers.contentType = ContentType.json;
      req.headers.set('Authorization', 'Bearer ${bridge.bearerToken}');
      req.write(jsonEncode(body));
      final res = await req.close();
      expect(res.statusCode == 200, 'authorized MCP returned 200');
      final text = await utf8.decodeStream(res);
      return jsonDecode(text) as Map<String, dynamic>;
    }

    final init = await postMcp({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': {},
    });
    expect(
      init['result']['capabilities']['tools'] != null,
      'initialize advertises tools',
    );

    final list = await postMcp({
      'jsonrpc': '2.0',
      'id': 2,
      'method': 'tools/list',
    });
    expect(
      (list['result']['tools'] as List).length == 2,
      'tools/list forwards paired web tools',
    );

    final call = await postMcp({
      'jsonrpc': '2.0',
      'id': 3,
      'method': 'tools/call',
      'params': {
        'name': 'get_video_frame',
        'arguments': {'timestampMs': 500},
      },
    });
    final content = call['result']['content'] as List;
    expect(
      content.any((c) => c['type'] == 'image' && c['mimeType'] == 'image/png'),
      'image block preserved end-to-end',
    );

    client.close(force: true);
    await ws.close();
    stdout.writeln('ALL BRIDGE TESTS PASSED (origin, auth, pairing, tools/list, tools/call + image)');
  } finally {
    await bridge.stop();
  }
}
