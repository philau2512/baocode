import 'package:flutter/foundation.dart' show Listenable;

/// Whether the IDE watches for file edits made outside BaoCode (e.g. from
/// Antigravity, Cursor, or external tools) and surfaces them in the inline
/// Keep / Undo review UI: the `ide.externalEditReview` setting.
abstract final class ExternalEditReviewSetting {
  static const settingKey = 'ide.externalEditReview';

  /// Written when on; off, the setting is left out.
  static const on = true;

  /// Off unless set to true.
  static bool enabled(Object? setting) => setting == true;

  /// The setting as it is now, what tells it changed, and what sets it;
  /// main() points them at settings.json.
  static bool Function() current = () => false;
  static Listenable? changes;
  static void Function(bool value)? write;
}
