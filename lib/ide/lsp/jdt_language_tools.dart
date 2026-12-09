import 'package:path/path.dart' as p;

import 'lsp_protocol.dart';
import 'lsp_server_definition.dart';

/// Whether [server] runs Eclipse JDT LS, including catalog variants and
/// custom launchers installed by Mason.
bool isJdtLanguageServer(LspServerDefinition server) {
  if (server.id.split('#').first == 'jdtls' || server.masonPackage == 'jdtls') {
    return true;
  }
  var command = server.command.split(RegExp(r'[/\\]')).last.toLowerCase();
  for (final suffix in const ['.cmd', '.exe', '.bat', '.js']) {
    if (command.endsWith(suffix)) {
      command = command.substring(0, command.length - suffix.length);
      break;
    }
  }
  return command == 'jdtls';
}

/// Enables JDT LS's virtual class-file contents without replacing the
/// user's other initialization options. Other servers are unchanged.
JsonMap? jdtInitializationOptions(LspServerDefinition server) {
  final options = server.initializationOptions;
  if (!isJdtLanguageServer(server)) return options;
  final extended = options?['extendedClientCapabilities'];
  return {
    ...?options,
    'extendedClientCapabilities': {
      if (extended is Map) ...extended.cast<String, Object?>(),
      'classFileContentsSupport': true,
    },
  };
}

/// The `-data` arguments giving [root]'s own JDT LS workspace, under
/// [dataDirectory]; other servers are unchanged.
///
/// Mason's launcher keeps its workspace under `%TEMP%\jdtls-<folder
/// name>`, one per workspace *name*: two projects whose folders share a name
/// share one workspace, and its index claims the other's problems. An
/// argument after the launcher's own wins (measured against the installed
/// launcher), so the ones here keep each workspace's index apart.
List<String> jdtDataArguments(
  LspServerDefinition server,
  String root,
  String dataDirectory,
) {
  if (!isJdtLanguageServer(server)) return const [];
  return [
    '-data',
    p.join(dataDirectory, 'jdtls-workspaces', _workspaceFolder(root)),
  ];
}

/// [root] as a folder name: its last segment, then a hash of the whole path
/// (case-insensitive, as Windows' paths are).
String _workspaceFolder(String root) {
  final normalized = p.normalize(root).toLowerCase();
  final name = p.basename(normalized).replaceAll(RegExp('[^a-z0-9_-]+'), '_');
  // FNV-1a: short, stable across runs and platforms.
  var hash = 0x811c9dc5;
  for (final unit in normalized.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  final digest = hash.toRadixString(16).padLeft(8, '0');
  return '${name.isEmpty ? 'workspace' : name}-$digest';
}
