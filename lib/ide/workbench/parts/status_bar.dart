// The status bar's items (upstream statusbarPart.ts): the status bar
// service's entries, and those not yet its (the remote indicator, the
// message, the bell), with the priorities they will have.

import 'dart:async' show unawaited;

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../../../chat/chat_models.dart' show FileChange, FileChangeKind;
import '../../../l10n/l10n.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/codicons.dart';
import '../../external_edit_watcher.dart';
import '../../ide_agent_edits.dart';
import '../../ide_menu.dart';
import '../../ide_notifications.dart';
import '../../ide_status_bar.dart';
import '../../ide_workspace.dart';
import '../../services/editors.dart';
import '../../services/language.dart';
import '../options.dart';
import '../services.dart';
import '../statusbar.dart';

/// What changes the status bar: typing moves the caret and edits the
/// document, and the status bar is all that shows either; as it is all
/// that shows a language server's progress.
Listenable workbenchStatusChanges(
  WorkbenchServices services,
  WorkbenchOptions options,
) => Listenable.merge([
  options.workspace,
  options.workspace.edits,
  options.workspace.notifications,
  options.remote,
  options.agentEdits?.externalWatcher,
  services.get<EditorService>().caret,
  services.get<StatusbarService>(),
  services.get<LanguageService>(),
  services.get<LanguageService>().languages?.progressChanges,
]);

/// The bar's items now, left and right.
IdeStatusBar workbenchStatusBar(
  BuildContext context,
  WorkbenchServices services,
  WorkbenchOptions options,
) {
  final statusbar = services.get<StatusbarService>();
  final l10n = context.l10n;
  // The entries not yet the status bar service's, with the priorities
  // they will have (the greater, the further left).
  final left = <(double, IdeStatusBarItem)>[
    if (options.remote?.item(context) case final item?) (100, item),
    if (statusbar.message case final message?) (50, IdeStatusBarItem(message)),
  ];
  final bell = ideNotificationsStatusItem(
    options.workspace.notifications,
    l10n: l10n,
  );
  final leftItems = mergeStatusbarItems(
    left,
    statusbar.entries(context, StatusbarAlignment.left),
  );
  final watcher = options.agentEdits?.externalWatcher;
  final externalReviewItem = (watcher != null && watcher.supported)
      ? IdeStatusBarItem(
          watcher.enabled
              ? (watcher.pendingCount > 0
                    ? 'Ext Review (${watcher.pendingCount})'
                    : 'Ext Review: On')
              : 'Ext Review: Off',
          key: const ValueKey('ide.externalEditReview'),
          icon: Codicons.diff,
          color: watcher.enabled ? null : AppColors.textMuted,
          tooltip: watcher.enabled
              ? (watcher.pendingCount > 0
                    ? 'Click to view ${watcher.pendingCount} externally edited file(s). Right-click to turn off.'
                    : 'Watching external edits (e.g. Antigravity) for inline Keep / Undo. Click to turn off.')
              : 'External edit review is off. Click to watch external file edits for inline Keep / Undo.',
          onTap: watcher.pendingCount == 0
              ? () => unawaited(watcher.toggle())
              : null,
          onTapRect: watcher.pendingCount > 0
              ? (rect) => _showExternalEditsMenu(
                  context,
                  rect: rect,
                  watcher: watcher,
                  workspace: options.workspace,
                  agentEdits: options.agentEdits,
                  l10n: l10n,
                )
              : null,
          onContextMenu: watcher.enabled
              ? (_) => unawaited(watcher.setEnabled(false))
              : null,
        )
      : null;
  return IdeStatusBar(
    left: leftItems,
    right: mergeStatusbarItems([
      if (externalReviewItem != null) (-900, externalReviewItem),
      (-1000, bell),
    ], statusbar.entries(context, StatusbarAlignment.right)),
  );
}

void _showExternalEditsMenu(
  BuildContext context, {
  required Rect rect,
  required ExternalEditWatcher watcher,
  required IdeWorkspace workspace,
  required IdeAgentEdits? agentEdits,
  required AppLocalizations l10n,
}) {
  final changes = watcher.review?.changes ?? const <FileChange>[];
  if (changes.isEmpty) return;
  final root = workspace.root;
  unawaited(
    showIdeMenu(
      context,
      anchor: rect,
      alignRight: true,
      entries: ideMenuGroups([
        [
          for (final change in changes)
            IdeMenuAction(
              _relativeLabel(change.path, root),
              icon: Icon(switch (change.kind) {
                FileChangeKind.added => Codicons.diffAdded,
                FileChangeKind.deleted => Codicons.diffRemoved,
                FileChangeKind.modified => Codicons.diffModified,
              }),
              keybinding: _countsLabel(change),
              onSelected: () {
                agentEdits?.hunksOf(change.path).reveal();
                unawaited(workspace.open(change.path));
              },
            ),
        ],
        [
          IdeMenuAction(
            l10n.stripKeepAll,
            icon: const Icon(Codicons.checkAll),
            onSelected: () => unawaited(watcher.clear()),
          ),
          IdeMenuAction(
            l10n.stripUndoAll,
            icon: const Icon(Codicons.discard),
            onSelected: () => unawaited(watcher.review?.undoAll() ?? Future.value()),
          ),
        ],
        [
          IdeMenuAction(
            'Turn Off External Review',
            icon: const Icon(Codicons.circleSlash),
            onSelected: () => unawaited(watcher.setEnabled(false)),
          ),
        ],
      ]),
    ),
  );
}

String _relativeLabel(String path, String root) {
  if (root.isEmpty) return path;
  final rel = p.relative(path, from: root);
  return rel.startsWith('..') ? path : rel.replaceAll('\\', '/');
}

String? _countsLabel(FileChange change) {
  if (change.binary) return 'binary';
  final parts = <String>[
    if (change.added > 0) '+${change.added}',
    if (change.removed > 0) '-${change.removed}',
  ];
  return parts.isEmpty ? null : parts.join(' ');
}
