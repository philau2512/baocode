// The native debuggers: their contributions (as VS Code's
// `contributes.debuggers` shape them) and the adapter command lines their
// factory starts.

import 'package:baocode/debug/native/native_debug_adapters.dart';
import 'package:baocode/debug/service/debugger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('python runs debugpy through the configured python', () {
    final command = NativeDebugAdapterFactory.commandFor(
      {'type': 'python'},
      windows: false,
    );
    expect(command?.executable, 'python3');
    expect(command?.arguments, ['-m', 'debugpy.adapter']);

    final configured = NativeDebugAdapterFactory.commandFor(
      {'type': 'python', 'python': '/opt/venv/bin/python'},
      windows: false,
    );
    expect(configured?.executable, '/opt/venv/bin/python');
  });

  test('lldb runs lldb-dap', () {
    final command = NativeDebugAdapterFactory.commandFor(
      {'type': 'lldb'},
      windows: false,
    );
    expect(command?.executable, 'lldb-dap');
    expect(command?.arguments, isEmpty);
  });

  test('the configuration may name the adapter and its arguments', () {
    final command = NativeDebugAdapterFactory.commandFor(
      {
        'type': 'python',
        'adapter': 'dlv',
        'adapterArgs': ['dap', '--listen=127.0.0.1:0'],
      },
      windows: false,
    );
    expect(command?.executable, 'dlv');
    expect(command?.arguments, ['dap', '--listen=127.0.0.1:0']);
  });

  test('a type without a native adapter has no command', () {
    expect(
      NativeDebugAdapterFactory.commandFor({'type': 'node'}, windows: false),
      isNull,
    );
  });

  test('the contributions declare the debuggers, their languages and a '
      'starting configuration each', () {
    final registry = DebugTypeRegistry()..setExtensions(const [nativeDebuggers]);
    final python = registry.getDebugger('python');
    final lldb = registry.getDebugger('lldb');
    expect(python?.label, 'Python');
    expect(python?.languages, ['python']);
    expect(lldb?.label, 'LLDB');
    expect(lldb?.languages, containsAll(['c', 'cpp', 'rust']));
    for (final type in nativeDebugTypes) {
      final debugger = registry.getDebugger(type);
      expect(debugger, isNotNull, reason: type);
      expect(debugger?.configurationSnippets, isNull);
      final initial = debugger?.contribution['initialConfigurations'];
      expect(initial, isA<List>(), reason: type);
      expect(initial as List, isNotEmpty, reason: type);
      expect((initial.first as Map)['type'], type);
    }
  });
}
