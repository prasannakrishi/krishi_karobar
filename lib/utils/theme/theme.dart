import 'package:flutter/material.dart';

import '../constants/colors.dart';
import 'widget_themes/appbar_theme.dart';
import 'widget_themes/bottom_sheet_theme.dart';
import 'widget_themes/checkbox_theme.dart';
import 'widget_themes/chip_theme.dart';
import 'widget_themes/elevated_button_theme.dart';
import 'widget_themes/outlined_button_theme.dart';
import 'widget_themes/text_field_theme.dart';
import 'widget_themes/text_theme.dart';

class UAppTheme {
  UAppTheme._();

  static const String latinFont = 'Poppins';
  static const String devanagariFont = 'NotoSansDevanagari';

  /// Poppins ships Devanagari glyphs of its own, so as a plain fallback it
  /// would win over Noto for Nepali. Nepali therefore puts Noto Sans
  /// Devanagari first and keeps Poppins for any Latin text, while English
  /// stays Poppins-first (unchanged look) with Noto as the fallback.
  static ThemeData lightFor(Locale locale) =>
      locale.languageCode == 'ne' ? lightThemeNe : lightTheme;

  static ThemeData darkFor(Locale locale) =>
      locale.languageCode == 'ne' ? darkThemeNe : darkTheme;

  static ThemeData get lightThemeNe => _build(
    Brightness.light,
    devanagariFont,
    const [latinFont],
  );

  static ThemeData get darkThemeNe => _build(
    Brightness.dark,
    devanagariFont,
    const [latinFont],
  );

  static ThemeData lightTheme = _build(
    Brightness.light,
    latinFont,
    const [devanagariFont],
  );

  static ThemeData darkTheme = _build(
    Brightness.dark,
    latinFont,
    const [devanagariFont],
  );

  static ThemeData _build(
    Brightness brightness,
    String family,
    List<String> fallback,
  ) {
    final isLight = brightness == Brightness.light;
    return ThemeData(
      useMaterial3: true,
      fontFamily: family,
      fontFamilyFallback: fallback,
      brightness: brightness,
      primaryColor: UColors.primary,
      scaffoldBackgroundColor: Colors.transparent,
      colorScheme: ColorScheme.fromSeed(
        seedColor: UColors.primary,
        brightness: brightness,
      ),
      disabledColor: UColors.darkGrey,
      textTheme: isLight ? UTextTheme.lightTextTheme : UTextTheme.darkTextTheme,
      appBarTheme: isLight
          ? UAppBarTheme.lightAppBarTheme
          : UAppBarTheme.darkAppBarTheme,
      chipTheme: isLight ? UChipTheme.lightChipTheme : UChipTheme.darkChipTheme,
      checkboxTheme: isLight
          ? UCheckboxTheme.lightCheckboxTheme
          : UCheckboxTheme.darkCheckboxTheme,
      bottomSheetTheme: isLight
          ? UBottomSheetTheme.lightBottomSheetTheme
          : UBottomSheetTheme.darkBottomSheetTheme,
      elevatedButtonTheme: isLight
          ? UElevatedButtonTheme.lightElevatedButtonTheme
          : UElevatedButtonTheme.darkElevatedButtonTheme,
      outlinedButtonTheme: isLight
          ? UOutlinedButtonTheme.lightOutlinedButtonTheme
          : UOutlinedButtonTheme.darkOutlinedButtonTheme,
      inputDecorationTheme: isLight
          ? UTextFormFieldTheme.lightInputDecorationTheme
          : UTextFormFieldTheme.darkInputDecorationTheme,
    );
  }
}
