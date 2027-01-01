import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:recedit/features/mcp/presentation/widgets/web_connection_guide.dart';

void main() {
  test('the download link names the bridge version that is packaged', () {
    final pubspec = File('tools/recedit_mcp_bridge/pubspec.yaml')
        .readAsStringSync();
    expect(pubspec, contains('version: $bridgeVersion\n'));
    expect(bridgeDownloadUrl, contains('/mcp-bridge-v$bridgeVersion/'));
    expect(bridgeDownloadUrl, endsWith('/recedit-mcp-bridge.zip'));
    expect(bridgeUnpackCommands, isNot(contains('git')));
    expect(
      File(bridgeProgram.replaceFirst('bin', 'tools/recedit_mcp_bridge/bin'))
          .existsSync(),
      isTrue,
    );
  });
}
