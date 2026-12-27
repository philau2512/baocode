import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bao_agent/bao_agent.dart' show SseDecoder;
import 'package:bao_remote/client.dart';
import 'package:bao_remote/local.dart' show runCommandOnProcessIsolate;

import '../kernel/claude_code/claude_environment.dart';
import '../remote/ssh_host.dart';
import 'mcp_probe.dart';

McpProber? get platformMcpProber => probeMcpServer;

McpProber? remoteMcpProber(Object host) =>
    (config, {cwd}) => _probeOnHost(host as SshHost, config, cwd: cwd);

/// The `initialize` request a client opens with.
final String _initialize = jsonEncode({
  'jsonrpc': '2.0',
  'id': 1,
  'method': 'initialize',
  'params': {
    'protocolVersion': '2025-06-18',
    'capabilities': <String, Object?>{},
    'clientInfo': {'name': 'BaoCode', 'version': '1.0.0'},
  },
});

/// What a client says once `initialize` is answered.
final String _initialized = jsonEncode({
  'jsonrpc': '2.0',
  'method': 'notifications/initialized',
});

const _toolsId = 2;

/// Asks for the server's tools.
final String _listTools = jsonEncode({
  'jsonrpc': '2.0',
  'id': _toolsId,
  'method': 'tools/list',
});

/// How long a server connected has to list its tools.
const _toolsTimeout = Duration(seconds: 10);

/// Asks the server [config] describes, in the login shell's environment
/// (the PATH a terminal has, where `npx` and `uvx` are).
Future<McpProbeResult> probeMcpServer(
  Map<String, Object?> config, {
  String? cwd,
  Duration timeout = mcpProbeTimeout,
}) async {
  final environment = await ClaudeEnvironment.of();
  String expand(Object? value) => expandMcpVariables('$value', environment);
  if (config['url'] case final String url) {
    return _probeRemote(
      Uri.tryParse(expand(url)),
      sse: config['type'] == 'sse',
      headers: {
        if (config['headers'] case final Map<Object?, Object?> headers)
          for (final MapEntry(:key, :value) in headers.entries)
            '$key': expand(value),
      },
      timeout: timeout,
    );
  }
  final command = config['command'];
  if (command is! String || command.trim().isEmpty) {
    return const McpProbeResult(McpProbeStatus.failed);
  }
  return _probeCommand(
    expand(command),
    [
      if (config['args'] case final List<Object?> args)
        for (final arg in args) expand(arg),
    ],
    environment: {
      ...environment,
      if (config['env'] case final Map<Object?, Object?> env)
        for (final MapEntry(:key, :value) in env.entries) '$key': expand(value),
    },
    cwd: cwd != null && Directory(cwd).existsSync() ? cwd : null,
    timeout: timeout,
  );
}

/// Asks the server [config] describes on [host] over SSH.
Future<McpProbeResult> _probeOnHost(
  SshHost host,
  Map<String, Object?> config, {
  String? cwd,
  Duration timeout = mcpProbeTimeout,
}) async {
  final envOverrides = <String, String>{
    if (config['env'] case final Map<Object?, Object?> env)
      for (final MapEntry(:key, :value) in env.entries) '$key': '$value',
  };
  String expand(Object? value) => expandMcpVariables('$value', envOverrides);
  if (config['url'] case final String url) {
    return _probeRemote(
      Uri.tryParse(expand(url)),
      sse: config['type'] == 'sse',
      headers: {
        if (config['headers'] case final Map<Object?, Object?> headers)
          for (final MapEntry(:key, :value) in headers.entries)
            '$key': expand(value),
      },
      timeout: timeout,
    );
  }
  final command = config['command'];
  if (command is! String || command.trim().isEmpty) {
    return const McpProbeResult(McpProbeStatus.failed);
  }
  final RemoteClient client;
  try {
    client = await host.ready;
  } on Object catch (error) {
    return McpProbeResult(McpProbeStatus.failed, message: '$error');
  }
  final validCwd = cwd != null && await client.stat(cwd) == 'directory'
      ? cwd
      : null;
  final RemoteProcess process;
  try {
    process = await client.start(
      expand(command),
      [
        if (config['args'] case final List<Object?> args)
          for (final arg in args) expand(arg),
      ],
      cwd: validCwd,
      environment: envOverrides.isEmpty ? null : envOverrides,
      login: true,
    );
  } on RemoteException catch (error) {
    return McpProbeResult(McpProbeStatus.failed, message: error.message);
  } on RpcClosed {
    return const McpProbeResult(
      McpProbeStatus.failed,
      message: 'SSH connection closed',
    );
  } on Object catch (error) {
    return McpProbeResult(McpProbeStatus.failed, message: '$error');
  }
  return _probeStdioProcess(
    stdout: process.stdout,
    stderr: process.stderr,
    exitCode: process.exitCode,
    writeLine: (line) => process.write(utf8.encode('$line\n')),
    stop: () async {
      unawaited(process.closeStdin().catchError((Object _) {}));
      final ended = await process.exitCode
          .timeout(const Duration(seconds: 1))
          .then((_) => true, onError: (Object _) => false);
      if (!ended) process.kill(force: true);
    },
    timeout: timeout,
  );
}

/// Starts [command] and greets it on its stdin; its answer on stdout.
Future<McpProbeResult> _probeCommand(
  String command,
  List<String> args, {
  required Map<String, String> environment,
  required String? cwd,
  required Duration timeout,
}) async {
  final Process process;
  try {
    process = await Process.start(
      command,
      args,
      environment: environment,
      workingDirectory: cwd,
      // `npx` and the like are batch files on Windows.
      runInShell: Platform.isWindows,
    );
  } on ProcessException catch (error) {
    return McpProbeResult(McpProbeStatus.failed, message: error.message);
  }
  return _probeStdioProcess(
    stdout: process.stdout,
    stderr: process.stderr,
    exitCode: process.exitCode,
    writeLine: (line) {
      process.stdin.writeln(line);
      unawaited(process.stdin.flush().catchError((Object _) {}));
    },
    stop: () => _stop(process),
    timeout: timeout,
    onInitFlush: () => unawaited(process.stdin.done.catchError((Object _) {})),
  );
}

Future<McpProbeResult> _probeStdioProcess({
  required Stream<List<int>> stdout,
  required Stream<List<int>> stderr,
  required Future<int> exitCode,
  required void Function(String line) writeLine,
  required Future<void> Function() stop,
  required Duration timeout,
  void Function()? onInitFlush,
}) async {
  final stderrTail = McpLogTail();
  final answered = Completer<McpProbeResult>();
  final listed = Completer<List<McpProbeTool>?>();
  final subscriptions = [
    stderr.transform(_consoleText).listen(stderrTail.add),
    stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) {
          if (listed.isCompleted) return;
          final Object? message;
          try {
            message = jsonDecode(line);
          } on FormatException {
            return;
          }
          if (!answered.isCompleted) {
            if (message is Map<String, Object?> && message['id'] == 1) {
              answered.complete(_answer(message));
            }
            return;
          }
          if (mcpToolsOf(message, id: _toolsId) case final tools?) {
            listed.complete(tools);
          }
        }),
  ];
  unawaited(
    exitCode.then((code) {
      // Its last words first.
      Future<void>.delayed(const Duration(milliseconds: 100), () {
        if (answered.isCompleted) return;
        answered.complete(
          McpProbeResult(
            McpProbeStatus.failed,
            exitCode: code,
            log: stderrTail.toString(),
          ),
        );
      });
    }),
  );
  writeLine(_initialize);
  onInitFlush?.call();
  var result = await answered.future.timeout(
    timeout,
    onTimeout: () => McpProbeResult(
      McpProbeStatus.failed,
      timedOut: true,
      log: stderrTail.toString(),
    ),
  );
  // Connected: its tools, for their switches; a server that does not say
  // is connected all the same.
  if (result.status == McpProbeStatus.connected) {
    try {
      writeLine(_initialized);
      writeLine(_listTools);
      result = result.withTools(
        await listed.future.timeout(_toolsTimeout, onTimeout: () => null),
      );
    } on Object {
      // Gone already.
    }
  }
  await stop();
  for (final subscription in subscriptions) {
    unawaited(subscription.cancel());
  }
  return switch (result) {
    McpProbeResult(status: McpProbeStatus.connected) => result,
    _ when result.log.isEmpty => McpProbeResult(
      result.status,
      message: result.message,
      exitCode: result.exitCode,
      timedOut: result.timedOut,
      log: stderrTail.toString(),
    ),
    _ => result,
  };
}

/// A program's console output, a line at a time: UTF-8 if it is, else in
/// the system's code page (cmd.exe's and npm's errors on a Chinese Windows
/// come in GBK), so that why it failed reads as it was said.
final StreamTransformer<List<int>, String> _consoleText =
    StreamTransformer.fromBind((bytes) async* {
      final line = BytesBuilder(copy: false);
      String text(List<int> bytes) {
        try {
          return utf8.decode(bytes);
        } on FormatException {
          return Platform.isWindows
              ? systemEncoding.decode(bytes)
              : utf8.decode(bytes, allowMalformed: true);
        }
      }

      await for (final chunk in bytes) {
        var start = 0;
        for (var i = 0; i < chunk.length; i++) {
          if (chunk[i] != 0x0A) continue;
          line.add(chunk.sublist(start, i + 1));
          start = i + 1;
          yield text(line.takeBytes());
        }
        if (start < chunk.length) line.add(chunk.sublist(start));
      }
      if (line.isNotEmpty) yield text(line.takeBytes());
    });

/// What the server says in its answer to `initialize`.
McpProbeResult _answer(Map<String, Object?> message) {
  if (message['error'] case final Map<String, Object?> error) {
    return McpProbeResult(
      McpProbeStatus.failed,
      message: '${error['message'] ?? error}',
    );
  }
  final info = switch (message['result']) {
    {'serverInfo': final Map<String, Object?> info} => info,
    _ => const <String, Object?>{},
  };
  return McpProbeResult(
    McpProbeStatus.connected,
    server: [?info['name'], ?info['version']].join(' ').trim(),
  );
}

/// Ends [process]: its input closed, which ends a server that keeps to
/// MCP; then killed, with what it started (Windows' shell's children).
Future<void> _stop(Process process) async {
  unawaited(process.stdin.close().catchError((Object _) {}));
  final ended = await process.exitCode
      .timeout(const Duration(seconds: 1))
      .then((_) => true, onError: (Object _) => false);
  if (ended) return;
  if (Platform.isWindows) {
    await runCommandOnProcessIsolate(
      'taskkill',
      ['/pid', '${process.pid}', '/T', '/F'],
      timeout: const Duration(seconds: 5),
    ).catchError((Object _) => ProcessResult(0, 1, '', ''));
  } else {
    process.kill();
  }
}

/// Greets a remote server at [url]: Streamable HTTP's POST of
/// `initialize`, or the old SSE transport's stream opened ([sse]).
Future<McpProbeResult> _probeRemote(
  Uri? url, {
  required bool sse,
  required Map<String, String> headers,
  required Duration timeout,
}) async {
  if (url == null || !url.hasScheme) {
    return const McpProbeResult(McpProbeStatus.failed);
  }
  // Through the app's proxy (see network_proxy_io.dart).
  final client = HttpClient()..connectionTimeout = timeout;
  Future<HttpClientResponse> send(String message) async {
    final request = await (sse ? client.getUrl(url) : client.postUrl(url));
    headers.forEach(request.headers.set);
    request.headers.set(
      HttpHeaders.acceptHeader,
      sse ? 'text/event-stream' : 'application/json, text/event-stream',
    );
    if (!sse) {
      // `application/json` alone, as Claude Code sends it: some servers
      // refuse it with a charset (HTTP 415).
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      final bytes = utf8.encode(message);
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    return request.close();
  }

  try {
    final response = await send(_initialize).timeout(timeout);
    final status = response.statusCode;
    if (status == HttpStatus.unauthorized || status == HttpStatus.forbidden) {
      return McpProbeResult(
        McpProbeStatus.needsAuth,
        message: 'HTTP $status ${response.reasonPhrase}'.trim(),
      );
    }
    if (status >= 300) {
      return McpProbeResult(
        McpProbeStatus.failed,
        message: 'HTTP $status ${response.reasonPhrase}'.trim(),
        log: await _errorBody(response),
      );
    }
    if (sse) return const McpProbeResult(McpProbeStatus.connected);
    final init = await _reply(response, 1).timeout(timeout);
    final result = _answer(init);
    if (result.status != McpProbeStatus.connected) return result;
    final info = init['result'];
    if (info is! Map<String, Object?>) throw const FormatException();
    final caps = info['capabilities'];
    if (caps is Map && caps.isNotEmpty && !caps.containsKey('tools')) {
      return result;
    }
    headers = {
      ...headers,
      'mcp-session-id': ?response.headers.value('mcp-session-id'),
      if (info['protocolVersion'] case final String version)
        'mcp-protocol-version': version,
    };
    return await _remoteTools(
      send,
      result,
      advertised: caps is Map && caps.containsKey('tools'),
    ).timeout(
      _toolsTimeout,
      onTimeout: () => const McpProbeResult(
        McpProbeStatus.failed,
        message: 'tools/list timed out',
      ),
    );
  } on FormatException {
    return const McpProbeResult(
      McpProbeStatus.failed,
      message: 'Invalid initialize response',
    );
  } on Object catch (error) {
    return McpProbeResult(
      McpProbeStatus.failed,
      message: error is TimeoutException ? null : '$error',
      timedOut: error is TimeoutException,
    );
  } finally {
    client.close(force: true);
  }
}

/// HTTP chunks can split a JSON object anywhere. An SSE stream, in turn,
/// can stay open after the complete event carrying the answer.
Future<Map<String, Object?>> _reply(HttpClientResponse response, int id) async {
  final text = response.transform(utf8.decoder);
  if (response.headers.contentType?.mimeType == 'text/event-stream') {
    await for (final event in text.transform(const SseDecoder())) {
      final message = event.json;
      if (message != null && message['id'] == id) return message;
    }
  } else {
    final body = jsonDecode(await text.join());
    for (final message in body is List ? body : [body]) {
      if (message is Map<String, Object?> && message['id'] == id) {
        return message;
      }
    }
  }
  throw const FormatException('Missing JSON-RPC response');
}

/// Asks for the tools in the session the server opened. Some servers list
/// tools without advertising them; for those, method not found is fine too.
Future<McpProbeResult> _remoteTools(
  Future<HttpClientResponse> Function(String) post,
  McpProbeResult result, {
  required bool advertised,
}) async {
  McpProbeResult failure(String method, int status) => McpProbeResult(
    status == HttpStatus.unauthorized || status == HttpStatus.forbidden
        ? McpProbeStatus.needsAuth
        : McpProbeStatus.failed,
    message: '$method: HTTP $status',
  );

  final notified = await post(_initialized);
  if (notified.statusCode >= 300) {
    return failure('notifications/initialized', notified.statusCode);
  }
  await notified.drain<void>();
  final response = await post(_listTools);
  if (response.statusCode >= 300) {
    return failure('tools/list', response.statusCode);
  }
  try {
    final reply = await _reply(response, _toolsId);
    if (reply['error'] case {'code': final int code}) {
      if (code == -32601 && !advertised) return result;
      return McpProbeResult(
        McpProbeStatus.failed,
        message: 'tools/list failed (code $code)',
      );
    }
    if (reply['result'] case {'tools': List()}) {
      return result.withTools(mcpToolsOf(reply, id: _toolsId));
    }
    throw const FormatException();
  } on FormatException {
    return const McpProbeResult(
      McpProbeStatus.failed,
      message: 'tools/list: invalid response',
    );
  }
}

/// Only an HTTP error log may be truncated, not a JSON-RPC response.
Future<String> _errorBody(HttpClientResponse response) async {
  final body = StringBuffer();
  try {
    await for (final chunk
        in response
            .transform(const Utf8Decoder(allowMalformed: true))
            .timeout(const Duration(seconds: 5))) {
      body.write(chunk);
      if (body.length >= 16000) break;
    }
  } on TimeoutException {
    // What came is enough.
  }
  return body.toString().trim();
}
