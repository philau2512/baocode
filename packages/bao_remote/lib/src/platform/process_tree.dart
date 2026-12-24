import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'process_isolate.dart';

/// Parses `ps -eo pid=,ppid=` output and returns all descendant PIDs of
/// [rootPid] in breadth-first order (children before grandchildren), never
/// including [rootPid], PIDs <= 1, or the current process.
List<int> parseDescendantPids(int rootPid, String psOutput, {int? ownPid}) {
  final self = ownPid ?? pid;
  final childrenByParent = <int, List<int>>{};
  for (final rawLine in psOutput.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final match = RegExp(r'^(\d+)\s+(\d+)$').firstMatch(line);
    if (match == null) continue;
    final child = int.tryParse(match.group(1)!);
    final parent = int.tryParse(match.group(2)!);
    if (child == null || parent == null || child <= 1 || child == self) {
      continue;
    }
    (childrenByParent[parent] ??= []).add(child);
  }
  final result = <int>[];
  final visited = <int>{rootPid};
  final queue = <int>[rootPid];
  var head = 0;
  while (head < queue.length) {
    final current = queue[head++];
    final children = childrenByParent[current];
    if (children == null) continue;
    for (final child in children) {
      if (visited.add(child)) {
        result.add(child);
        queue.add(child);
      }
    }
  }
  return result;
}

/// Synchronously finds all descendant PIDs of [rootPid] on POSIX.
List<int> descendantPidsSync(int rootPid) {
  if (Platform.isWindows || rootPid <= 1) return const [];
  try {
    final result = Process.runSync('ps', const ['-eo', 'pid=,ppid=']);
    if (result.exitCode != 0) return const [];
    return parseDescendantPids(rootPid, '${result.stdout}');
  } on Object {
    return const [];
  }
}

/// Asynchronously finds all descendant PIDs of [rootPid] on POSIX without
/// blocking the main/UI isolate.
Future<List<int>> descendantPids(int rootPid) async {
  if (Platform.isWindows || rootPid <= 1) return const [];
  try {
    final result = await runCommandOnProcessIsolate(
      'ps',
      const ['-eo', 'pid=,ppid='],
      timeout: const Duration(seconds: 3),
    );
    if (result.exitCode != 0) return const [];
    return parseDescendantPids(rootPid, '${result.stdout}');
  } on Object {
    return const [];
  }
}

/// Whether process [targetPid] is currently alive on POSIX (always returns
/// false for invalid PIDs <= 1). Set [useIsolate] to false in headless CLI
/// daemons to avoid spawning a helper isolate during startup/shutdown.
Future<bool> isProcessAlive(int targetPid, {bool useIsolate = true}) async {
  if (targetPid <= 1) return false;
  if (Platform.isWindows) {
    try {
      final result = useIsolate
          ? await runCommandOnProcessIsolate(
              'tasklist',
              ['/FI', 'PID eq $targetPid', '/NH'],
              timeout: const Duration(seconds: 3),
            )
          : await Process.run('tasklist', ['/FI', 'PID eq $targetPid', '/NH']);
      return result.exitCode == 0 &&
          '${result.stdout}'.contains('$targetPid');
    } on Object {
      return false;
    }
  }
  try {
    final result = useIsolate
        ? await runCommandOnProcessIsolate(
            'kill',
            ['-0', '$targetPid'],
            timeout: const Duration(seconds: 2),
          )
        : await Process.run('kill', ['-0', '$targetPid']);
    return result.exitCode == 0;
  } on Object {
    return false;
  }
}

/// Returns the command line of [targetPid] on POSIX, or null when not running.
Future<String?> processCommandLine(
  int targetPid, {
  bool useIsolate = true,
}) async {
  if (Platform.isWindows || targetPid <= 1) return null;
  try {
    final result = useIsolate
        ? await runCommandOnProcessIsolate(
            'ps',
            ['-o', 'command=', '-p', '$targetPid'],
            timeout: const Duration(seconds: 2),
          )
        : await Process.run('ps', ['-o', 'command=', '-p', '$targetPid']);
    if (result.exitCode != 0) return null;
    final line = '${result.stdout}'.trim();
    return line.isEmpty ? null : line;
  } on Object {
    return null;
  }
}

/// Ends process [targetPid] and every process it started: on Windows via
/// `taskkill /T /F`, on macOS/Linux by signaling [targetPid] and all its
/// descendants so helper processes (`rust-analyzer-proc-macro-srv`, `cargo`,
/// `rustc`, `tsserver`, `jdtls` JVMs) never survive as orphans.
void killProcessTree(
  int targetPid, [
  ProcessSignal signal = ProcessSignal.sigterm,
]) {
  if (targetPid <= 1 || targetPid == pid) return;
  if (Platform.isWindows) {
    try {
      Process.runSync('taskkill', ['/T', '/F', '/PID', '$targetPid']);
    } on ProcessException {
      Process.killPid(targetPid);
    }
    return;
  }
  // Snapshot descendants before signaling the parent so reparenting to PID 1
  // cannot hide children.
  final descendants = descendantPidsSync(targetPid);
  // Signal parent first (prevents respawning), then leaves bottom-up.
  Process.killPid(targetPid, signal);
  for (var i = descendants.length - 1; i >= 0; i--) {
    Process.killPid(descendants[i], signal);
  }
}

/// Asynchronously terminates [targetPid] and its entire descendant tree
/// without blocking the isolate: polite SIGTERM first (when not [force]),
/// escalating to SIGKILL after [timeout] if any process in the tree survives.
Future<void> stopProcessTree(
  int targetPid, {
  Future<void>? exited,
  Duration timeout = const Duration(seconds: 2),
  bool force = false,
  bool useIsolate = true,
}) async {
  if (targetPid <= 1 || targetPid == pid) return;
  if (Platform.isWindows) {
    try {
      if (useIsolate) {
        await runCommandOnProcessIsolate(
          'taskkill',
          ['/T', '/F', '/PID', '$targetPid'],
          timeout: const Duration(seconds: 5),
        );
      } else {
        await Process.run('taskkill', ['/T', '/F', '/PID', '$targetPid']);
      }
    } on Object {
      Process.killPid(targetPid);
    }
    if (exited != null) {
      await exited.timeout(timeout, onTimeout: () {});
    }
    return;
  }

  final initialDescendants = useIsolate
      ? await descendantPids(targetPid)
      : descendantPidsSync(targetPid);
  final signal = force ? ProcessSignal.sigkill : ProcessSignal.sigterm;
  Process.killPid(targetPid, signal);
  for (var i = initialDescendants.length - 1; i >= 0; i--) {
    Process.killPid(initialDescendants[i], signal);
  }

  if (force) {
    if (exited != null) {
      await exited.timeout(timeout, onTimeout: () {});
    }
    return;
  }

  var rootExited = false;
  if (exited != null) {
    try {
      await exited.timeout(timeout);
      rootExited = true;
    } on TimeoutException {
      rootExited = false;
    }
  } else {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (!await isProcessAlive(targetPid, useIsolate: useIsolate)) {
        rootExited = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  // Re-check any surviving descendants (including ones spawned right before
  // SIGTERM) and escalate to SIGKILL if needed.
  final remaining = useIsolate
      ? await descendantPids(targetPid)
      : descendantPidsSync(targetPid);
  final survivors = <int>{...initialDescendants, ...remaining};
  if (!rootExited) {
    Process.killPid(targetPid, ProcessSignal.sigkill);
  }
  for (final child in survivors) {
    if (child > 1 && child != pid) {
      Process.killPid(child, ProcessSignal.sigkill);
    }
  }
  if (!rootExited && exited != null) {
    await exited.timeout(timeout, onTimeout: () {});
  }
}

/// A process as this system lists it.
typedef ProcessInfo = ({int parent, String command});

/// The process in [processes] that [rootPid] started and that runs
/// [command]: the one whose line is it, else the closest line that holds it
/// (a shell's wrapper, say). Those that another command of the session runs
/// ([besides], a background daemon started on purpose) are not it, whatever
/// the lines share. Null where none is.
int? processRunning(
  Map<int, ProcessInfo> processes,
  int rootPid,
  String command,
  List<String> besides,
) {
  final wanted = _normalize(command);
  if (wanted.isEmpty || rootPid <= 0) return null;
  final children = <int, List<int>>{};
  for (final MapEntry(key: pid, value: process) in processes.entries) {
    (children[process.parent] ??= []).add(pid);
  }
  final others = [
    for (final line in besides)
      if (_normalize(line) case final other when other.isNotEmpty) other,
  ];
  final pending = [...?children[rootPid]];
  int? closest;
  var closestLength = 0;
  while (pending.isNotEmpty) {
    final pid = pending.removeAt(0);
    final line = _normalize(processes[pid]?.command ?? '');
    pending.addAll(children[pid] ?? const []);
    if (line.isEmpty || !line.contains(wanted)) continue;
    if (others.any(line.contains)) continue;
    if (line == wanted) return pid;
    if (closest == null || line.length < closestLength) {
      closest = pid;
      closestLength = line.length;
    }
  }
  return closest;
}

/// The process [rootPid] started that runs [command], whatever shell
/// wrapped it: the one a command the agent left running in the background
/// is, to end it alone. Null where none does, or the processes cannot be
/// listed.
Future<int?> findProcessRunning(
  int rootPid,
  String command, {
  List<String> besides = const [],
}) async {
  if (_normalize(command).isEmpty || rootPid <= 0) return null;
  final processes = await _processes();
  if (processes.isEmpty) return null;
  return processRunning(processes, rootPid, command, besides);
}

/// [command], comparable across what a shell is told and what it lists:
/// case, quotes and runs of space are not what tell them apart.
String _normalize(String command) =>
    command.toLowerCase().replaceAll(RegExp(r'''[\s"'`]+'''), ' ').trim();

/// A process as this system lists it.
typedef _Process = ProcessInfo;

/// The processes running, by pid; none where they cannot be listed.
Future<Map<int, _Process>> _processes() async {
  if (Platform.isWindows) return _windowsProcesses();
  final String listing;
  try {
    final result = await Process.run('ps', [
      '-A',
      '-o',
      'pid=',
      '-o',
      'ppid=',
      '-o',
      'command=',
    ]);
    listing = '${result.stdout}';
  } on ProcessException {
    return const {};
  }
  final processes = <int, _Process>{};
  for (final line in listing.split('\n')) {
    final match = _posixLine.firstMatch(line);
    if (match == null) continue;
    processes[int.parse(match.group(1)!)] = (
      parent: int.parse(match.group(2)!),
      command: match.group(3)!,
    );
  }
  return processes;
}

final _posixLine = RegExp(r'^\s*(\d+)\s+(\d+)\s+(.*)$');

/// Through PowerShell's CIM (`wmic` has gone), one JSON for all of them.
Future<Map<int, _Process>> _windowsProcesses() async {
  const script =
      'Get-CimInstance Win32_Process | '
      'Select-Object ProcessId,ParentProcessId,CommandLine | '
      'ConvertTo-Json -Compress';
  final String listing;
  try {
    final result = await Process.run('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      script,
    ]);
    listing = '${result.stdout}';
  } on ProcessException {
    return const {};
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(listing);
  } on FormatException {
    return const {};
  }
  final processes = <int, _Process>{};
  for (final raw in switch (decoded) {
    final List<Object?> list => list,
    final Map<Object?, Object?> one => [one],
    _ => const <Object?>[],
  }) {
    if (raw is! Map) continue;
    final pid = raw['ProcessId'];
    final parent = raw['ParentProcessId'];
    if (pid is! int || parent is! int) continue;
    processes[pid] = (parent: parent, command: '${raw['CommandLine'] ?? ''}');
  }
  return processes;
}
