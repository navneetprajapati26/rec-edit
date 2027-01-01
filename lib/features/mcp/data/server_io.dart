import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_mcp/server.dart';
import 'package:flutter/services.dart';
import 'package:stream_channel/stream_channel.dart';

import '../../editor/domain/edit_model.dart';
import '../../editor/presentation/controllers/editor_controller.dart' show nativeMessage;
import '../../silence/domain/proposal.dart';
import '../domain/catalog.dart';
import '../domain/tools.dart';

Json _structuredToolError(
  Object err, {
  required String operation,
  String? projectId,
}) {
  String code = 'operation_failed';
  String message;
  String? reason;
  bool retryable = false;
  String suggestion =
      'Inspect the error details and project state before retrying.';

  if (err is FormatException) {
    message = err.message;
    final lower = message.toLowerCase();
    if (lower.startsWith('invalid arguments')) {
      // It lists argument names, so the words below must not decide.
      code = 'invalid_argument';
      suggestion = 'Use only the arguments in the tool schema.';
    } else if (lower.contains('waiting for the user')) {
      code = 'waiting_for_user';
      retryable = true;
      suggestion =
          'Ask the user to answer the question in RECedit, then retry.';
    } else if (lower.contains('permission denied') ||
        lower.contains('approval denied')) {
      code = 'permission_denied';
      suggestion =
          'Enable the required permission in RECedit MCP Settings or approve the prompt.';
    } else if (lower.contains('stale revision') || lower.contains('revision')) {
      code = 'stale_revision';
      retryable = true;
      suggestion =
          'Call get_active_project or list_timeline_clips to fetch the latest revision and retry.';
    } else if (lower.contains('editor busy') ||
        lower.contains('another request') ||
        lower.contains('analysis is running')) {
      code = 'editor_busy';
      retryable = true;
      suggestion = 'Wait for the current operation to finish and retry.';
    } else if (lower.contains('not found') || lower.contains('unknown')) {
      code = 'not_found';
      suggestion = 'Verify the ID exists in the active project.';
    } else if (lower.contains('unauthorized') ||
        lower.contains('unavailable')) {
      code = 'unauthorized_or_unavailable';
      suggestion =
          'Open the project in RECedit and confirm it is authorized for MCP.';
    } else {
      code = 'invalid_argument';
      suggestion = 'Check parameter values, ranges, and units in the tool schema.';
    }
  } else if (err is PlatformException) {
    final text = nativeMessage(err).trim();
    code = err.code.isEmpty || err.code == text
        ? 'native_error'
        : 'native_${err.code}';
    message = text.isNotEmpty
        ? text
        : 'Native media operation failed (${err.code}).';
    reason = err.details?.toString();
    retryable = false;
    suggestion =
        'Check the native error reason, media file validity, and project storage availability.';
  } else if (err is FileSystemException) {
    code = 'filesystem_error';
    message = err.message;
    reason = err.osError?.message;
    retryable = false;
    suggestion = 'Check disk space, permissions, and storage connection.';
  } else if (err is StateError) {
    code = 'invalid_state';
    message = err.message;
    retryable = false;
    suggestion = 'Refresh project state with get_active_project and retry.';
  } else if (err is ArgumentError) {
    code = 'invalid_argument';
    message = err.message?.toString() ?? err.toString();
    suggestion = 'Verify the arguments match the tool schema.';
  } else {
    message = err.toString();
    reason = err.runtimeType.toString();
  }

  return {
    'error': message,
    'code': code,
    'message': message,
    'operation': operation,
    if (reason != null && reason.isNotEmpty) 'reason': reason,
    if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
    'retryable': retryable,
    'suggestion': suggestion,
  };
}

final class _Protocol extends MCPServer with ToolsSupport, ResourcesSupport {
  final bool Function() showAllTools;

  @override
  FutureOr<ListToolsResult> listTools([ListToolsRequest? request]) async {
    final all = await super.listTools(request);
    final names = advertisedTools(showAll: showAllTools());
    final byName = {for (final tool in all.tools) tool.name: tool};
    return ListToolsResult(tools: [for (final name in names) byName[name]!]);
  }

  _Protocol(super.channel, String client, Invoke invoke, this.showAllTools)
    : super.fromStreamChannel(
        implementation: Implementation(name: 'RECedit', version: '1.0.0'),
      ) {
    for (final name in [
      'get_application_status',
      'get_active_project',
      'list_projects',
      'list_layout_presets',
      'get_available_capabilities',
      'get_timeline',
      'get_current_layout',
      'get_export_configuration',
    ]) {
      addResource(Resource(uri: 'recedit://$name', name: name), (
        request,
      ) async {
        final args = <String, dynamic>{};
        if (schema(name)['required'].contains('projectId')) {
          final current = await invoke(client, 'get_active_project', {});
          args['projectId'] = current['project']?['projectId'];
        }
        final body = await invoke(client, name, args);
        return ReadResourceResult(
          contents: [
            TextResourceContents(uri: request.uri, text: jsonEncode(body)),
          ],
        );
      });
    }
    for (final entry in descriptions.entries) {
      final name = entry.key;
      registerTool(
        Tool(
          name: name,
          description: entry.value,
          annotations: ToolAnnotations(
            readOnlyHint: isReadOnlyTool(name),
            destructiveHint: isDestructiveTool(name),
            openWorldHint: false,
            idempotentHint: isIdempotentTool(name),
          ),
          outputSchema: ObjectSchema.fromMap(responseSchema(name)),
          inputSchema: ObjectSchema.fromMap(schema(name)),
        ),
        (request) async {
          CallToolResult response(Json value, bool failed) {
            final body = Map<String, dynamic>.from(value);
            final blocks = body.remove('_images') ?? [];
            return CallToolResult(
              content: [
                TextContent(text: jsonEncode(body)),
                for (final b in blocks)
                  ImageContent(data: b['data'], mimeType: b['mimeType']),
              ],
              structuredContent: body,
              isError: failed,
            );
          }

          try {
            final args = Map<String, dynamic>.from(request.arguments ?? {});
            return response(await invoke(client, name, args), false);
          } catch (err) {
            return response(
              _structuredToolError(
                err,
                operation: name,
                projectId: request.arguments?['projectId'] as String?,
              ),
              true,
            );
          }
        },
        validateArguments: false,
      );
    }
  }
}

// One SDK stream per initialized client. Match JSON-RPC responses to HTTP POSTs.
class _Session {
  final channel = StreamChannelController<String>();
  final pending = <Object, Completer<String>>{};
  late final _Protocol protocol;
  bool initialized = false, closed = false;
  String? version;
  DateTime last = DateTime.now();
  final String name;
  _Session(this.name, Invoke invoke, bool Function() showAllTools) {
    protocol = _Protocol(channel.local, name, (c, n, a) {
      if (closed || !initialized) throw const FormatException('Session closed');
      return invoke(c, n, a);
    }, showAllTools);
    channel.foreign.stream.listen((line) {
      final id = jsonDecode(line)['id'];
      pending.remove(id)?.complete(line);
    });
  }
  Future<String> send(Json packet) async {
    final id = packet['id'];
    if (id == null) {
      channel.foreign.sink.add(jsonEncode(packet));
      return '';
    }
    if (pending.containsKey(id) || pending.length >= 32) {
      throw const FormatException('Duplicate or busy');
    }
    final reply = pending[id] = Completer<String>();
    channel.foreign.sink.add(jsonEncode(packet));
    try {
      return await reply.future.timeout(const Duration(minutes: 2));
    } finally {
      pending.remove(id);
    }
  }

  void close() {
    closed = true;
    for (final wait in pending.values) {
      wait.completeError(StateError('closed'));
    }
    pending.clear();
    channel.foreign.sink.close();
  }
}

class McpServerService {
  McpServerService(this.invoke, {bool Function()? showAllTools})
    : showAllTools = showAllTools ?? (() => false);
  final Invoke invoke;
  final bool Function() showAllTools;
  HttpServer? _http;
  final _sessions = <String, _Session>{};
  List<String> get clients => _sessions.values.map((s) => s.name).toList();
  Future<String> testConnection() async {
    if (port == null) throw StateError('Start server first');
    final test = _Session('Local diagnostics', invoke, showAllTools);
    try {
      final response = jsonDecode(
        await test.send({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'initialize',
          'params': {
            'protocolVersion': '2025-11-25',
            'capabilities': {},
            'clientInfo': {'name': 'Diagnostics', 'version': '1'},
          },
        }),
      );
      if (response['result']?['capabilities']?['tools'] == null) {
        throw StateError('Tools unavailable');
      }
      return 'Listening on port $port · in-process MCP initialization passed';
    } finally {
      test.close();
    }
  }

  void disconnect() {
    for (final s in _sessions.values) {
      s.close();
    }
    _sessions.clear();
  }

  int? get port => _http?.port;
  Future<void> start(int port, String token) async {
    if (token.length < 32 || _http != null) {
      throw StateError('Invalid server state');
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _http = server;
    server.listen((r) async {
      final res = r.response;
      try {
        if (server != _http) {
          res.statusCode = 503;
          return;
        }
        final origin = r.headers.value('origin');
        final address = '127.0.0.1:${server.port}';
        if (r.headers.value('host') != address ||
            origin != null && origin != 'http://$address') {
          res.statusCode = 403;
          return;
        }
        if (r.uri.path != '/mcp') {
          res.statusCode = 404;
          return;
        }
        final supplied = r.headers.value('authorization') ?? '';
        final expected = 'Bearer $token';
        var diff = supplied.length ^ expected.length;
        for (var i = 0; i < expected.length; i++) {
          diff |=
              expected.codeUnitAt(i) ^
              (i < supplied.length ? supplied.codeUnitAt(i) : 0);
        }
        if (diff != 0) {
          res.statusCode = 401;
          res.headers.set('www-authenticate', 'Bearer');
          return;
        }
        final sid = r.headers.value('mcp-session-id');
        if (r.method == 'DELETE') {
          final old = _sessions.remove(sid);
          old?.close();
          res.statusCode = old == null ? 404 : 204;
          return;
        }
        if (r.method != 'POST') {
          res.statusCode = 405;
          res.headers.set('allow', 'POST, DELETE');
          return;
        }
        if (r.headers.contentType?.mimeType != 'application/json') {
          res.statusCode = 415;
          return;
        }
        final bytes = <int>[];
        await for (final part in r.timeout(const Duration(seconds: 10))) {
          if (bytes.length + part.length > 131072) {
            res.statusCode = 413;
            return;
          }
          bytes.addAll(part);
        }
        if (server != _http) {
          res.statusCode = 503;
          return;
        }
        res.headers.contentType = ContentType.json;
        void fail(int code, String reason, [Object? id]) {
          res.write(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': id,
              'error': {'code': code, 'message': reason},
            }),
          );
        }

        final dynamic packet;
        try {
          packet = jsonDecode(utf8.decode(bytes));
        } catch (_) {
          fail(-32700, 'Parse error');
          return;
        }
        if (packet is! Json ||
            packet['jsonrpc'] != '2.0' ||
            packet['method'] is! String ||
            packet['params'] != null && packet['params'] is! Json) {
          fail(-32600, 'Invalid request');
          return;
        }
        final method = packet['method'], id = packet['id'];
        if (id != null && id is! String && id is! int) {
          fail(-32600, 'Invalid id');
          return;
        }
        final params = packet['params'] ?? {};
        _sessions.removeWhere((_, s) {
          if (DateTime.now().difference(s.last).inMinutes < 30) return false;
          s.close();
          return true;
        });
        var session = _sessions[sid];
        if (method == 'initialize') {
          if (sid != null ||
              id == null ||
              params['clientInfo'] is! Map ||
              params['clientInfo']['name'] is! String ||
              params['clientInfo']['version'] is! String ||
              params['capabilities'] is! Map ||
              params['protocolVersion'] is! String) {
            fail(-32602, 'Invalid initialization', id);
            return;
          }
          if (_sessions.length >= 16) {
            res.statusCode = 429;
            return;
          }
          final key = uniqueId();
          final client = (params['clientInfo']['name'] as String).replaceAll(
            RegExp('[^a-zA-Z0-9 ._-]'),
            '',
          );
          session = _sessions[key] = _Session(
            client.length <= 48 ? client : 'MCP client',
            invoke,
            showAllTools,
          );
          res.headers.set('Mcp-Session-Id', key);
        } else {
          if (session == null) {
            res.statusCode = sid == null ? 400 : 404;
            return;
          }
          final version = r.headers.value('mcp-protocol-version');
          if (version != null && version != session.version) {
            res.statusCode = 400;
            return;
          }
          if (method == 'notifications/initialized') {
            if (session.initialized || id != null || session.version == null) {
              res.statusCode = 400;
              return;
            }
            session.initialized = true;
          } else if (!session.initialized && method != 'ping') {
            fail(-32002, 'Initialize first', id);
            return;
          }
        }
        session.last = DateTime.now();
        if (method == 'tools/call' &&
            (params['name'] is! String ||
                params['arguments'] != null && params['arguments'] is! Map)) {
          fail(-32602, 'Invalid tool call', id);
          return;
        }
        if (id == null && !method.startsWith('notifications/')) {
          res.statusCode = 400;
          return;
        }
        final line = await session.send(packet);
        if (id == null) {
          res.statusCode = 202;
          return;
        }
        if (method == 'initialize') {
          session.version = jsonDecode(line)['result']?['protocolVersion'];
        }
        res.write(line);
      } catch (_) {
        res.statusCode = 400;
      } finally {
        try {
          await res.close();
        } catch (_) {}
      }
    });
  }

  Future<void> stop() async {
    final old = _http;
    _http = null;
    for (final session in _sessions.values) {
      session.close();
    }
    _sessions.clear();
    await old?.close(force: true);
  }
}
