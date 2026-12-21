import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'mcp_http_server.dart';

/// Result returned by a [RemoteMcpTool] invocation.
class RemoteMcpToolResult {
  const RemoteMcpToolResult.text(this.text, {this.isError = false});

  final String text;
  final bool isError;

  Map<String, Object?> toJson() => {
    'content': [
      {'type': 'text', 'text': text},
    ],
    if (isError) 'isError': true,
  };
}

/// Callback invoked for a `tools/call` MCP request.
typedef RemoteMcpToolHandler =
    Future<RemoteMcpToolResult> Function(
      Map<String, Object?> arguments, {
      String? sessionId,
    });

/// One tool exposed by [RemoteMcpServer].
class RemoteMcpTool {
  const RemoteMcpTool({
    required this.name,
    required this.description,
    required this.inputSchema,
    required this.handler,
  });

  final String name;
  final String description;
  final Map<String, Object?> inputSchema;
  final RemoteMcpToolHandler handler;

  Map<String, Object?> toJson() => {
    'name': name,
    'description': description,
    'inputSchema': inputSchema,
  };
}

/// Streamable HTTP MCP server for external remote clients (e.g. ChatGPT Web,
/// Claude Web, or Cursor) connecting over localhost or a tunnel.
///
/// Supports:
/// - `POST` JSON-RPC (`initialize`, `notifications/initialized`, `ping`,
///   `tools/list`, `tools/call`, and batch requests)
/// - `GET` SSE stream (`text/event-stream`) with 15s keep-alive comments
/// - `DELETE` session teardown
/// - `OPTIONS` CORS preflight
/// - Authentication via `Authorization: Bearer <token>` and/or secret path
///   `/mcp/<token>` (when [allowSecretPathAuth] is true).
class RemoteMcpServer {
  RemoteMcpServer._(
    this._server,
    this.token, {
    required this.requireAuth,
    required this.allowSecretPathAuth,
    required this.serverName,
    required this.serverVersion,
    required List<RemoteMcpTool> tools,
  }) : _tools = {for (final tool in tools) tool.name: tool} {
    _server.listen(_serve);
  }

  /// Opens a [RemoteMcpServer] bound to `127.0.0.1:[port]`.
  static Future<RemoteMcpServer> open({
    int port = 3847,
    String? token,
    bool requireAuth = true,
    bool allowSecretPathAuth = true,
    String serverName = 'baocode-remote-mcp',
    String serverVersion = '1.0.0',
    List<RemoteMcpTool> tools = const [],
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    return RemoteMcpServer._(
      server,
      token ?? McpHttpServer.newToken(),
      requireAuth: requireAuth,
      allowSecretPathAuth: allowSecretPathAuth,
      serverName: serverName,
      serverVersion: serverVersion,
      tools: tools,
    );
  }

  final HttpServer _server;
  final String token;
  bool requireAuth;
  final bool allowSecretPathAuth;
  final String serverName;
  final String serverVersion;
  final Map<String, RemoteMcpTool> _tools;
  final Map<String, _SseSession> _sseSessions = {};
  final Set<String> _sessions = {};

  int get port => _server.port;

  Uri get localUrl => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: port,
    path: requireAuth ? '/mcp/$token' : '/mcp',
  );

  void replaceTools(List<RemoteMcpTool> tools) {
    _tools
      ..clear()
      ..addEntries(tools.map((t) => MapEntry(t.name, t)));
  }

  Future<void> close() async {
    for (final sse in _sseSessions.values.toList(growable: false)) {
      await sse.close();
    }
    _sseSessions.clear();
    _sessions.clear();
    await _server.close(force: true);
  }

  bool _isAuthorized(HttpRequest request) {
    final path = request.uri.path;
    if (!requireAuth && path == '/mcp') return true;
    final bearer = request.headers.value(HttpHeaders.authorizationHeader);
    final hasBearer = bearer == 'Bearer $token';
    if (path == '/mcp') return hasBearer;
    if (path == '/mcp/$token') {
      return allowSecretPathAuth || hasBearer;
    }
    return false;
  }

  static void _applyCors(HttpResponse response) {
    response.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set('Access-Control-Allow-Methods', 'GET, POST, DELETE, OPTIONS')
      ..set(
        'Access-Control-Allow-Headers',
        'Authorization, Content-Type, Mcp-Session-Id, Accept',
      )
      ..set('Access-Control-Expose-Headers', 'Mcp-Session-Id');
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    _applyCors(response);

    if (request.method == 'OPTIONS') {
      response.statusCode = HttpStatus.noContent;
      await response.close().catchError((_) {});
      return;
    }

    final path = request.uri.path;
    if (path != '/mcp' && path != '/mcp/$token') {
      response.statusCode = HttpStatus.notFound;
      await response.close().catchError((_) {});
      return;
    }

    if (!_isAuthorized(request)) {
      response.statusCode = HttpStatus.unauthorized;
      await response.close().catchError((_) {});
      return;
    }

    if (request.method == 'GET') {
      final accept = request.headers.value(HttpHeaders.acceptHeader) ?? '';
      if (accept.contains('text/event-stream')) {
        await _handleGetSse(request);
        return;
      }
      final bytes = utf8.encode(
        jsonEncode({
          'name': serverName,
          'version': serverVersion,
          'protocolVersion': '2025-03-26',
        }),
      );
      response.statusCode = HttpStatus.ok;
      response.headers
        ..contentType = ContentType.json
        ..contentLength = bytes.length;
      response.add(bytes);
      await response.close().catchError((_) {});
      return;
    }

    if (request.method == 'HEAD') {
      response.statusCode = HttpStatus.ok;
      response.headers.contentType = ContentType.json;
      await response.close().catchError((_) {});
      return;
    }

    try {
      switch (request.method) {
        case 'POST':
          await _handlePost(request, response);
        case 'DELETE':
          final sessionId = request.headers.value('Mcp-Session-Id');
          if (sessionId != null) {
            _sessions.remove(sessionId);
            await _sseSessions.remove(sessionId)?.close();
          }
          response.statusCode = HttpStatus.ok;
        default:
          response.statusCode = HttpStatus.methodNotAllowed;
      }
    } on FormatException {
      response.statusCode = HttpStatus.badRequest;
    } on Object {
      response.statusCode = HttpStatus.internalServerError;
    } finally {
      await response.close().catchError((_) {});
    }
  }

  Future<void> _handleGetSse(HttpRequest request) async {
    final response = request.response;
    final sessionId =
        request.headers.value('Mcp-Session-Id') ?? McpHttpServer.newToken();
    _sessions.add(sessionId);

    response.statusCode = HttpStatus.ok;
    response.bufferOutput = false;
    response.headers
      ..set(HttpHeaders.contentTypeHeader, 'text/event-stream; charset=utf-8')
      ..set(HttpHeaders.cacheControlHeader, 'no-cache')
      ..set(HttpHeaders.connectionHeader, 'keep-alive')
      ..set('Mcp-Session-Id', sessionId);
    response.write(': connected\n\n');
    await response.flush().catchError((_) {});

    await _sseSessions.remove(sessionId)?.close();
    final sse = _SseSession(response);
    _sseSessions[sessionId] = sse;
    await sse.done;
    if (identical(_sseSessions[sessionId], sse)) {
      _sseSessions.remove(sessionId);
    }
  }

  Future<void> _handlePost(HttpRequest request, HttpResponse response) async {
    final rawBody = await utf8.decoder.bind(request).join();
    final decoded = jsonDecode(rawBody);
    final reqSessionId = request.headers.value('Mcp-Session-Id');

    String? newSessionId;
    Future<Map<String, Object?>?> handleOne(
      Map<String, Object?> message,
    ) async {
      final id = message['id'];
      final method = message['method'];
      if (method is! String) {
        if (id == null) return null;
        return _rpcError(id, -32600, 'Invalid Request');
      }

      if (method == 'initialize') {
        final assigned = reqSessionId ?? McpHttpServer.newToken();
        _sessions.add(assigned);
        newSessionId = assigned;
        if (id == null) return null;
        return _rpcResult(id, {
          'protocolVersion': '2025-03-26',
          'capabilities': {
            'tools': {'listChanged': false},
          },
          'serverInfo': {'name': serverName, 'version': serverVersion},
        });
      }

      if (id == null) {
        // Notification (e.g. notifications/initialized, notifications/cancelled)
        return null;
      }

      final params = (message['params'] as Map?)?.cast<String, Object?>();
      switch (method) {
        case 'ping':
          return _rpcResult(id, <String, Object?>{});
        case 'tools/list':
          return _rpcResult(id, {
            'tools': [for (final tool in _tools.values) tool.toJson()],
          });
        case 'tools/call':
          final name = params?['name'];
          final args =
              (params?['arguments'] as Map?)?.cast<String, Object?>() ??
              const <String, Object?>{};
          if (name is! String) {
            return _rpcError(id, -32602, 'Missing tool name');
          }
          final tool = _tools[name];
          if (tool == null) {
            return _rpcError(id, -32602, 'Unknown tool: $name');
          }
          try {
            final result = await tool.handler(
              args,
              sessionId: reqSessionId ?? newSessionId,
            );
            return _rpcResult(id, result.toJson());
          } on Object catch (error) {
            return _rpcResult(
              id,
              RemoteMcpToolResult.text(
                'Tool error: $error',
                isError: true,
              ).toJson(),
            );
          }
        default:
          return _rpcError(id, -32601, 'Method not found: $method');
      }
    }

    Object? reply;
    if (decoded is List) {
      final replies = <Map<String, Object?>>[];
      for (final item in decoded) {
        if (item is Map) {
          final r = await handleOne(item.cast<String, Object?>());
          if (r != null) replies.add(r);
        }
      }
      reply = replies.isEmpty ? null : replies;
    } else if (decoded is Map) {
      reply = await handleOne(decoded.cast<String, Object?>());
    } else {
      throw const FormatException('Not JSON-RPC');
    }

    final sessionHeader = newSessionId ?? reqSessionId;
    if (sessionHeader != null) {
      response.headers.set('Mcp-Session-Id', sessionHeader);
    }

    if (reply == null) {
      response.statusCode = HttpStatus.accepted;
      return;
    }

    final bytes = utf8.encode(jsonEncode(reply));
    response.headers
      ..contentType = ContentType.json
      ..contentLength = bytes.length;
    response.add(bytes);
  }

  static Map<String, Object?> _rpcResult(Object? id, Object? result) => {
    'jsonrpc': '2.0',
    'id': id,
    'result': result,
  };

  static Map<String, Object?> _rpcError(Object? id, int code, String message) =>
      {
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': code, 'message': message},
      };
}

class _SseSession {
  _SseSession(this._response) {
    _keepAlive = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_closed) return;
      try {
        _response.write(': ping\n\n');
      } on Object {
        unawaited(close());
      }
    });
    _response.done.whenComplete(close);
  }

  final HttpResponse _response;
  late final Timer _keepAlive;
  final Completer<void> _done = Completer<void>();
  bool _closed = false;

  Future<void> get done => _done.future;

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _keepAlive.cancel();
    await _response.close().catchError((_) {});
    if (!_done.isCompleted) _done.complete();
  }
}
