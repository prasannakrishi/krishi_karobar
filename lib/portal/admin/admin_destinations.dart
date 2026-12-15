import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../shared/portal_destination.dart';
import 'admin_pages.dart';
import 'platform_access.dart';

/// Enterprise Admin Portal sections, independent of the User Portal.
///
/// Each entry is shown only if the platform role may READ its resource. This
/// is advisory (the server decides). No entry offers a write operation, and
/// only the dashboard and the explorer notice have screens at this stage.
List<PortalDestination> adminDestinations(PlatformAccess access) {
  PortalDestination planned(String id, IconData icon, String resource,
      String Function(AppLocalizations l) label) {
    return PortalDestination(
      id: id,
      icon: icon,
      label: label,
      isAllowed: () => access.canRead(resource),
    );
  }

  return [
    PortalDestination(
      id: 'admin-dashboard',
      icon: Icons.space_dashboard_outlined,
      label: (l) => l.navDashboard,
      builder: (_) => AdminDashboardPage(access: access),
      isAllowed: () => access.hasAccess,
    ),
    PortalDestination(
      id: 'database-explorer',
      icon: Icons.storage_outlined,
      label: (l) => l.navDatabaseExplorer,
      builder: (_) => const DatabaseExplorerPlannedPage(),
      isAllowed: () => access.canRead('database'),
    ),
    planned('organizations', Icons.apartment_outlined, 'organizations', (l) => l.navOrganizations),
    planned('users-roles', Icons.manage_accounts_outlined, 'users', (l) => l.navUsersRoles),
    planned('vehicles', Icons.local_shipping_outlined, 'vehicles', (l) => l.navVehicles),
    planned('activities', Icons.description_outlined, 'activities', (l) => l.navActivities),
    planned('finance', Icons.account_balance_outlined, 'finance', (l) => l.navFinance),
    planned('sync-monitoring', Icons.sync_alt_outlined, 'sync', (l) => l.navSyncMonitoring),
    planned('audit-logs', Icons.fact_check_outlined, 'auditLogs', (l) => l.navAuditLogs),
    planned('system-logs', Icons.terminal_outlined, 'systemLogs', (l) => l.navSystemLogs),
    planned('security', Icons.shield_outlined, 'security', (l) => l.navSecurity),
    planned('configuration', Icons.tune_outlined, 'configuration', (l) => l.navConfiguration),
  ];
}
