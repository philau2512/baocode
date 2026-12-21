import 'dart:io';

import 'package:baocode/remote_mcp/workspace_mcp_tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;
  late WorkspaceMcpTools tools;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('ws_mcp_tools');
    tools = WorkspaceMcpTools(workspaceRoot: tempDir.path);
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('rejects path traversal outside workspace root', () {
    expect(
      () => tools.resolveSafePath('../outside.txt'),
      throwsA(isA<WorkspacePathException>()),
    );
    expect(
      () => tools.resolveSafePath(p.join(tempDir.parent.path, 'evil.txt')),
      throwsA(isA<WorkspacePathException>()),
    );
  });

  test('write_file, read_file, edit_file, list_files, grep_search work', () async {
    final map = {for (final t in tools.buildTools()) t.name: t};

    final writeRes = await map['write_file']!.handler({
      'path': 'lib/hello.dart',
      'content': 'void main() {\n  print("hi");\n}\n',
    });
    expect(writeRes.isError, isFalse);

    final readRes = await map['read_file']!.handler({
      'path': 'lib/hello.dart',
      'startLine': 1,
      'endLine': 2,
    });
    expect(readRes.text, contains('1: void main()'));
    expect(readRes.text, contains('2:   print("hi");'));

    final editRes = await map['edit_file']!.handler({
      'path': 'lib/hello.dart',
      'target': 'print("hi");',
      'replacement': 'print("hello mcp");',
    });
    expect(editRes.isError, isFalse);

    final grepRes = await map['grep_search']!.handler({'query': 'hello mcp'});
    expect(grepRes.text, contains('lib'));
    expect(grepRes.text, contains(':2:'));

    final listRes = await map['list_files']!.handler({'recursive': true});
    expect(listRes.text, contains('hello.dart'));
  });
}
