import 'package:flutter/foundation.dart';

import '../chat/review/change_review.dart';
import 'external_edit_watcher.dart';
import 'ide_workspace.dart';

ExternalEditWatcher createExternalEditWatcher({
  required String root,
  required IdeWorkspace workspace,
  bool Function(String path)? isOwnedByChat,
  Future<ChangeReview?> Function(String root)? openReview,
}) => _StubExternalEditWatcher();

class _StubExternalEditWatcher extends ChangeNotifier
    implements ExternalEditWatcher {
  @override
  bool get supported => false;

  @override
  bool get enabled => false;

  @override
  int get pendingCount => 0;

  @override
  ChangeReview? get review => null;

  @override
  Future<void> setEnabled(bool value) async {}

  @override
  Future<void> toggle() async {}

  @override
  void notifyInternalWrite(String path, [String? content]) {}

  @override
  Future<void> clear() async {}
}
