// Run with Dart. Reserve stdout exclusively for newline-delimited MCP messages.
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  // The FRAMECAST_ names keep client setups from before the rename working.
  final env = Platform.environment;
  final token = env['RECEDIT_TOKEN'] ?? env['FRAMECAST_TOKEN'];
  if (token == null || token.isEmpty) {
    stderr.writeln('Set RECEDIT_TOKEN.');
    exitCode = 1;
    return;
  }
  final port = int.parse(
    env['RECEDIT_PORT'] ?? env['FRAMECAST_PORT'] ?? '8787',
  );
  final uri = Uri(scheme: 'http', host: '127.0.0.1', port: port, path: '/mcp');
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  String? session, version;
  Future<String> forward(String? line) async {
    final request = await client.openUrl(line == null ? 'DELETE' : 'POST', uri);
    request.followRedirects = false;
    request.headers.set('Authorization', 'Bearer $token');
    request.headers.set('Accept', 'application/json, text/event-stream');
    if (session != null) request.headers.set('Mcp-Session-Id', session!);
    if (version != null) request.headers.set('MCP-Protocol-Version', version);
    if (line != null) {
      request.headers.contentType = ContentType.json;
      request.write(line);
    }
    final response = await request.close();
    if (response.statusCode >= 300) {
      throw HttpException('RECedit HTTP ${response.statusCode}');
    }
    session = response.headers.value('mcp-session-id') ?? session;
    return response.transform(utf8.decoder).join();
  }

  try {
    await for (final line
        in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.isEmpty) continue;
      final reply = await forward(line);
      if (reply.isNotEmpty) {
        if (jsonDecode(line)['method'] == 'initialize') {
          version = jsonDecode(reply)['result']?['protocolVersion'];
        }
        stdout.writeln(reply);
      }
    }
    if (session != null) await forward(null);
  } catch (_) {
    stderr.writeln(
      'RECedit connection failed. Check server, token and port.',
    );
    exitCode = 1;
  } finally {
    client.close(force: true);
  }
}
