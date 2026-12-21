import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baocode/chat/chat_models.dart';
import 'package:bao_remote/acp.dart';
import 'package:path/path.dart' as p;

/// Thrown when a requested path escapes the active workspace root.
class WorkspacePathException implements Exception {
  WorkspacePathException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Callback invoked before executing a tool call, allowing a host (such as
/// [RemoteMcpKernel]) to mirror the call to the chat UI and optionally gate it
/// behind user approval.
typedef McpToolExecutionHook =
    Future<RemoteMcpToolResult> Function(
      McpToolCallMeta meta,
      Future<RemoteMcpToolResult> Function() run,
    );

/// Metadata describing an incoming MCP tool invocation for UI mirroring.
class McpToolCallMeta {
  const McpToolCallMeta({
    required this.name,
    required this.kind,
    required this.target,
    required this.arguments,
    this.path,
    this.detail,
    this.requiresApproval = false,
    this.sessionId,
  });

  final String name;
  final ToolKind kind;
  final String target;
  final Map<String, Object?> arguments;
  final String? path;
  final String? detail;
  final bool requiresApproval;
  final String? sessionId;
}

/// Callback notified when a file is created or modified by an MCP tool.
typedef McpFileChangedCallback =
    void Function(FileChange change, {String? originalContent});

/// Sandboxed workspace tools exposed over [RemoteMcpServer].
class WorkspaceMcpTools {
  WorkspaceMcpTools({
    required String workspaceRoot,
    this.executionHook,
    this.onFileChanged,
  }) : workspaceRoot = _canonicalizeExistingOrSelf(workspaceRoot);

  final String workspaceRoot;
  final McpToolExecutionHook? executionHook;
  final McpFileChangedCallback? onFileChanged;

  static String _canonicalizeExistingOrSelf(String path) {
    final normalized = p.normalize(p.absolute(path));
    final dir = Directory(normalized);
    if (dir.existsSync()) return p.normalize(dir.resolveSymbolicLinksSync());
    return normalized;
  }

  /// Resolves [inputPath] relative to [workspaceRoot] and rejects any path
  /// that escapes [workspaceRoot] (including via `..` or symlinks).
  String resolveSafePath(String inputPath) {
    final trimmed = inputPath.trim();
    if (trimmed.isEmpty) return workspaceRoot;
    final candidate = p.isAbsolute(trimmed)
        ? p.normalize(trimmed)
        : p.normalize(p.join(workspaceRoot, trimmed));

    final resolved = _resolveWithExistingAncestor(candidate);
    if (!p.equals(workspaceRoot, resolved) &&
        !p.isWithin(workspaceRoot, resolved)) {
      throw WorkspacePathException(
        'Access denied: "$inputPath" is outside workspace root.',
      );
    }
    return resolved;
  }

  static String _resolveWithExistingAncestor(String candidate) {
    final entity = FileSystemEntity.typeSync(candidate, followLinks: false);
    if (entity != FileSystemEntityType.notFound) {
      if (entity == FileSystemEntityType.link) {
        return p.normalize(Link(candidate).resolveSymbolicLinksSync());
      }
      if (entity == FileSystemEntityType.directory) {
        return p.normalize(Directory(candidate).resolveSymbolicLinksSync());
      }
      return p.normalize(File(candidate).resolveSymbolicLinksSync());
    }
    final tail = <String>[];
    var current = candidate;
    while (true) {
      final parent = p.dirname(current);
      if (parent == current) break;
      tail.add(p.basename(current));
      current = parent;
      if (FileSystemEntity.typeSync(current, followLinks: true) ==
          FileSystemEntityType.directory) {
        final base = p.normalize(Directory(current).resolveSymbolicLinksSync());
        return p.normalize(p.joinAll([base, ...tail.reversed]));
      }
    }
    return p.normalize(candidate);
  }

  String _relative(String fullPath) =>
      p.equals(fullPath, workspaceRoot) ? '.' : p.relative(fullPath, from: workspaceRoot);

  Future<RemoteMcpToolResult> _runWithHook(
    McpToolCallMeta meta,
    Future<RemoteMcpToolResult> Function() body,
  ) {
    final hook = executionHook;
    if (hook != null) return hook(meta, body);
    return body();
  }

  List<RemoteMcpTool> buildTools() => [
    RemoteMcpTool(
      name: 'list_files',
      description: 'List files and directories inside the workspace.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'path': {'type': 'string', 'description': 'Relative path (default .)'},
          'recursive': {'type': 'boolean', 'description': 'Recurse subdirs'},
          'maxEntries': {'type': 'integer', 'description': 'Max entries (200)'},
        },
      },
      handler: (args, {sessionId}) {
        final rawPath = (args['path'] as String?) ?? '.';
        return _runWithHook(
          McpToolCallMeta(
            name: 'list_files',
            kind: ToolKind.listDir,
            target: rawPath,
            arguments: args,
            sessionId: sessionId,
          ),
          () => _listFiles(args),
        );
      },
    ),
    RemoteMcpTool(
      name: 'read_file',
      description: 'Read a text file inside the workspace.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'path': {'type': 'string'},
          'startLine': {'type': 'integer', 'description': '1-based start line'},
          'endLine': {'type': 'integer', 'description': '1-based end line'},
        },
        'required': ['path'],
      },
      handler: (args, {sessionId}) {
        final rawPath = (args['path'] as String?) ?? '';
        return _runWithHook(
          McpToolCallMeta(
            name: 'read_file',
            kind: ToolKind.read,
            target: p.basename(rawPath.isEmpty ? '.' : rawPath),
            path: rawPath,
            arguments: args,
            sessionId: sessionId,
          ),
          () => _readFile(args),
        );
      },
    ),
    RemoteMcpTool(
      name: 'grep_search',
      description: 'Search text or regex across workspace files.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'query': {'type': 'string'},
          'path': {'type': 'string'},
          'isRegex': {'type': 'boolean'},
          'maxResults': {'type': 'integer'},
        },
        'required': ['query'],
      },
      handler: (args, {sessionId}) {
        final query = (args['query'] as String?) ?? '';
        return _runWithHook(
          McpToolCallMeta(
            name: 'grep_search',
            kind: ToolKind.grep,
            target: query,
            arguments: args,
            sessionId: sessionId,
          ),
          () => _grepSearch(args),
        );
      },
    ),
    RemoteMcpTool(
      name: 'edit_file',
      description: 'Replace an exact target snippet in a workspace file.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'path': {'type': 'string'},
          'target': {'type': 'string'},
          'replacement': {'type': 'string'},
        },
        'required': ['path', 'target', 'replacement'],
      },
      handler: (args, {sessionId}) {
        final rawPath = (args['path'] as String?) ?? '';
        return _runWithHook(
          McpToolCallMeta(
            name: 'edit_file',
            kind: ToolKind.edit,
            target: p.basename(rawPath.isEmpty ? '.' : rawPath),
            path: rawPath,
            arguments: args,
            sessionId: sessionId,
          ),
          () => _editFile(args),
        );
      },
    ),
    RemoteMcpTool(
      name: 'write_file',
      description: 'Create or overwrite a file inside the workspace.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'path': {'type': 'string'},
          'content': {'type': 'string'},
          'overwrite': {'type': 'boolean'},
        },
        'required': ['path', 'content'],
      },
      handler: (args, {sessionId}) {
        final rawPath = (args['path'] as String?) ?? '';
        return _runWithHook(
          McpToolCallMeta(
            name: 'write_file',
            kind: ToolKind.edit,
            target: p.basename(rawPath.isEmpty ? '.' : rawPath),
            path: rawPath,
            arguments: args,
            sessionId: sessionId,
          ),
          () => _writeFile(args),
        );
      },
    ),
    RemoteMcpTool(
      name: 'run_command',
      description: 'Execute a shell command inside the workspace.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'command': {'type': 'string'},
          'cwd': {'type': 'string'},
          'timeoutSeconds': {'type': 'integer'},
        },
        'required': ['command'],
      },
      handler: (args, {sessionId}) {
        final command = (args['command'] as String?) ?? '';
        return _runWithHook(
          McpToolCallMeta(
            name: 'run_command',
            kind: ToolKind.command,
            target: command,
            arguments: args,
            requiresApproval: true,
            sessionId: sessionId,
          ),
          () => _runCommand(args),
        );
      },
    ),
    RemoteMcpTool(
      name: 'git_status',
      description: 'Show git working tree status (`git status --short`).',
      inputSchema: const {'type': 'object', 'properties': {}},
      handler: (args, {sessionId}) => _runWithHook(
        McpToolCallMeta(
          name: 'git_status',
          kind: ToolKind.command,
          target: 'git status --short',
          arguments: args,
          sessionId: sessionId,
        ),
        () => _runGit(const ['status', '--short']),
      ),
    ),
    RemoteMcpTool(
      name: 'git_diff',
      description: 'Show git diff for the workspace or a specific file.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'path': {'type': 'string'},
          'staged': {'type': 'boolean'},
        },
      },
      handler: (args, {sessionId}) => _runWithHook(
        McpToolCallMeta(
          name: 'git_diff',
          kind: ToolKind.command,
          target: 'git diff',
          arguments: args,
          sessionId: sessionId,
        ),
        () => _gitDiff(args),
      ),
    ),
  ];

  Future<RemoteMcpToolResult> _listFiles(Map<String, Object?> args) async {
    final target = resolveSafePath((args['path'] as String?) ?? '.');
    final recursive = args['recursive'] == true;
    final maxEntries = ((args['maxEntries'] as num?)?.toInt() ?? 200).clamp(
      1,
      1000,
    );

    final dir = Directory(target);
    if (!dir.existsSync()) {
      return RemoteMcpToolResult.text(
        'Directory not found: ${_relative(target)}',
        isError: true,
      );
    }

    final entries = <String>[];
    if (!recursive) {
      final list = dir.listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));
      for (final entity in list) {
        if (entries.length >= maxEntries) break;
        final rel = _relative(entity.path);
        entries.add(entity is Directory ? '$rel/' : rel);
      }
    } else {
      void walk(Directory current) {
        if (entries.length >= maxEntries) return;
        final list = current.listSync(followLinks: false)
          ..sort((a, b) => a.path.compareTo(b.path));
        for (final entity in list) {
          if (entries.length >= maxEntries) break;
          final name = p.basename(entity.path);
          if (name == '.git' || name == 'node_modules' || name == '.dart_tool') {
            continue;
          }
          final rel = _relative(entity.path);
          if (entity is Directory) {
            entries.add('$rel/');
            walk(entity);
          } else {
            entries.add(rel);
          }
        }
      }

      walk(dir);
    }

    return RemoteMcpToolResult.text(
      entries.isEmpty ? '(empty)' : entries.join('\n'),
    );
  }

  Future<RemoteMcpToolResult> _readFile(Map<String, Object?> args) async {
    final rawPath = args['path'];
    if (rawPath is! String || rawPath.trim().isEmpty) {
      return const RemoteMcpToolResult.text('Missing "path".', isError: true);
    }
    final fullPath = resolveSafePath(rawPath);
    final file = File(fullPath);
    if (!file.existsSync()) {
      return RemoteMcpToolResult.text(
        'File not found: ${_relative(fullPath)}',
        isError: true,
      );
    }
    final lines = await file.readAsLines();
    final total = lines.length;
    final start = ((args['startLine'] as num?)?.toInt() ?? 1).clamp(1, total + 1);
    final end = ((args['endLine'] as num?)?.toInt() ?? (start + 399)).clamp(
      start,
      total,
    );
    if (total == 0) return const RemoteMcpToolResult.text('');

    final buffer = StringBuffer();
    for (var i = start; i <= end; i++) {
      buffer.writeln('$i: ${lines[i - 1]}');
    }
    if (end < total) {
      buffer.write('... (${total - end} more lines)');
    }
    return RemoteMcpToolResult.text(buffer.toString().trimRight());
  }

  Future<RemoteMcpToolResult> _grepSearch(Map<String, Object?> args) async {
    final query = args['query'];
    if (query is! String || query.isEmpty) {
      return const RemoteMcpToolResult.text('Missing "query".', isError: true);
    }
    final base = resolveSafePath((args['path'] as String?) ?? '.');
    final isRegex = args['isRegex'] == true;
    final maxResults = ((args['maxResults'] as num?)?.toInt() ?? 100).clamp(
      1,
      500,
    );
    final pattern = isRegex ? RegExp(query) : null;
    final matches = <String>[];

    Future<void> scanFile(File file) async {
      if (matches.length >= maxResults) return;
      try {
        final bytes = await file.readAsBytes();
        if (bytes.contains(0)) return; // Skip binary files.
        final content = utf8.decode(bytes, allowMalformed: true);
        final lines = const LineSplitter().convert(content);
        final rel = _relative(file.path);
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          final hit = pattern != null
              ? pattern.hasMatch(line)
              : line.contains(query);
          if (hit) {
            matches.add('$rel:${i + 1}: $line');
            if (matches.length >= maxResults) return;
          }
        }
      } on Object {
        // Ignore unreadable files.
      }
    }

    if (FileSystemEntity.isFileSync(base)) {
      await scanFile(File(base));
    } else if (Directory(base).existsSync()) {
      Future<void> walk(Directory dir) async {
        if (matches.length >= maxResults) return;
        for (final entity in dir.listSync(followLinks: false)) {
          if (matches.length >= maxResults) return;
          final name = p.basename(entity.path);
          if (name == '.git' || name == 'node_modules' || name == '.dart_tool') {
            continue;
          }
          if (entity is Directory) {
            await walk(entity);
          } else if (entity is File) {
            await scanFile(entity);
          }
        }
      }

      await walk(Directory(base));
    } else {
      return RemoteMcpToolResult.text(
        'Path not found: ${_relative(base)}',
        isError: true,
      );
    }

    return RemoteMcpToolResult.text(
      matches.isEmpty ? 'No matches found.' : matches.join('\n'),
    );
  }

  Future<RemoteMcpToolResult> _editFile(Map<String, Object?> args) async {
    final rawPath = args['path'];
    final target = args['target'];
    final replacement = args['replacement'];
    if (rawPath is! String || target is! String || replacement is! String) {
      return const RemoteMcpToolResult.text(
        'Missing "path", "target", or "replacement".',
        isError: true,
      );
    }
    final fullPath = resolveSafePath(rawPath);
    final file = File(fullPath);
    if (!file.existsSync()) {
      return RemoteMcpToolResult.text(
        'File not found: ${_relative(fullPath)}',
        isError: true,
      );
    }
    final original = await file.readAsString();
    final first = original.indexOf(target);
    if (first == -1) {
      return RemoteMcpToolResult.text(
        'Target snippet not found in ${_relative(fullPath)}.',
        isError: true,
      );
    }
    if (original.indexOf(target, first + target.length) != -1) {
      return RemoteMcpToolResult.text(
        'Target snippet matches multiple places in ${_relative(fullPath)}; '
        'provide more surrounding context.',
        isError: true,
      );
    }
    final updated = original.replaceRange(
      first,
      first + target.length,
      replacement,
    );
    await file.writeAsString(updated);

    final oldLines = const LineSplitter().convert(target).length;
    final newLines = const LineSplitter().convert(replacement).length;
    onFileChanged?.call(
      FileChange(
        path: _relative(fullPath),
        added: newLines,
        removed: oldLines,
        kind: FileChangeKind.modified,
      ),
      originalContent: original,
    );

    return RemoteMcpToolResult.text(
      'Edited ${_relative(fullPath)} (-$oldLines / +$newLines lines).',
    );
  }

  Future<RemoteMcpToolResult> _writeFile(Map<String, Object?> args) async {
    final rawPath = args['path'];
    final content = args['content'];
    if (rawPath is! String || content is! String) {
      return const RemoteMcpToolResult.text(
        'Missing "path" or "content".',
        isError: true,
      );
    }
    final fullPath = resolveSafePath(rawPath);
    final file = File(fullPath);
    final existed = file.existsSync();
    if (existed && args['overwrite'] != true) {
      return RemoteMcpToolResult.text(
        'File already exists: ${_relative(fullPath)}. Pass overwrite: true to replace.',
        isError: true,
      );
    }
    final original = existed ? await file.readAsString() : null;
    await file.parent.create(recursive: true);
    await file.writeAsString(content);

    final lineCount = const LineSplitter().convert(content).length;
    onFileChanged?.call(
      FileChange(
        path: _relative(fullPath),
        added: lineCount,
        removed: original == null ? 0 : const LineSplitter().convert(original).length,
        kind: existed ? FileChangeKind.modified : FileChangeKind.added,
      ),
      originalContent: original,
    );

    return RemoteMcpToolResult.text(
      '${existed ? 'Updated' : 'Created'} ${_relative(fullPath)} ($lineCount lines).',
    );
  }

  Future<RemoteMcpToolResult> _runCommand(Map<String, Object?> args) async {
    final command = args['command'];
    if (command is! String || command.trim().isEmpty) {
      return const RemoteMcpToolResult.text(
        'Missing "command".',
        isError: true,
      );
    }
    final cwd = resolveSafePath((args['cwd'] as String?) ?? '.');
    final timeoutSecs = ((args['timeoutSeconds'] as num?)?.toInt() ?? 60).clamp(
      1,
      300,
    );

    final executable = Platform.isWindows ? 'pwsh' : 'sh';
    final execArgs = Platform.isWindows
        ? ['-NoProfile', '-Command', command]
        : ['-c', command];

    final process = await Process.start(
      executable,
      execArgs,
      workingDirectory: cwd,
    );

    final stdoutBuf = StringBuffer();
    final stderrBuf = StringBuffer();
    final outSub = process.stdout.transform(utf8.decoder).listen(stdoutBuf.write);
    final errSub = process.stderr.transform(utf8.decoder).listen(stderrBuf.write);

    var timedOut = false;
    final exitCode = await process.exitCode.timeout(
      Duration(seconds: timeoutSecs),
      onTimeout: () {
        timedOut = true;
        process.kill();
        return -1;
      },
    );
    await Future.wait([outSub.cancel(), errSub.cancel()]);

    final outText = stdoutBuf.toString().trimRight();
    final errText = stderrBuf.toString().trimRight();
    final summary = StringBuffer()
      ..writeln('exitCode: $exitCode${timedOut ? ' (timed out)' : ''}');
    if (outText.isNotEmpty) summary.writeln('stdout:\n$outText');
    if (errText.isNotEmpty) summary.writeln('stderr:\n$errText');

    return RemoteMcpToolResult.text(
      summary.toString().trimRight(),
      isError: timedOut || exitCode != 0,
    );
  }

  Future<RemoteMcpToolResult> _runGit(List<String> gitArgs) async {
    final result = await Process.run(
      'git',
      gitArgs,
      workingDirectory: workspaceRoot,
    );
    final out = '${result.stdout}'.trimRight();
    final err = '${result.stderr}'.trimRight();
    if (result.exitCode != 0) {
      return RemoteMcpToolResult.text(
        err.isNotEmpty ? err : 'git exited with ${result.exitCode}',
        isError: true,
      );
    }
    return RemoteMcpToolResult.text(out.isEmpty ? '(clean)' : out);
  }

  Future<RemoteMcpToolResult> _gitDiff(Map<String, Object?> args) async {
    final gitArgs = <String>['diff'];
    if (args['staged'] == true) gitArgs.add('--staged');
    final rawPath = args['path'];
    if (rawPath is String && rawPath.trim().isNotEmpty) {
      final safe = resolveSafePath(rawPath);
      gitArgs
        ..add('--')
        ..add(_relative(safe));
    }
    return _runGit(gitArgs);
  }
}
