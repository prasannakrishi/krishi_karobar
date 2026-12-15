import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/app_locales.dart';
import '../shared/portal_shell.dart';
import 'admin_destinations.dart';
import 'platform_access.dart';

/// Admin Portal frame. Reuses the shared responsive PortalShell with its own,
/// independent destinations; none of the User Portal navigation or business
/// controllers are involved.
class AdminPortalShell extends StatelessWidget {
  const AdminPortalShell({super.key, required this.access});

  final PlatformAccess access;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return PortalShell(
      title: l10n.adminPortalTitle,
      destinations: adminDestinations(access),
      actions: [
        PopupMenuButton<Locale>(
          tooltip: l10n.languageLabel,
          icon: const Icon(Icons.language),
          onSelected: AppLocales.setLocale,
          itemBuilder: (_) => [
            PopupMenuItem(value: AppLocales.english, child: Text(l10n.languageEnglish)),
            PopupMenuItem(value: AppLocales.nepali, child: Text(l10n.languageNepali)),
          ],
        ),
      ],
      compactFooter: IconButton(
        tooltip: l10n.actionLogout,
        icon: const Icon(Icons.logout),
        onPressed: FirebaseAuth.instance.signOut,
      ),
      footer: Padding(
        padding: const EdgeInsets.all(12),
        child: OutlinedButton.icon(
          onPressed: FirebaseAuth.instance.signOut,
          icon: const Icon(Icons.logout, size: 18),
          label: Text(l10n.actionLogout),
        ),
      ),
    );
  }
}
