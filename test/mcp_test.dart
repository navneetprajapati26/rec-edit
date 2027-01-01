import 'dart:io';

import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/stdio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/mcp/data/server.dart';
import 'package:recedit/features/mcp/domain/catalog.dart';
import 'package:recedit/features/mcp/domain/tools.dart';
import 'package:recedit/features/silence/domain/proposal.dart';

void main() {
  test('overlap, existing edits, exclusion, stale revision and undo', () {
    final base = Timeline([
      [0, 1000],
      [4000, 7000],
    ]);
    final proposal = EditProposal('one', 1, base, [
      [500, 1200],
      [900, 2000],
      [3000, 3500],
    ], {});
    expect(proposal.retained, [
      [0, 500],
      [5000, 6000],
      [6500, 7000],
    ]);
    proposal.excluded.add(1);
    expect(proposal.after, 2500);
    expect(() => proposal.check('one', 2), throwsFormatException);
    expect(
      () => EditProposal('one', 1, base, [
        [0, 4000],
      ], {}),
      throwsFormatException,
    );
    final history = EditHistory({'ranges': base.ranges});
    history.change((v) => v['ranges'] = proposal.retained);
    history.undo();
    expect(history.value['ranges'], base.ranges);
    history.redo();
    expect(history.value['ranges'], proposal.retained);
    expect(
      () => validate({
        'projectId': 'x',
        'ranges': [
          {'start': -1, 'end': 2},
        ],
      }, schema('remove_ranges')),
      throwsFormatException,
    );
  });
  test(
    'SDK client via real stdio bridge, HTTP authorization, discovery and stop',
    () async {
      final token = uniqueId();
      var showAll = false;
      final server = McpServerService((client, name, args) async {
        validate(args, schema(name));
        if (name == 'get_video_frame') {
          return {
            '_images': [
              {
                'mimeType': 'image/png',
                'data': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAFgQIAaNf04gAAAABJRU5ErkJggg==',
              },
            ],
          };
        }
        return {'tool': name, 'client': client};
      }, showAllTools: () => showAll);
      await server.start(0, token);
      addTearDown(server.stop);
      final port = server.port!;
      final other = McpServerService(server.invoke);
      await expectLater(
        other.start(port, token),
        throwsA(isA<SocketException>()),
      );
      final http = HttpClient();
      Future<int> status(String? credential, String? origin) async {
        final req = await http.getUrl(Uri.parse('http://127.0.0.1:$port/mcp'));
        if (credential != null) {
          req.headers.set('Authorization', 'Bearer $credential');
        }
        if (origin != null) req.headers.set('Origin', origin);
        final response = await req.close();
        await response.drain<void>();
        return response.statusCode;
      }

      expect(await status(null, null), 401);
      expect(await status('bad', null), 401);
      expect(await status(token, 'https://other.example'), 403);
      expect(await status(token, null), 405);
      http.close();
      final process = await Process.start(
        'dart',
        ['tool/recedit_stdio.dart'],
        environment: {'RECEDIT_PORT': '$port', 'RECEDIT_TOKEN': token},
      );
      addTearDown(() => process.kill());
      process.stderr.listen((b) => stderr.add(b));
      final client = MCPClient(Implementation(name: 'test', version: '1'));
      final connection = client.connectServer(
        stdioChannel(input: process.stdout, output: process.stdin),
      );
      final result = await connection
          .initialize(
            InitializeRequest(
              protocolVersion: ProtocolVersion.latestSupported,
              capabilities: client.capabilities,
              clientInfo: client.implementation,
            ),
          )
          .timeout(const Duration(seconds: 8));
      expect(result.capabilities.tools, isNotNull);
      connection.notifyInitialized();
      final core = (await connection.listTools(ListToolsRequest())).tools;
      expect(core.map((t) => t.name), coreTools);
      final hints = {for (final t in core) t.name: t.toolAnnotations};
      expect(hints['validate_timeline']?.readOnlyHint, true);
      expect(hints['find_tools']?.readOnlyHint, true);
      expect(hints['call_tool']?.readOnlyHint, false);
      showAll = true;
      final all = (await connection.listTools(ListToolsRequest())).tools;
      expect(all.length, descriptions.length);
      expect(
        [
          for (final t in all)
            if (t.toolAnnotations?.destructiveHint == true) t.name,
        ],
        unorderedEquals([
          'call_tool',
          'clear_project_thumbnail',
          'delete_asset',
          'delete_asset_folder',
          'delete_track',
        ]),
      );
      final call = await connection.callTool(
        CallToolRequest(name: 'list_projects', arguments: {}),
      );
      expect(call.structuredContent?['client'], 'test');
      final frame = await connection.callTool(
        CallToolRequest(
          name: 'get_video_frame',
          arguments: {'projectId': 'fixture', 'timestampMs': 100},
        ),
      );
      expect((frame.content.last as dynamic)['type'], 'image');
      expect((frame.content.last as dynamic)['mimeType'], 'image/png');
      expect(
        (await connection.callTool(
          CallToolRequest(name: 'trim_video', arguments: {}),
        )).isError,
        true,
      );
      await connection.shutdown();
      await server.stop();
      expect(server.port, isNull);
      await server.start(port, uniqueId());
    },
  );
}
