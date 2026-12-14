import 'dart:convert';
import 'dart:io';

/// Ends process [pid] and every process it started: on Windows
/// (`taskkill /T /F`), and elsewhere [pid]'s descendants, then [pid] (a
/// killed process's children are not, and a command the agent started in
/// the background would go on unheld).
void killProcessTree(int pid, [ProcessSignal signal = ProcessSignal.sigterm]) {
  if (!Platform.isWindows) {
    for (final child in _descendantsOf(pid).reversed) {
      Process.killPid(child, signal);
    }
    Process.killPid(pid, signal);
    return;
  }
  try {
    Process.runSync('taskkill', ['/T', '/F', '/PID', '$pid']);
  } on ProcessException {
    Process.killPid(pid);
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

/// [pid]'s descendants, parents before their children; none where the
/// processes could not be listed.
List<int> _descendantsOf(int pid) {
  final String listing;
  try {
    final result = Process.runSync('ps', ['-A', '-o', 'pid=', '-o', 'ppid=']);
    listing = '${result.stdout}';
  } on ProcessException {
    return const [];
  }
  final children = <int, List<int>>{};
  for (final line in listing.split('\n')) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length < 2) continue;
    final child = int.tryParse(parts[0]);
    final parent = int.tryParse(parts[1]);
    if (child == null || parent == null) continue;
    (children[parent] ??= []).add(child);
  }
  final found = <int>[];
  final pending = [...?children[pid]];
  while (pending.isNotEmpty) {
    final next = pending.removeAt(0);
    found.add(next);
    pending.addAll(children[next] ?? const []);
  }
  return found;
}
