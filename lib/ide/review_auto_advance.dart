import 'dart:async';

import 'package:flutter/foundation.dart';

import '../settings/user_settings.dart';

/// Whether keeping or undoing a file's agent change opens the next file that
/// still has one pending: settings.json's `chat.reviewAutoAdvance`. On (the
/// default, as it has always been) walks through the pending files one by one;
/// off stays on the file just handled, so it does not jump away on its own.
abstract final class ReviewAutoAdvance {
  static const settingKey = 'chat.reviewAutoAdvance';

  /// Whether the next pending file opens on its own now.
  static final ValueNotifier<bool> on = ValueNotifier(true);

  static UserSettings? _settings;

  /// [value] as settings.json has it.
  static bool parse(Object? value) => value != false;

  /// [advance] as settings.json keeps it; null (not written) for on.
  static bool? setting(bool advance) => advance ? null : false;

  /// Sets [on] from [settings] now and whenever it changes, and keeps what is
  /// chosen there.
  static void follow(UserSettings settings) {
    _settings = settings;
    void update() => on.value = parse(settings[settingKey]);
    update();
    settings.addListener(update);
  }

  /// Turns the auto-advance on or off, and keeps the choice.
  static void set(bool advance) {
    on.value = advance;
    final settings = _settings;
    if (settings == null) return;
    unawaited(
      settings.update(settingKey, setting(advance)).catchError((Object error) {
        // A settings file that does not parse is left as it is; its error
        // is shown, and the choice holds for the run.
        debugPrint('$settingKey not kept: $error');
      }),
    );
  }

  static void toggle() => set(!on.value);
}
