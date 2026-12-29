import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:recedit/features/mcp/web_connection_guide.dart';

void main() {
  test('the download link names the bridge version that is packaged', () {
    final pubspec = File('tools/framecast_mcp_bridge/pubspec.yaml')
        .readAsStringSync();
    expect(pubspec, contains('version: $bridgeVersion\n'));
    expect(bridgeDownloadUrl, contains('/mcp-bridge-v$bridgeVersion/'));
    expect(bridgeDownloadUrl, endsWith('/recedit-mcp-bridge.zip'));
    expect(bridgeUnpackCommands, isNot(contains('git')));
    expect(
      File(bridgeProgram.replaceFirst('bin', 'tools/framecast_mcp_bridge/bin'))
          .existsSync(),
      isTrue,
    );
  });
}
