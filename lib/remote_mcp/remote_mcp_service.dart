import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bao_remote/acp.dart';
import 'package:flutter/foundation.dart';

import '../settings/user_settings.dart';
import '../workspace/workspace.dart';
import 'claude_mcp_bridge.dart';
import 'remote_mcp_kernel.dart';
import 'workspace_mcp_tools.dart';

enum RemoteMcpStatus { stopped, starting, running, error }

enum RemoteTunnelProvider { cloudflared, ngrok }

enum RemoteMcpToolSource { claudeCli, builtin }

/// Manages the lifecycle of Baocode's [RemoteMcpServer], its live
/// [RemoteMcpKernel] chat mirror, and optional `cloudflared` / `ngrok` tunnel.
class RemoteMcpService extends ChangeNotifier {
  RemoteMcpService({
    UserSettings? settings,
    void Function(AgentThread thread)? onOpenThread,
  }) : _settings = settings,
       _onOpenThread = onOpenThread {
    _loadFromSettings();
  }

  static const portSettingKey = 'remoteMcp.port';
  static const tokenSettingKey = 'remoteMcp.token';
  static const requireAuthSettingKey = 'remoteMcp.requireAuth';
  static const approvalSettingKey = 'remoteMcp.requireShellApproval';
  static const toolSourceSettingKey = 'remoteMcp.toolSource';
  static const tunnelProviderSettingKey = 'remoteMcp.tunnelProvider';
  static const ngrokTokenSettingKey = 'remoteMcp.ngrokToken';
  static const ngrokDomainSettingKey = 'remoteMcp.ngrokDomain';

  final UserSettings? _settings;
  final void Function(AgentThread thread)? _onOpenThread;

  RemoteMcpStatus _status = RemoteMcpStatus.stopped;
  RemoteMcpStatus get status => _status;

  String? _error;
  String? get error => _error;

  int _port = 3847;
  int get port => _port;

  String _token = McpHttpServer.newToken();
  String get token => _token;

  bool _requireAuth = false;
  bool get requireAuth => _requireAuth;

  bool _requireShellApproval = true;
  bool get requireShellApproval => _requireShellApproval;

  RemoteTunnelProvider _tunnelProvider = RemoteTunnelProvider.cloudflared;
  RemoteTunnelProvider get tunnelProvider => _tunnelProvider;

  RemoteMcpToolSource _toolSource = RemoteMcpToolSource.claudeCli;
  RemoteMcpToolSource get toolSource => _toolSource;

  String _ngrokToken = '';
  String get ngrokToken => _ngrokToken;

  String _ngrokDomain = '';
  String get ngrokDomain => _ngrokDomain;

  int _toolCallCount = 0;
  int get toolCallCount => _toolCallCount;

  RemoteMcpServer? _server;
  RemoteMcpKernel? _kernel;
  ClaudeMcpBridge? _claudeBridge;
  AgentThread? _activeThread;
  AgentThread? get activeThread => _activeThread;
  Project? _activeProject;
  Project? get activeProject => _activeProject;
  Process? _tunnelProcess;
  String? _tunnelBaseUrl;
  String? get tunnelUrl =>
      _tunnelBaseUrl == null ? null : '$_tunnelBaseUrl$_endpointPath';

  bool get isRunning => _status == RemoteMcpStatus.running;
  bool get isTunnelRunning => _tunnelProcess != null;

  String get _endpointPath => _requireAuth ? '/mcp/$_token' : '/mcp';

  Uri get localEndpoint => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server?.port ?? _port,
    path: _endpointPath,
  );

  String get quickTunnelCommand {
    final activePort = _server?.port ?? _port;
    return switch (_tunnelProvider) {
      RemoteTunnelProvider.cloudflared =>
        'cloudflared tunnel --url http://127.0.0.1:$activePort',
      RemoteTunnelProvider.ngrok => [
        'ngrok http $activePort',
        if (_ngrokDomain.trim().isNotEmpty)
          '--domain=${_ngrokDomain.trim()}',
        if (_ngrokToken.trim().isNotEmpty)
          '--authtoken=<token>',
      ].join(' '),
    };
  }

  void _loadFromSettings() {
    final settings = _settings;
    if (settings == null) return;
    final savedPort = settings[portSettingKey];
    if (savedPort is int && savedPort > 0 && savedPort <= 65535) {
      _port = savedPort;
    }
    final savedToken = settings[tokenSettingKey];
    if (savedToken is String && savedToken.trim().isNotEmpty) {
      _token = savedToken.trim();
    } else {
      unawaited(settings.update(tokenSettingKey, _token).catchError((_) {}));
    }
    final savedRequireAuth = settings[requireAuthSettingKey];
    if (savedRequireAuth is bool) {
      _requireAuth = savedRequireAuth;
    }
    final savedApproval = settings[approvalSettingKey];
    if (savedApproval is bool) {
      _requireShellApproval = savedApproval;
    }
    final savedProvider = settings[tunnelProviderSettingKey];
    if (savedProvider == 'ngrok') {
      _tunnelProvider = RemoteTunnelProvider.ngrok;
    }
    final savedToolSource = settings[toolSourceSettingKey];
    if (savedToolSource == 'builtin') {
      _toolSource = RemoteMcpToolSource.builtin;
    }
    final savedNgrokToken = settings[ngrokTokenSettingKey];
    if (savedNgrokToken is String) {
      _ngrokToken = savedNgrokToken.trim();
    }
    final savedNgrokDomain = settings[ngrokDomainSettingKey];
    if (savedNgrokDomain is String) {
      _ngrokDomain = savedNgrokDomain.trim();
    }
  }

  void setToolSource(RemoteMcpToolSource value) {
    if (value == _toolSource) return;
    _toolSource = value;
    final settings = _settings;
    if (settings != null) {
      unawaited(
        settings.update(toolSourceSettingKey, value.name).catchError((_) {}),
      );
    }
    notifyListeners();
  }

  void setTunnelProvider(RemoteTunnelProvider value) {
    if (value == _tunnelProvider) return;
    _tunnelProvider = value;
    final settings = _settings;
    if (settings != null) {
      unawaited(
        settings.update(tunnelProviderSettingKey, value.name).catchError((_) {}),
      );
    }
    notifyListeners();
  }

  void setNgrokConfig({String? token, String? domain}) {
    final settings = _settings;
    var changed = false;
    if (token != null && token.trim() != _ngrokToken) {
      _ngrokToken = token.trim();
      changed = true;
      if (settings != null) {
        unawaited(
          settings.update(ngrokTokenSettingKey, _ngrokToken).catchError((_) {}),
        );
      }
    }
    if (domain != null && domain.trim() != _ngrokDomain) {
      _ngrokDomain = domain.trim();
      changed = true;
      if (settings != null) {
        unawaited(
          settings
              .update(ngrokDomainSettingKey, _ngrokDomain)
              .catchError((_) {}),
        );
      }
    }
    if (changed) notifyListeners();
  }

  void setPort(int value) {
    if (value <= 0 || value > 65535 || value == _port) return;
    _port = value;
    final settings = _settings;
    if (settings != null) {
      unawaited(settings.update(portSettingKey, value).catchError((_) {}));
    }
    notifyListeners();
  }

  void setRequireAuth(bool value) {
    if (value == _requireAuth) return;
    _requireAuth = value;
    _server?.requireAuth = value;
    final settings = _settings;
    if (settings != null) {
      unawaited(settings.update(requireAuthSettingKey, value).catchError((_) {}));
    }
    notifyListeners();
  }

  void setRequireShellApproval(bool value) {
    if (value == _requireShellApproval) return;
    _requireShellApproval = value;
    final settings = _settings;
    if (settings != null) {
      unawaited(settings.update(approvalSettingKey, value).catchError((_) {}));
    }
    notifyListeners();
  }

  Future<void> regenerateToken(Workspace? workspace) async {
    _token = McpHttpServer.newToken();
    final settings = _settings;
    if (settings != null) {
      unawaited(settings.update(tokenSettingKey, _token).catchError((_) {}));
    }
    if (isRunning && workspace != null) {
      final project = _activeProject;
      await stop();
      await start(workspace, project: project);
    } else {
      notifyListeners();
    }
  }

  Future<void> start(Workspace workspace, {Project? project}) async {
    if (_status == RemoteMcpStatus.running ||
        _status == RemoteMcpStatus.starting) {
      return;
    }
    final targetProject =
        project ?? workspace.current?.project ?? workspace.projects.firstOrNull;
    if (targetProject == null) {
      _status = RemoteMcpStatus.error;
      _error = 'Open a project folder before starting Remote MCP.';
      notifyListeners();
      return;
    }

    _activeProject = targetProject;
    _status = RemoteMcpStatus.starting;
    _error = null;
    notifyListeners();

    try {
      final kernel = RemoteMcpKernel();
      _kernel = kernel;

      Future<RemoteMcpToolResult> onToolCall(
        McpToolCallMeta meta,
        Future<RemoteMcpToolResult> Function() run,
      ) {
        _toolCallCount++;
        final isFirstCall = _activeThread == null;
        final thread = _activeThread ??= workspace.ensureRemoteMcpThread(
          targetProject,
          kernel,
        );
        if (isFirstCall ||
            workspace.current == null ||
            workspace.current!.untouched) {
          openThread(workspace, thread);
        }
        notifyListeners();
        return kernel.runToolCall(
          meta,
          run,
          requireApproval: _requireShellApproval,
        );
      }

      final List<RemoteMcpTool> exposedTools;
      if (_toolSource == RemoteMcpToolSource.claudeCli) {
        final bridge = await ClaudeMcpBridge.start(
          workspaceRoot: targetProject.path,
          executionHook: onToolCall,
        );
        _claudeBridge = bridge;
        exposedTools = bridge.tools;
      } else {
        final tools = WorkspaceMcpTools(
          workspaceRoot: targetProject.path,
          onFileChanged: (change, {originalContent}) {
            kernel.recordFileChange(change, originalContent: originalContent);
          },
          executionHook: onToolCall,
        );
        exposedTools = tools.buildTools();
      }

      _server = await RemoteMcpServer.open(
        port: _port,
        token: _token,
        requireAuth: _requireAuth,
        allowSecretPathAuth: true,
        tools: exposedTools,
      );
      _port = _server!.port;
      _status = RemoteMcpStatus.running;
      notifyListeners();
    } on Object catch (error) {
      _status = RemoteMcpStatus.error;
      _error = error.toString();
      await _cleanupServer();
      notifyListeners();
    }
  }

  void openThread(Workspace workspace, AgentThread thread) {
    final onOpen = _onOpenThread;
    if (onOpen != null) {
      onOpen(thread);
    } else {
      workspace.select(thread);
    }
  }

  Future<void> stop() async {
    await stopTunnel();
    await _cleanupServer();
    _status = RemoteMcpStatus.stopped;
    _error = null;
    notifyListeners();
  }

  Future<void> _cleanupServer() async {
    final server = _server;
    _server = null;
    if (server != null) await server.close();
    final bridge = _claudeBridge;
    _claudeBridge = null;
    if (bridge != null) await bridge.close();
    _kernel?.dispose();
    _kernel = null;
    _activeThread = null;
    _activeProject = null;
  }

  /// Launches the configured tunnel (`cloudflared` or `ngrok`) if installed.
  Future<void> startTunnel() async {
    if (_tunnelProcess != null || !isRunning) return;
    _error = null;
    switch (_tunnelProvider) {
      case RemoteTunnelProvider.cloudflared:
        await _startCloudflared();
      case RemoteTunnelProvider.ngrok:
        await _startNgrok();
    }
  }

  Future<void> _killOrphanedTunnel(String binaryName) async {
    try {
      if (Platform.isWindows) {
        await Process.run('taskkill', ['/F', '/IM', '$binaryName.exe']);
      } else {
        await Process.run('pkill', ['-9', binaryName]);
      }
    } on Object {
      // Ignore if no orphaned process exists.
    }
  }

  Future<void> _startCloudflared() async {
    await _killOrphanedTunnel('cloudflared');
    try {
      final proc = await Process.start('cloudflared', [
        'tunnel',
        '--url',
        'http://127.0.0.1:${_server?.port ?? _port}',
      ]);
      _tunnelProcess = proc;
      _tunnelBaseUrl = null;
      notifyListeners();

      final urlPattern = RegExp(r'https://[a-zA-Z0-9-]+\.trycloudflare\.com');
      var lastOutput = '';
      void onLine(String chunk) {
        if (chunk.trim().isNotEmpty) lastOutput = chunk.trim();
        final match = urlPattern.firstMatch(chunk);
        if (match != null && _tunnelBaseUrl == null) {
          _tunnelBaseUrl = match.group(0);
          notifyListeners();
        }
      }

      proc.stdout.transform(const SystemEncoding().decoder).listen(onLine);
      proc.stderr.transform(const SystemEncoding().decoder).listen(onLine);
      unawaited(
        proc.exitCode.then((code) {
          if (identical(_tunnelProcess, proc)) {
            _tunnelProcess = null;
            _tunnelBaseUrl = null;
            if (code != 0 && lastOutput.isNotEmpty) {
              _error = 'cloudflared exited ($code): $lastOutput';
            }
            notifyListeners();
          }
        }),
      );
    } on Object catch (error) {
      _error = 'Failed to start cloudflared: $error';
      notifyListeners();
    }
  }

  Future<void> _startNgrok() async {
    await _killOrphanedTunnel('ngrok');
    final args = <String>[
      'http',
      '${_server?.port ?? _port}',
      '--log=stdout',
      if (_ngrokDomain.isNotEmpty) '--domain=$_ngrokDomain',
      if (_ngrokToken.isNotEmpty) '--authtoken=$_ngrokToken',
    ];
    try {
      final proc = await Process.start('ngrok', args);
      _tunnelProcess = proc;
      _tunnelBaseUrl = _ngrokDomain.isNotEmpty
          ? 'https://$_ngrokDomain'
          : null;
      notifyListeners();

      final urlPattern = RegExp(r'url=(https://[^\s]+)');
      var lastOutput = '';
      void onLine(String chunk) {
        if (chunk.trim().isNotEmpty) lastOutput = chunk.trim();
        final match = urlPattern.firstMatch(chunk);
        if (match != null && _tunnelBaseUrl == null) {
          _tunnelBaseUrl = match.group(1);
          notifyListeners();
        }
      }

      proc.stdout.transform(const SystemEncoding().decoder).listen(onLine);
      proc.stderr.transform(const SystemEncoding().decoder).listen(onLine);
      unawaited(_pollNgrokApi(proc));
      unawaited(
        proc.exitCode.then((code) {
          if (identical(_tunnelProcess, proc)) {
            _tunnelProcess = null;
            _tunnelBaseUrl = null;
            if (code != 0 && lastOutput.isNotEmpty) {
              _error = 'ngrok exited ($code): $lastOutput';
            }
            notifyListeners();
          }
        }),
      );
    } on Object catch (error) {
      _error = 'Failed to start ngrok: $error';
      notifyListeners();
    }
  }

  Future<void> _pollNgrokApi(Process proc) async {
    final client = HttpClient();
    try {
      for (var i = 0; i < 6; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 800));
        if (!identical(_tunnelProcess, proc) || _tunnelBaseUrl != null) return;
        try {
          final req = await client.getUrl(
            Uri.parse('http://127.0.0.1:4040/api/tunnels'),
          );
          final res = await req.close();
          if (res.statusCode == HttpStatus.ok) {
            final body = await utf8.decoder.bind(res).join();
            final json = jsonDecode(body);
            if (json is Map && json['tunnels'] is List) {
              for (final t in json['tunnels'] as List) {
                if (t is Map && t['public_url'] is String) {
                  final url = t['public_url'] as String;
                  if (url.startsWith('https://')) {
                    _tunnelBaseUrl = url;
                    notifyListeners();
                    return;
                  }
                }
              }
            }
          }
        } on Object {
          // ngrok local API may not be ready yet.
        }
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<void> stopTunnel() async {
    final proc = _tunnelProcess;
    _tunnelProcess = null;
    _tunnelBaseUrl = null;
    proc?.kill();
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
