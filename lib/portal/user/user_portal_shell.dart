import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../features/controllers.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/app_locales.dart';
import '../../utils/constants/colors.dart';
import '../shared/portal_shell.dart';
import 'user_portal_destinations.dart';

/// Home of the web User Portal after sign-in: responsive navigation around the
/// existing business screens. Sign-in, session and authorization are the
/// existing ones (LoginController / SessionService / Authz).
class UserPortalShell extends StatelessWidget {
  const UserPortalShell({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    // Controllers the reused screens expect, registered the same way
    // NavigationController does for the mobile app.
    if (!Get.isRegistered<SettingsController>()) {
      Get.put(SettingsController(), permanent: true);
    }
    if (!Get.isRegistered<VehicleController>()) {
      Get.put(VehicleController(), permanent: true);
    }

    return PortalShell(
      title: l10n.userPortalTitle,
      destinations: userPortalDestinations,
      actions: const [_LanguageMenu()],
      footer: const _AccountFooter(),
      compactFooter: IconButton(
        tooltip: l10n.actionLogout,
        icon: const Icon(Icons.logout),
        onPressed: _logout,
      ),
    );
  }
}

void _logout() {
  final controller = Get.isRegistered<LoginController>()
      ? Get.find<LoginController>()
      : Get.put(LoginController());
  controller.logout();
}

class _LanguageMenu extends StatelessWidget {
  const _LanguageMenu();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return PopupMenuButton<Locale>(
      tooltip: l10n.languageLabel,
      icon: const Icon(Icons.language),
      onSelected: AppLocales.setLocale,
      itemBuilder: (_) => [
        PopupMenuItem(value: AppLocales.english, child: Text(l10n.languageEnglish)),
        PopupMenuItem(value: AppLocales.nepali, child: Text(l10n.languageNepali)),
      ],
    );
  }
}

class _AccountFooter extends StatelessWidget {
  const _AccountFooter();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final name = LoginController.loginUser.fullname;

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (name.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                l10n.signedInAs(name),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: UColors.textSecondary, fontSize: 12),
              ),
            ),
          OutlinedButton.icon(
            onPressed: _logout,
            icon: const Icon(Icons.logout, size: 18),
            label: Text(l10n.actionLogout),
          ),
        ],
      ),
    );
  }
}
