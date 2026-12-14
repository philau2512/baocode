// Built-in debuggers for adapters that speak DAP on their stdio: debugpy for
// Python, lldb-dap for C, C++, Rust and Objective-C. BaoCode starts the
// adapter itself, so debugging needs no extension to run (docs/extensions.md).
//
// A launch configuration may name the adapter itself: `"adapter"` (a path, or
// a name looked up on PATH) and `"adapterArgs"`, for a type served here or
// any other stdio adapter.

import 'dart:io';

import '../common/debug_types.dart';
import '../service/debugger.dart';
import '../session/debug_adapter.dart';
import '../session/debug_session.dart';
import '../session/stream_debug_adapter.dart';

/// The id the built-in debuggers are contributed under.
const nativeDebuggersId = 'baocode.native-debuggers';

/// The debug types [NativeDebugAdapterFactory] serves.
const nativeDebugTypes = ['python', 'lldb'];

/// The debuggers BaoCode brings, as VS Code's `contributes.debuggers` have
/// them: the languages their breakpoints take and a starting configuration
/// each.
const nativeDebuggers = DebuggerExtension(
  id: nativeDebuggersId,
  isBuiltin: true,
  debuggers: [
    {
      'type': 'python',
      'label': 'Python',
      'languages': ['python'],
      'initialConfigurations': [
        {
          'name': 'Python: Current File',
          'type': 'python',
          'request': 'launch',
          'program': r'${file}',
          'console': 'integratedTerminal',
          'justMyCode': true,
        },
      ],
    },
    {
      'type': 'lldb',
      'label': 'LLDB',
      'languages': ['c', 'cpp', 'rust', 'objective-c'],
      'initialConfigurations': [
        {
          'name': 'LLDB: Launch',
          'type': 'lldb',
          'request': 'launch',
          'program': r'${workspaceFolder}/a.out',
        },
      ],
    },
  ],
  breakpoints: [
    {'language': 'python'},
    {'language': 'c'},
    {'language': 'cpp'},
    {'language': 'rust'},
    {'language': 'objective-c'},
  ],
);

/// A debug adapter's command line.
typedef NativeAdapterCommand = ({String executable, List<String> arguments});

/// Makes adapters for [nativeDebugTypes], as processes on their stdio
/// (`ExecutableDebugAdapter` without an extension host).
class NativeDebugAdapterFactory implements DebugAdapterFactory {
  const NativeDebugAdapterFactory();

  @override
  DebugAdapterTransport createDebugAdapter(DebugSession session) {
    final configuration = session.configuration;
    final command = commandFor(configuration);
    if (command == null) {
      throw StateError(
        "No native debug adapter for '${configuration.str('type')}'",
      );
    }
    return StdioDebugAdapterTransport(
      command.executable,
      command.arguments,
      workingDirectory: configuration.str('cwd'),
      environment: switch (configuration['env']) {
        final Map<Object?, Object?> env => {
          for (final MapEntry(:key, :value) in env.entries)
            if (key is String && value != null) key: '$value',
        },
        _ => null,
      },
    );
  }

  @override
  Future<Json> substituteVariables(
    DebugWorkspaceFolder? folder,
    Json config,
  ) async => config;

  /// Nothing is run in a terminal by the adapter's factory: the adapter
  /// launches the program itself.
  @override
  Future<int?> runInTerminal(Json args, String sessionId) async => null;

  /// The command [configuration]'s type runs: `adapter`/`adapterArgs` when
  /// it names them, else the type's default (debugpy for `python`,
  /// `lldb-dap` for `lldb`). Null for a type without a native adapter.
  static NativeAdapterCommand? commandFor(
    Json configuration, {
    bool? windows,
  }) {
    final args = switch (configuration['adapterArgs']) {
      final List<Object?> list => [
        for (final arg in list)
          if (arg is String) arg,
      ],
      _ => const <String>[],
    };
    final adapter = configuration.str('adapter');
    if (adapter != null && adapter.isNotEmpty) {
      return (executable: adapter, arguments: args);
    }
    switch (configuration.str('type')?.toLowerCase()) {
      case 'python':
        final python = configuration.str('python');
        return (
          executable:
              python ??
              ((windows ?? Platform.isWindows) ? 'python' : 'python3'),
          arguments: [...args, '-m', 'debugpy.adapter'],
        );
      case 'lldb':
        return (executable: 'lldb-dap', arguments: args);
      default:
        return null;
    }
  }
}
