// The Source Control view's style setting and the command surface both its
// views answer to, so the workbench's Git commands and context keys reach
// whichever view is shown (see ide_git_log_view.dart and ide_scm_view.dart).

/// Which Source Control view opens by default: the JetBrains Git log (the
/// default, see ide_git_log_view.dart) or the traditional VS Code Changes
/// and Graph panes (see ide_scm_view.dart). Kept in settings.json.
enum IdeScmViewStyle {
  jetbrains,
  vscode;

  static const settingKey = 'scm.viewStyle';

  static IdeScmViewStyle fromSetting(Object? value) =>
      value == vscode.name ? vscode : jetbrains;
}

/// The Git commands a Source Control view answers to, whichever shows: the
/// JetBrains log's Commit panel (see IdeGitCommitPanelState) or the VS Code
/// view (see IdeScmViewState). The workbench's commands and context keys run
/// through the active view's, so they reach it.
abstract interface class IdeScmCommandTarget {
  bool get inputHasFocus;
  bool get hasValidation;
  bool get inputHasSelection;
  Future<void> commit();
  Future<void> fetch();
  Future<void> fetchAll();
  Future<void> pull();
  Future<void> push();
  void clearInput();
  void clearValidation();
  void focus();
}
