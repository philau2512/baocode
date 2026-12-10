import 'package:bao_remote/src/platform/process_tree.dart';
import 'package:test/test.dart';

/// A table of processes: `pid: (parent, command line)`.
Map<int, ProcessInfo> _processes(Map<int, (int, String)> table) => {
  for (final MapEntry(key: pid, value: (parent, command)) in table.entries)
    pid: (parent: parent, command: command),
};

void main() {
  test('the exact line wins, a shell\'s wrapper standing for its child', () {
    final processes = _processes({
      1: (0, 'antigravity acp'),
      2: (1, 'cmd.exe /d /s /c "npx tsc --noEmit"'),
      3: (2, 'npx tsc --noEmit'),
    });
    expect(processRunning(processes, 1, 'npx tsc --noEmit', const []), 3);
  });

  test('a daemon of the session is not taken for it', () {
    final processes = _processes({
      1: (0, 'antigravity acp'),
      2: (1, 'cmd.exe /c "npx tsc --noEmit --watch"'),
      3: (2, 'npx tsc --noEmit --watch'),
    });
    expect(
      processRunning(processes, 1, 'npx tsc --noEmit', const [
        'npx tsc --noEmit --watch',
      ]),
      isNull,
    );
    // Without the daemon said, the closest line is the daemon's own.
    expect(processRunning(processes, 1, 'npx tsc --noEmit', const []), 3);
  });

  test('the closest line that holds it, where no line is it', () {
    final processes = _processes({
      1: (0, 'antigravity acp'),
      2: (1, 'cmd.exe /c "cd C:\\PROJECTS && npm run build"'),
      3: (2, 'node build.js'),
    });
    expect(
      processRunning(
        processes,
        1,
        'cd C:\\PROJECTS && npm run build',
        const [],
      ),
      2,
    );
  });

  test('what another process started is not this one\'s', () {
    final processes = _processes({
      1: (0, 'antigravity acp'),
      2: (0, 'cmd.exe /c "npx tsc --noEmit"'),
    });
    expect(processRunning(processes, 1, 'npx tsc --noEmit', const []), isNull);
  });

  test('quoting and spacing do not tell them apart', () {
    final processes = _processes({
      1: (0, 'antigravity acp'),
      2: (1, 'cmd.exe /c "CD  C:\\PROJECTS   &&   npx   tsc --noEmit"'),
    });
    expect(
      processRunning(
        processes,
        1,
        'cd C:\\PROJECTS && npx tsc --noEmit',
        const [],
      ),
      2,
    );
  });
}
