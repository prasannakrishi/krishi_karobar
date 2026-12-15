import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:krishi_karobar/features/authentication/controllers/login_controllers.dart';
import 'package:krishi_karobar/features/authentication/screens/login/login_screen.dart';
import 'package:krishi_karobar/features/authentication/screens/session_gate.dart';
import 'package:krishi_karobar/l10n/app_locales.dart';
import 'package:krishi_karobar/l10n/app_localizations.dart';
import 'package:krishi_karobar/portal/user/user_portal_shell.dart';
import 'package:krishi_karobar/utils/constants/environment_config.dart';
import 'package:krishi_karobar/utils/constants/text_strings.dart';
import 'package:krishi_karobar/utils/theme/theme.dart';

import 'main_common.dart';

/// Web User Portal entry point (separate from lib/main.dart, which stays the
/// Android/mobile entry point untouched).
///
///   flutter run -d chrome -t lib/main_user_portal.dart
///   flutter build web -t lib/main_user_portal.dart
///
/// Uses the same environment, Firebase project, authentication, Sembast
/// offline storage and business controllers as the mobile app.
Future<void> main() async {
  EnvironmentConfig.setEnvironment(Environment.dev);
  await initializeApp();

  LoginController.homeBuilder = () => const UserPortalShell();

  runApp(const UserPortalApp());
}

class UserPortalApp extends StatelessWidget {
  const UserPortalApp({super.key});

  @override
  Widget build(BuildContext context) {
    final locale = AppLocales.current;

    return GetMaterialApp(
      debugShowCheckedModeBanner: false,
      title: UTexts.appName,
      themeMode: ThemeMode.light,
      theme: UAppTheme.lightFor(locale),
      darkTheme: UAppTheme.darkFor(locale),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: SessionGate(signedInBuilder: (_) => const UserPortalShell()),
      getPages: [
        GetPage(name: '/LoginScreen', page: () => const LoginScreen()),
      ],
    );
  }
}
