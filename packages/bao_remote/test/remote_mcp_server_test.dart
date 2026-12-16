import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bao_remote/acp.dart';
import 'package:test/test.dart';

void main() {
  late HttpClient client;
  RemoteMcpServer? server;

  setUp(() {
    client = HttpClient();
  });

  tearDown(() async {
    await server?.close();
    server = null;
    client.close(force: true);
  });

  Future<({int status, Map<String, String> headers, String body})> send(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    Object? jsonBody,
  }) async {
    final req = await client.openUrl(method, uri);
    headers.forEach(req.headers.set);
    if (jsonBody != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(jsonBody));
    }
    final res = await req.close();
    final body = await utf8.decoder.bind(res).join();
    final outHeaders = <String, String>{};
    res.headers.forEach((name, values) {
      outHeaders[name.toLowerCase()] = values.join(',');
    });
    return (status: res.statusCode, headers: outHeaders, body: body);
  }

  test('handles CORS preflight, auth, initialize, tools/list, tools/call', () async {
    String? seenSession;
    server = await RemoteMcpServer.open(
      port: 0,
      token: 'secret-tok',
      tools: [
        RemoteMcpTool(
          name: 'echo',
          description: 'Echoes input text',
          inputSchema: const {
            'type': 'object',
            'properties': {
              'text': {'type': 'string'},
            },
            'required': ['text'],
          },
          handler: (args, {sessionId}) async {
            seenSession = sessionId;
            return RemoteMcpToolResult.text('echo:${args['text']}');
          },
        ),
      ],
    );

    final baseUri = server!.localUrl;
    final mcpNoSecretPath = baseUri.replace(path: '/mcp');

    // OPTIONS CORS
    final preflight = await send('OPTIONS', baseUri);
    expect(preflight.status, HttpStatus.noContent);
    expect(preflight.headers['access-control-allow-origin'], '*');

    // Unauthorized without bearer on /mcp
    final unauth = await send(
      'POST',
      mcpNoSecretPath,
      jsonBody: {'jsonrpc': '2.0', 'id': 1, 'method': 'ping'},
    );
    expect(unauth.status, HttpStatus.unauthorized);

    // Initialize on secret path
    final init = await send(
      'POST',
      baseUri,
      jsonBody: {'jsonrpc': '2.0', 'id': 1, 'method': 'initialize'},
    );
    expect(init.status, HttpStatus.ok);
    final sessionId = init.headers['mcp-session-id'];
    expect(sessionId, isNotNull);
    final initJson = jsonDecode(init.body) as Map<String, Object?>;
    expect((initJson['result'] as Map)['protocolVersion'], '2025-03-26');

    // Notification returns 202
    final notif = await send(
      'POST',
      baseUri,
      headers: {'Mcp-Session-Id': sessionId!},
      jsonBody: {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
    );
    expect(notif.status, HttpStatus.accepted);

    // tools/list via Bearer on /mcp
    final list = await send(
      'POST',
      mcpNoSecretPath,
      headers: {
        'Authorization': 'Bearer secret-tok',
        'Mcp-Session-Id': sessionId,
      },
      jsonBody: {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
    );
    expect(list.status, HttpStatus.ok);
    final listJson = jsonDecode(list.body) as Map<String, Object?>;
    final tools = (listJson['result'] as Map)['tools'] as List;
    expect(tools.single['name'], 'echo');

    // tools/call
    final call = await send(
      'POST',
      baseUri,
      headers: {'Mcp-Session-Id': sessionId},
      jsonBody: {
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'tools/call',
        'params': {
          'name': 'echo',
          'arguments': {'text': 'hello'},
        },
      },
    );
    expect(call.status, HttpStatus.ok);
    expect(seenSession, sessionId);
    final callJson = jsonDecode(call.body) as Map<String, Object?>;
    final content = (callJson['result'] as Map)['content'] as List;
    expect(content.single['text'], 'echo:hello');

    // GET SSE stream connects and receives initial comment
    final sseReq = await client.getUrl(baseUri);
    sseReq.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
    sseReq.headers.set('Mcp-Session-Id', sessionId);
    final sseRes = await sseReq.close();
    expect(sseRes.statusCode, HttpStatus.ok);
    expect(sseRes.headers.contentType?.mimeType, 'text/event-stream');
    final firstChunk = await utf8.decoder.bind(sseRes).first;
    expect(firstChunk, contains(': connected'));

    // DELETE closes session
    final del = await send(
      'DELETE',
      baseUri,
      headers: {'Mcp-Session-Id': sessionId},
    );
    expect(del.status, HttpStatus.ok);
  });

  test('requires bearer token when allowSecretPathAuth is false', () async {
    server = await RemoteMcpServer.open(
      port: 0,
      token: 'tok2',
      allowSecretPathAuth: false,
    );
    final res = await send(
      'POST',
      server!.localUrl,
      jsonBody: {'jsonrpc': '2.0', 'id': 1, 'method': 'ping'},
    );
    expect(res.status, HttpStatus.unauthorized);
  });

  test('allows clean /mcp without token when requireAuth is false', () async {
    server = await RemoteMcpServer.open(
      port: 0,
      token: 'tok3',
      requireAuth: false,
    );
    expect(server!.localUrl.path, '/mcp');
    final res = await send(
      'POST',
      server!.localUrl,
      jsonBody: {'jsonrpc': '2.0', 'id': 1, 'method': 'ping'},
    );
    expect(res.status, HttpStatus.ok);

    final headRes = await send('HEAD', server!.localUrl);
    expect(headRes.status, HttpStatus.ok);

    final plainGetRes = await send('GET', server!.localUrl);
    expect(plainGetRes.status, HttpStatus.ok);
    expect(jsonDecode(plainGetRes.body)['name'], 'baocode-remote-mcp');
  });
}
