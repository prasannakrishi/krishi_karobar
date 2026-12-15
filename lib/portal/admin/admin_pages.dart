import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../utils/constants/colors.dart';
import 'admin_config.dart';
import 'platform_access.dart';

/// Identity and role overview only. Shows no business or database data.
class AdminDashboardPage extends StatelessWidget {
  const AdminDashboardPage({super.key, required this.access});

  final PlatformAccess access;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final user = FirebaseAuth.instance.currentUser;

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        if (AdminConfig.useEmulator)
          Card(
            color: UColors.secondaryLight,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(l10n.adminEmulatorNotice),
            ),
          ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (user?.phoneNumber != null)
                  Text(l10n.signedInAs(user!.phoneNumber!)),
                const SizedBox(height: 12),
                Text(
                  l10n.labelPlatformRoles,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final role in access.roles) Chip(label: Text(role)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Explorer placeholder. There is no read or write access to any database
/// from this portal yet.
class DatabaseExplorerPlannedPage extends StatelessWidget {
  const DatabaseExplorerPlannedPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.storage_outlined, color: UColors.primary),
              const SizedBox(height: 12),
              Text(l10n.navDatabaseExplorer,
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(l10n.adminExplorerNote, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}
