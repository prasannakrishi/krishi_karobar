import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:krishi_karobar/firebase_options.dart';
import 'package:krishi_karobar/l10n/app_localizations.dart';
import 'package:krishi_karobar/l10n/app_locales.dart';
import 'package:krishi_karobar/portal/admin/admin_config.dart';
import 'package:krishi_karobar/portal/admin/admin_gate.dart';
import 'package:krishi_karobar/utils/theme/theme.dart';

/// Web Enterprise Admin Portal entry point. Separate from lib/main.dart and
/// from the User Portal; it does not start the business services, Sembast
/// storage or RTDB listeners.
///
///   flutter run -d chrome -t lib/main_admin_portal.dart
///
/// Defaults to the local Firebase Auth emulator (USE_FIREBASE_EMULATOR=true).
/// Pointing it at a real project requires BOTH --dart-define
/// USE_FIREBASE_EMULATOR=false and ADMIN_ALLOW_REAL_FIREBASE=true.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (!AdminConfig.startupAllowed) {
    runApp(const _StartupRefused());
    return;
  }

  await GetStorage.init();

  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  }

  if (AdminConfig.useEmulator) {
    await FirebaseAuth.instance.useAuthEmulator(
      AdminConfig.emulatorHost,
      AdminConfig.authEmulatorPort,
    );
  }

  runApp(const AdminPortalApp());
}

class AdminPortalApp extends StatelessWidget {
  const AdminPortalApp({super.key});

  @override
  Widget build(BuildContext context) {
    final locale = AppLocales.current;

    return GetMaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Krishi Karobar Admin',
      themeMode: ThemeMode.light,
      theme: UAppTheme.lightFor(locale),
      darkTheme: UAppTheme.darkFor(locale),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: const AdminGate(),
    );
  }
}

class _StartupRefused extends StatelessWidget {
  const _StartupRefused();

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Admin Portal refused to start: USE_FIREBASE_EMULATOR=false also '
              'requires ADMIN_ALLOW_REAL_FIREBASE=true.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}
