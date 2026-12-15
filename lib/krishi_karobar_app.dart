import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'features/authentication/screens/login/login_screen.dart';
import 'features/authentication/screens/session_gate.dart';
import 'features/navigarion/screen/main_screen.dart';
import 'l10n/app_locales.dart';
import 'l10n/app_localizations.dart';
import 'utils/constants/text_strings.dart';
import 'utils/theme/theme.dart';

class KrishiKarobarApp extends StatelessWidget {
  const KrishiKarobarApp({super.key});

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
      home: const SessionGate(),
      getPages: [
        GetPage(name: '/MainScreen', page: () => const MainScreen()),
        GetPage(name: '/LoginScreen', page: () => const LoginScreen()),
      ],
    );
  }
}
