import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/l10n/app_locales.dart';

void main() {
  group('AppLocales.fromCode', () {
    test('defaults to English so Android behaviour is unchanged', () {
      expect(AppLocales.fromCode(null), AppLocales.english);
      expect(AppLocales.fromCode(''), AppLocales.english);
    });

    test('resolves the supported languages', () {
      expect(AppLocales.fromCode('en'), const Locale('en'));
      expect(AppLocales.fromCode('ne'), const Locale('ne'));
      expect(AppLocales.fromCode(' NE '), const Locale('ne'));
    });

    test('unsupported codes fall back to English', () {
      expect(AppLocales.fromCode('hi'), AppLocales.english);
      expect(AppLocales.fromCode('fr'), AppLocales.english);
    });
  });

  test('exactly English and Nepali are supported', () {
    expect(AppLocales.supported, [AppLocales.english, AppLocales.nepali]);
  });
}
