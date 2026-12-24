import 'package:flutter/material.dart';

import '../../customize/customization_store.dart';
import '../../customize/customizations.dart';
import '../../customize/customize_view.dart';
import '../../customize/mcp_probe.dart';
import '../../remote/remote_customization_disk.dart';
import '../../remote/remote_location.dart';
import '../../remote/ssh_host.dart';
import '../../theme/app_theme.dart';
import '../../theme/codicons.dart';
import '../../workspace/workspace.dart';

/// Claude Code's customizations, as a settings page: skills, subagents,
/// commands and rules edited in place, the other files (MCP servers, hooks,
/// plugins) shown and edited whole. The same view as Customize beside the
/// chat (⌘⇧K, or the sidebar's), reached here from the settings' search too.
class CustomizeSettingsPage extends StatefulWidget {
  const CustomizeSettingsPage({
    super.key,
    required this.customizations,
    this.workspace,
    this.kind = CustomizationKind.skills,
    this.pluginId,
  });

  /// Claude Code's customizations; none where there are no files (the web).
  final CustomizationStore? customizations;

  /// The projects whose customizations show beside the user's.
  final Workspace? workspace;

  /// Initial category selected in [CustomizeView].
  final CustomizationKind kind;

  /// Optional plugin id to pre-select when [kind] is
  /// [CustomizationKind.plugins].
  final String? pluginId;

  @override
  State<CustomizeSettingsPage> createState() => _CustomizeSettingsPageState();
}

class _CustomizeSettingsPageState extends State<CustomizeSettingsPage> {
  final Map<String, CustomizationStore> _hostStores = {};
  String? _host;

  @override
  void initState() {
    super.initState();
    _host = _initialHost(widget.workspace);
    widget.workspace?.addListener(_workspaceChanged);
  }

  @override
  void didUpdateWidget(CustomizeSettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace, widget.workspace)) {
      oldWidget.workspace?.removeListener(_workspaceChanged);
      widget.workspace?.addListener(_workspaceChanged);
      _host = _initialHost(widget.workspace);
    }
  }

  @override
  void dispose() {
    widget.workspace?.removeListener(_workspaceChanged);
    super.dispose();
  }

  void _workspaceChanged() {
    if (!mounted) return;
    final hosts = _remoteHosts(widget.workspace);
    if (_host != null && !hosts.contains(_host)) {
      setState(() => _host = _initialHost(widget.workspace));
    } else {
      setState(() {});
    }
  }

  static String? _initialHost(Workspace? workspace) {
    if (workspace == null) return null;
    if (workspace.sidebarHost case final host?) return host;
    if (workspace.sidebarProjectsOn(null).isEmpty) {
      for (final project in workspace.projects) {
        if (workspace.isHidden(project)) continue;
        if (RemoteLocation.hostOf(project.path) case final host?) return host;
      }
      if (workspace.sshHosts.isNotEmpty) return workspace.sshHosts.first;
    }
    return null;
  }

  static List<String> _remoteHosts(Workspace? workspace) {
    if (workspace == null) return const [];
    final hosts = <String>{...workspace.sshHosts};
    for (final project in workspace.projects) {
      if (workspace.isHidden(project)) continue;
      if (RemoteLocation.hostOf(project.path) case final host?) {
        hosts.add(host);
      }
    }
    return hosts.toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final workspace = widget.workspace;
    final remoteHosts = _remoteHosts(workspace);
    final host = _host != null && remoteHosts.contains(_host) ? _host : null;
    final store = host == null
        ? (widget.customizations ?? CustomizationStore())
        : _hostStores[host] ??= CustomizationStore(
            disk: RemoteCustomizationDisk(SshHosts.instance[host]),
          );
    final projects = workspace == null
        ? const <Project>[]
        : workspace.sidebarProjectsOn(host);

    final view = CustomizeView(
      store: store,
      host: host == null ? null : workspace?.hostLabel(host),
      prober: host == null ? null : remoteMcpProber(SshHosts.instance[host]),
      projects: projects,
      project: projects.firstOrNull,
      showTitleBar: false,
      kind: widget.kind,
      pluginId: widget.pluginId,
      onClose: () {},
    );

    if (remoteHosts.isEmpty) return view;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _HostChip(
                label: 'Local',
                icon: Codicons.deviceDesktop,
                selected: host == null,
                onTap: () => setState(() => _host = null),
              ),
              for (final remote in remoteHosts)
                _HostChip(
                  label: workspace?.hostLabel(remote) ?? remote,
                  icon: Codicons.remote,
                  selected: host == remote,
                  onTap: () => setState(() => _host = remote),
                ),
            ],
          ),
        ),
        Expanded(child: view),
      ],
    );
  }
}

class _HostChip extends StatelessWidget {
  const _HostChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? AppColors.textPrimary : AppColors.textMuted;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? AppColors.hover : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected ? AppColors.borderStrong : AppColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 12,
                fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
