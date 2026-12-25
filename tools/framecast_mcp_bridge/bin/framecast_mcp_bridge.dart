import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: avoid_relative_lib_imports
import '../lib/bridge_server.dart';

Future<void> main(List<String> args) async {
  var port = 8788;
  var stdio = false;
  final allowedOrigins = <String>{};

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--port':
        if (i + 1 < args.length) port = int.parse(args[++i]);
      case '--stdio':
        stdio = true;
      case '--allow-origin':
        if (i + 1 < args.length) allowedOrigins.add(args[++i]);
      case '--help':
        stderr.writeln(
          'Usage: dart run bin/framecast_mcp_bridge.dart [--port 8788] [--stdio] [--allow-origin https://app.example]',
        );
        return;
    }
  }

  final bridge = FrameCastBridgeServer(allowedOrigins: allowedOrigins);
  await bridge.start(port: port);

  final log = stderr;
  log.writeln('FrameCast MCP Bridge running (loopback only)');
  log.writeln('  WebSocket pairing URL : ws://127.0.0.1:${bridge.port}/ws');
  log.writeln('  One-time pairing code : ${bridge.pairingCode} (expires in 5m)');
  log.writeln('  HTTP MCP endpoint     : http://127.0.0.1:${bridge.port}/mcp');
  log.writeln('  MCP Bearer token      : ${bridge.bearerToken}');

  ProcessSignal.sigint.watch().listen((_) async {
    await bridge.stop();
    exit(0);
  });

  if (stdio) {
    await for (final line
        in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.trim().isEmpty) continue;
      final packet = jsonDecode(line) as Map<String, dynamic>;
      if (packet['id'] == null) continue;
      final reply = await bridge.handleJsonRpc(packet, clientName: 'stdio');
      stdout.writeln(jsonEncode(reply));
    }
    await bridge.stop();
  }
}
