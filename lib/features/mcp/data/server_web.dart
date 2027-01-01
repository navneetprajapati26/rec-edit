import '../domain/tools.dart';

/// Web implementation of McpServerService.
/// Browsers cannot bind local TCP sockets; external AI clients connect via
/// the standalone local Dart MCP bridge (tools/recedit_mcp_bridge/) paired
/// through an authenticated WebSocket session.
class McpServerService {
  McpServerService(this.invoke, {this.showAllTools});
  final Invoke invoke;
  final bool Function()? showAllTools;

  final List<String> _clients = [];
  int? get port => null;
  List<String> get clients => List.unmodifiable(_clients);

  Future<String> testConnection() async =>
      'Web uses the local Dart MCP bridge. Pair below to connect an AI client.';

  void disconnect() => _clients.clear();

  Future<void> start(int port, String token) async {
    throw UnsupportedError(
      'Browsers cannot host a local HTTP server. Pair with the Dart MCP bridge instead.',
    );
  }

  Future<void> stop() async => _clients.clear();
}
