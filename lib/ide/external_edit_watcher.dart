import 'package:flutter/foundation.dart';

import '../chat/review/change_review.dart';
import 'external_edit_watcher_stub.dart'
    if (dart.library.io) 'external_edit_watcher_io.dart'
    as platform;
import 'ide_workspace.dart';

/// Watches a local workspace for file edits made by external processes (such as
/// Antigravity IDE, other editors, or CLI tools) and feeds them into a
/// [ChangeReview] so BaoCode renders its inline Keep / Undo review UI.
abstract class ExternalEditWatcher extends ChangeNotifier {
  /// Creates a watcher for [root] bound to [workspace].
  ///
  /// When [isOwnedByChat] returns true for a path, external events for that
  /// path are ignored so internal chat agent edits are never duplicated.
  factory ExternalEditWatcher({
    required String root,
    required IdeWorkspace workspace,
    bool Function(String path)? isOwnedByChat,
    @visibleForTesting Future<ChangeReview?> Function(String root)? openReview,
  }) => platform.createExternalEditWatcher(
    root: root,
    workspace: workspace,
    isOwnedByChat: isOwnedByChat,
    openReview: openReview,
  );

  /// Whether external watching is supported for this workspace (local IO).
  bool get supported;

  /// Whether the watcher is currently active.
  bool get enabled;

  /// The number of files currently pending external review.
  int get pendingCount;

  /// The [ChangeReview] holding pending external edits; null until enabled.
  ChangeReview? get review;

  /// Turns external edit watching on or off.
  Future<void> setEnabled(bool value);

  /// Toggles [enabled].
  Future<void> toggle() => setEnabled(!enabled);

  /// Records an internal write by BaoCode so the watcher does not treat it as
  /// an external edit and updates the file's baseline.
  void notifyInternalWrite(String path, [String? content]);

  /// Keeps all pending external edits, clearing the inline review bars.
  Future<void> clear();
}
