import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ide/ide_hover.dart';
import '../theme/app_theme.dart';
import '../workspace/workspace.dart';
import 'remote_mcp_service.dart';

/// Header button + popover for toggling Baocode's Remote MCP Server and
/// copying the endpoint / tunnel URL for ChatGPT Web or Claude Web.
class RemoteMcpButton extends StatefulWidget {
  const RemoteMcpButton({
    super.key,
    required this.workspace,
    required this.service,
    this.activeProject,
  });

  final Workspace workspace;
  final RemoteMcpService service;
  final Project? activeProject;

  @override
  State<RemoteMcpButton> createState() => _RemoteMcpButtonState();
}

class _RemoteMcpButtonState extends State<RemoteMcpButton> {
  Future<void> _openDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _RemoteMcpDialog(
        workspace: widget.workspace,
        service: widget.service,
        activeProject: widget.activeProject,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.service,
      builder: (context, _) {
        final running = widget.service.isRunning;
        return IdeHover(
          message: running
              ? 'Remote MCP running on :${widget.service.port}'
              : 'Remote MCP Server',
          child: InkWell(
            onTap: _openDialog,
            borderRadius: BorderRadius.circular(5),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.hub_outlined,
                    size: 14,
                    color: running ? AppColors.accent : AppColors.textMuted,
                  ),
                  if (running) ...[
                    const SizedBox(width: 4),
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: AppColors.added,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RemoteMcpDialog extends StatefulWidget {
  const _RemoteMcpDialog({
    required this.workspace,
    required this.service,
    this.activeProject,
  });

  final Workspace workspace;
  final RemoteMcpService service;
  final Project? activeProject;

  @override
  State<_RemoteMcpDialog> createState() => _RemoteMcpDialogState();
}

class _RemoteMcpDialogState extends State<_RemoteMcpDialog> {
  late final TextEditingController _portController;
  late final TextEditingController _ngrokTokenController;
  late final TextEditingController _ngrokDomainController;
  Project? _selectedProject;

  @override
  void initState() {
    super.initState();
    _portController = TextEditingController(
      text: widget.service.port.toString(),
    );
    _ngrokTokenController = TextEditingController(
      text: widget.service.ngrokToken,
    );
    _ngrokDomainController = TextEditingController(
      text: widget.service.ngrokDomain,
    );
    _selectedProject =
        widget.service.activeProject ??
        widget.activeProject ??
        widget.workspace.current?.project ??
        widget.workspace.projects.firstOrNull;
  }

  @override
  void dispose() {
    _portController.dispose();
    _ngrokTokenController.dispose();
    _ngrokDomainController.dispose();
    super.dispose();
  }

  void _copy(String value, String label) {
    unawaited(Clipboard.setData(ClipboardData(text: value)));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied $label'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.service,
      builder: (context, _) {
        final svc = widget.service;
        final running = svc.isRunning;
        return AlertDialog(
          backgroundColor: AppColors.surface,
          title: Row(
            children: [
              const Icon(Icons.hub_outlined, size: 18),
              const SizedBox(width: 8),
              const Text('Remote MCP Server', style: TextStyle(fontSize: 15)),
              const Spacer(),
              Switch(
                value: running,
                onChanged: (on) {
                  if (on) {
                    final parsed = int.tryParse(_portController.text.trim());
                    if (parsed != null) svc.setPort(parsed);
                    unawaited(
                      svc.start(widget.workspace, project: _selectedProject),
                    );
                  } else {
                    unawaited(svc.stop());
                  }
                },
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Expose workspace tools over Streamable HTTP so ChatGPT Web / Claude Web can inspect and edit files while streaming steps live into Baocode chat.',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                const SizedBox(height: 12),
                if (svc.error != null) ...[
                  Text(
                    svc.error!,
                    style: TextStyle(fontSize: 12, color: AppColors.removed),
                  ),
                  const SizedBox(height: 8),
                ],
                if (widget.workspace.projects.isNotEmpty) ...[
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue:
                        widget.workspace.projects.any(
                          (p) => p.path == _selectedProject?.path,
                        )
                        ? _selectedProject!.path
                        : widget.workspace.projects.first.path,
                    isDense: true,
                    decoration: const InputDecoration(
                      labelText: 'Workspace Folder',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final proj in widget.workspace.projects)
                        DropdownMenuItem(
                          value: proj.path,
                          child: Text(
                            '${proj.name} (${proj.path})',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                    ],
                    onChanged: running
                        ? null
                        : (path) {
                            if (path == null) return;
                            setState(() {
                              _selectedProject = widget.workspace.projects
                                  .where((p) => p.path == path)
                                  .firstOrNull;
                            });
                          },
                  ),
                  const SizedBox(height: 10),
                ],
                Row(
                  children: [
                    const Text(
                      'Tools',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 10),
                    SegmentedButton<RemoteMcpToolSource>(
                      segments: const [
                        ButtonSegment(
                          value: RemoteMcpToolSource.claudeCli,
                          label: Text(
                            'Claude CLI',
                            style: TextStyle(fontSize: 11),
                          ),
                        ),
                        ButtonSegment(
                          value: RemoteMcpToolSource.builtin,
                          label: Text(
                            'Baocode',
                            style: TextStyle(fontSize: 11),
                          ),
                        ),
                      ],
                      selected: {svc.toolSource},
                      onSelectionChanged: running
                          ? null
                          : (selection) => svc.setToolSource(selection.first),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    SizedBox(
                      width: 100,
                      child: TextField(
                        controller: _portController,
                        enabled: !running,
                        decoration: const InputDecoration(
                          labelText: 'Port',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.number,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Ask before run_command',
                          style: TextStyle(fontSize: 12),
                        ),
                        value: svc.requireShellApproval,
                        onChanged: (v) =>
                            svc.setRequireShellApproval(v ?? true),
                      ),
                    ),
                  ],
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Require Token (off = clean /mcp URL)',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: svc.requireAuth,
                  onChanged: (v) => svc.setRequireAuth(v ?? false),
                ),
                const SizedBox(height: 8),
                _CopyRow(
                  label: 'Local MCP URL',
                  value: svc.localEndpoint.toString(),
                  onCopy: () =>
                      _copy(svc.localEndpoint.toString(), 'Local MCP URL'),
                ),
                if (svc.requireAuth) ...[
                  const SizedBox(height: 8),
                  _CopyRow(
                    label: 'Bearer Token',
                    value: svc.token,
                    onCopy: () => _copy(svc.token, 'Bearer Token'),
                    trailing: IconButton(
                      tooltip: 'Regenerate token',
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      onPressed: () => svc.regenerateToken(widget.workspace),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                const Divider(height: 1),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text(
                      'Tunnel',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 10),
                    SegmentedButton<RemoteTunnelProvider>(
                      segments: const [
                        ButtonSegment(
                          value: RemoteTunnelProvider.cloudflared,
                          label: Text('Cloudflare', style: TextStyle(fontSize: 11)),
                        ),
                        ButtonSegment(
                          value: RemoteTunnelProvider.ngrok,
                          label: Text('ngrok', style: TextStyle(fontSize: 11)),
                        ),
                      ],
                      selected: {svc.tunnelProvider},
                      onSelectionChanged: svc.isTunnelRunning
                          ? null
                          : (selection) =>
                              svc.setTunnelProvider(selection.first),
                    ),
                    const Spacer(),
                    if (running)
                      TextButton.icon(
                        onPressed: () {
                          if (svc.isTunnelRunning) {
                            unawaited(svc.stopTunnel());
                          } else {
                            svc.setNgrokConfig(
                              token: _ngrokTokenController.text,
                              domain: _ngrokDomainController.text,
                            );
                            unawaited(svc.startTunnel());
                          }
                        },
                        icon: Icon(
                          svc.isTunnelRunning
                              ? Icons.stop_rounded
                              : Icons.cloud_upload_outlined,
                          size: 16,
                        ),
                        label: Text(
                          svc.isTunnelRunning ? 'Stop Tunnel' : 'Start Tunnel',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                ),
                if (svc.tunnelProvider == RemoteTunnelProvider.ngrok) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _ngrokTokenController,
                          enabled: !svc.isTunnelRunning,
                          obscureText: true,
                          onChanged: (v) => svc.setNgrokConfig(token: v),
                          decoration: const InputDecoration(
                            labelText: 'ngrok Authtoken',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _ngrokDomainController,
                          enabled: !svc.isTunnelRunning,
                          onChanged: (v) => svc.setNgrokConfig(domain: v),
                          decoration: const InputDecoration(
                            labelText: 'Static Domain (optional)',
                            hintText: 'my-app.ngrok-free.app',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                if (svc.tunnelUrl != null)
                  _CopyRow(
                    label: 'Public Tunnel MCP URL',
                    value: svc.tunnelUrl!,
                    onCopy: () =>
                        _copy(svc.tunnelUrl!, 'Public Tunnel MCP URL'),
                  )
                else
                  _CopyRow(
                    label: 'CLI command',
                    value: svc.quickTunnelCommand,
                    onCopy: () =>
                        _copy(svc.quickTunnelCommand, 'tunnel command'),
                  ),
              ],
            ),
          ),
          actions: [
            if (svc.activeThread case final thread?)
              TextButton.icon(
                onPressed: () {
                  svc.openThread(widget.workspace, thread);
                  Navigator.of(context).pop();
                },
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 15),
                label: const Text('Open Chat'),
              ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }
}

class _CopyRow extends StatelessWidget {
  const _CopyRow({
    required this.label,
    required this.value,
    required this.onCopy,
    this.trailing,
  });

  final String label;
  final String value;
  final VoidCallback onCopy;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
              SelectableText(
                value,
                maxLines: 1,
                style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Copy',
          icon: const Icon(Icons.copy_rounded, size: 15),
          onPressed: onCopy,
        ),
        ?trailing,
      ],
    );
  }
}
