import 'dart:async';
import 'dart:convert';

import 'package:baocode/chat/chat_models.dart';
import 'package:baocode/remote_mcp/claude_mcp_bridge.dart';
import 'package:baocode/remote_mcp/workspace_mcp_tools.dart';
import 'package:bao_remote/acp.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bridges initialize, tools/list, and tools/call over stdio', () async {
    final toBridge = StreamController<List<int>>();
    final fromBridge = StreamController<List<int>>();
    final seenMethods = <String>[];
    final seenMeta = <McpToolCallMeta>[];

    fromBridge.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final msg = jsonDecode(line) as Map<String, Object?>;
          final method = msg['method'] as String;
          seenMethods.add(method);
          final id = msg['id'];
          if (id == null) return;

          switch (method) {
            case 'initialize':
              toBridge.add(
                utf8.encode(
                  '${jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': {'protocolVersion': '2025-03-26'}})}\n',
                ),
              );
            case 'tools/list':
              toBridge.add(
                utf8.encode(
                  '${jsonEncode({
                    'jsonrpc': '2.0',
                    'id': id,
                    'result': {
                      'tools': [
                        {
                          'name': 'Bash',
                          'description': 'Run shell command',
                          'inputSchema': {'type': 'object'},
                        },
                        {
                          'name': 'Read',
                          'description': 'Read file',
                          'inputSchema': {'type': 'object'},
                        },
                      ],
                    },
                  })}\n',
                ),
              );
            case 'tools/call':
              final params = msg['params'] as Map<String, Object?>;
              toBridge.add(
                utf8.encode(
                  '${jsonEncode({
                    'jsonrpc': '2.0',
                    'id': id,
                    'result': {
                      'content': [
                        {'type': 'text', 'text': 'ran:${params['name']}'},
                      ],
                    },
                  })}\n',
                ),
              );
          }
        });

    final bridge = await ClaudeMcpBridge.fromStreams(
      stdoutStream: toBridge.stream,
      stdinSink: fromBridge.sink,
      executionHook: (meta, run) {
        seenMeta.add(meta);
        return run();
      },
    );

    expect(seenMethods, [
      'initialize',
      'notifications/initialized',
      'tools/list',
    ]);
    expect(bridge.tools.map((t) => t.name), ['Bash', 'Read']);

    final bashRes = await bridge.tools[0].handler({
      'command': 'git status',
    }, sessionId: 's1');
    expect(bashRes.text, 'ran:Bash');
    expect(seenMeta.single.kind, ToolKind.command);
    expect(seenMeta.single.requiresApproval, isTrue);
    expect(seenMeta.single.target, 'git status');

    final readRes = await bridge.tools[1].handler({
      'file_path': 'lib/main.dart',
    });
    expect(readRes.text, 'ran:Read');
    expect(seenMeta.last.kind, ToolKind.read);
    expect(seenMeta.last.target, 'main.dart');

    await bridge.close();
    await toBridge.close();
    await fromBridge.close();
  });
}
