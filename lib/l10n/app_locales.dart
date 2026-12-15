import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';

import '../utils/theme/theme.dart';

/// Supported UI languages and the persisted choice.
///
/// The default is always English, never the device language. That keeps the
/// existing Android app exactly as it behaved before localization existed
/// (it always rendered in English); a person only sees Nepali after choosing
/// it through [setLocale].
class AppLocales {
  AppLocales._();

  static const Locale english = Locale('en');
  static const Locale nepali = Locale('ne');

  static const List<Locale> supported = [english, nepali];

  static const String storageKey = 'APP_LOCALE';

  /// Missing, unknown or unsupported codes resolve to English.
  static Locale fromCode(String? code) {
    final value = code?.trim().toLowerCase();

    for (final locale in supported) {
      if (locale.languageCode == value) return locale;
    }

    return english;
  }

  static Locale get current =>
      fromCode(GetStorage().read<String>(storageKey));

  static Future<void> setLocale(Locale locale) async {
    final next = fromCode(locale.languageCode);

    await GetStorage().write(storageKey, next.languageCode);
    Get.updateLocale(next);
    Get.changeTheme(UAppTheme.lightFor(next));
  }
}
