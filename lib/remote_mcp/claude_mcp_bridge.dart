import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baocode/chat/chat_models.dart';
import 'package:bao_remote/acp.dart';
import 'package:path/path.dart' as p;

import 'workspace_mcp_tools.dart';

/// Bridges `claude mcp serve` (stdio JSON-RPC) into [RemoteMcpTool]s so
/// external clients (e.g. Gemini Web, ChatGPT Web) can invoke Claude Code's
/// full toolset while Baocode mirrors every call into its chat UI.
class ClaudeMcpBridge {
  ClaudeMcpBridge._({
    required Stream<List<int>> stdoutStream,
    required StreamSink<List<int>> stdinSink,
    required Future<void> Function() onClose,
    this.executionHook,
  }) : _stdin = stdinSink,
       _onClose = onClose {
    _stdoutSub = stdoutStream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onDone: _handleClosed, onError: (_) => _handleClosed());
  }

  /// Spawns `claude mcp serve` in [workspaceRoot] and performs the MCP
  /// `initialize` + `tools/list` handshake.
  static Future<ClaudeMcpBridge> start({
    required String workspaceRoot,
    McpToolExecutionHook? executionHook,
    Duration handshakeTimeout = const Duration(seconds: 15),
  }) async {
    final process = await Process.start(
      'claude',
      const ['mcp', 'serve'],
      workingDirectory: workspaceRoot,
      runInShell: Platform.isWindows,
    );
    final stderrBuf = StringBuffer();
    final errSub = process.stderr
        .transform(utf8.decoder)
        .listen(stderrBuf.write);

    final bridge = ClaudeMcpBridge._(
      stdoutStream: process.stdout,
      stdinSink: process.stdin,
      onClose: () async {
        await errSub.cancel();
        process.kill();
      },
      executionHook: executionHook,
    );

    try {
      await bridge.initialize(timeout: handshakeTimeout);
      return bridge;
    } on Object catch (error) {
      await bridge.close();
      final errText = stderrBuf.toString().trim();
      if (errText.isNotEmpty) {
        throw StateError('claude mcp serve failed: $errText ($error)');
      }
      rethrow;
    }
  }

  /// Creates a bridge over arbitrary byte streams (for unit testing).
  static Future<ClaudeMcpBridge> fromStreams({
    required Stream<List<int>> stdoutStream,
    required StreamSink<List<int>> stdinSink,
    Future<void> Function()? onClose,
    McpToolExecutionHook? executionHook,
    Duration handshakeTimeout = const Duration(seconds: 5),
  }) async {
    final bridge = ClaudeMcpBridge._(
      stdoutStream: stdoutStream,
      stdinSink: stdinSink,
      onClose: onClose ?? () async {},
      executionHook: executionHook,
    );
    await bridge.initialize(timeout: handshakeTimeout);
    return bridge;
  }

  final StreamSink<List<int>> _stdin;
  final Future<void> Function() _onClose;
  final McpToolExecutionHook? executionHook;
  late final StreamSubscription<String> _stdoutSub;

  final Map<int, Completer<Map<String, Object?>>> _pending = {};
  int _nextId = 0;
  bool _closed = false;
  List<RemoteMcpTool> _tools = const [];

  List<RemoteMcpTool> get tools => _tools;

  Future<void> initialize({
    Duration timeout = const Duration(seconds: 15),
  }) async {
    await _request(
      'initialize',
      {
        'protocolVersion': '2025-03-26',
        'capabilities': const <String, Object?>{},
        'clientInfo': const {
          'name': 'baocode-remote-mcp',
          'version': '1.0.0',
        },
      },
      timeout: timeout,
    );
    _notify('notifications/initialized', const <String, Object?>{});

    final listReply = await _request(
      'tools/list',
      const <String, Object?>{},
      timeout: timeout,
    );
    final rawTools = (listReply['tools'] as List?) ?? const [];
    _tools = [
      for (final raw in rawTools)
        if (raw is Map) _wrapTool(raw.cast<String, Object?>()),
    ];
  }

  RemoteMcpTool _wrapTool(Map<String, Object?> raw) {
    final name = raw['name'] as String? ?? 'unknown';
    final description = raw['description'] as String? ?? '';
    final schema =
        (raw['inputSchema'] as Map?)?.cast<String, Object?>() ??
        const <String, Object?>{'type': 'object', 'properties': {}};

    return RemoteMcpTool(
      name: name,
      description: description,
      inputSchema: schema,
      handler: (args, {sessionId}) {
        final meta = _metaFor(name, args, sessionId: sessionId);
        Future<RemoteMcpToolResult> forward() => _callTool(name, args);
        final hook = executionHook;
        return hook != null ? hook(meta, forward) : forward();
      },
    );
  }

  Future<RemoteMcpToolResult> _callTool(
    String name,
    Map<String, Object?> args,
  ) async {
    final result = await _request(
      'tools/call',
      {'name': name, 'arguments': args},
      timeout: const Duration(minutes: 5),
    );
    final isError = result['isError'] == true;
    final content = (result['content'] as List?) ?? const [];
    final texts = <String>[];
    for (final block in content) {
      if (block is Map && block['text'] is String) {
        texts.add(block['text'] as String);
      } else if (block is Map) {
        texts.add(jsonEncode(block));
      }
    }
    return RemoteMcpToolResult.text(
      texts.isEmpty ? jsonEncode(result) : texts.join('\n'),
      isError: isError,
    );
  }

  static McpToolCallMeta _metaFor(
    String name,
    Map<String, Object?> args, {
    String? sessionId,
  }) {
    final lower = name.toLowerCase();
    final filePath =
        (args['file_path'] ?? args['path'] ?? args['notebook_path']) as String?;
    final target = switch (lower) {
      'read' || 'view' => filePath == null ? name : p.basename(filePath),
      'edit' || 'multiedit' || 'write' || 'notebookedit' =>
        filePath == null ? name : p.basename(filePath),
      'glob' || 'ls' =>
        (args['pattern'] ?? args['path'] ?? '.') as String,
      'grep' => (args['pattern'] ?? '') as String,
      'bash' => (args['command'] ?? '') as String,
      'webfetch' || 'websearch' =>
        (args['url'] ?? args['query'] ?? name) as String,
      _ => filePath != null ? p.basename(filePath) : name,
    };
    final kind = switch (lower) {
      'read' || 'view' => ToolKind.read,
      'edit' || 'multiedit' || 'write' || 'notebookedit' => ToolKind.edit,
      'glob' || 'ls' => ToolKind.listDir,
      'grep' => ToolKind.grep,
      'bash' => ToolKind.command,
      'webfetch' || 'websearch' => ToolKind.web,
      _ => ToolKind.mcp,
    };
    return McpToolCallMeta(
      name: name,
      kind: kind,
      target: target,
      path: filePath,
      arguments: args,
      requiresApproval: lower == 'bash',
      sessionId: sessionId,
    );
  }

  Future<Map<String, Object?>> _request(
    String method,
    Map<String, Object?> params, {
    required Duration timeout,
  }) async {
    if (_closed) throw StateError('ClaudeMcpBridge is closed');
    final id = ++_nextId;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;

    _send({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params});

    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(id);
        throw TimeoutException('MCP request "$method" timed out');
      },
    );
  }

  void _notify(String method, Map<String, Object?> params) {
    if (_closed) return;
    _send({'jsonrpc': '2.0', 'method': method, 'params': params});
  }

  void _send(Map<String, Object?> message) {
    _stdin.add(utf8.encode('${jsonEncode(message)}\n'));
  }

  void _onLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return;
    Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on Object {
      return;
    }
    if (decoded is! Map) return;
    final id = decoded['id'];
    if (id is! int) return;
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return;

    final error = decoded['error'];
    if (error is Map) {
      completer.completeError(
        StateError(error['message']?.toString() ?? 'MCP error'),
      );
      return;
    }
    final result = decoded['result'];
    completer.complete(
      result is Map ? result.cast<String, Object?>() : <String, Object?>{},
    );
  }

  void _handleClosed() {
    if (_closed) return;
    _closed = true;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('claude mcp serve exited'));
      }
    }
    _pending.clear();
  }

  Future<void> close() async {
    if (_closed) return;
    _handleClosed();
    await _stdoutSub.cancel();
    await _onClose();
  }
}
