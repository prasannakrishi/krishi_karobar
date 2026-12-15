import 'package:flutter/material.dart';

import '../../features/home/screen/home_screen.dart';
import '../../features/home/screen/sync_records_screen.dart';
import '../../features/payment_history/screen/payment_history_screen.dart';
import '../../features/recent_activity/screen/activities_screen.dart';
import '../../features/activity_monitor/screen/monitor_screen.dart';
import '../../features/user_setting/screen/customer_management_screen.dart';
import '../../features/user_setting/screen/profile_screen.dart';
import '../../features/user_setting/screen/service_management_screen.dart';
import '../../features/user_setting/screen/setting_screen.dart';
import '../../features/user_setting/screen/vehicle_management_screen.dart';
import '../../services/authorization_service.dart';
import '../shared/portal_destination.dart';

/// User Portal sections. Every entry with a [builder] reuses an existing
/// screen and its controllers unchanged; entries without one are shown as
/// "Planned" (Activity Queue, Bills, Expenses, Reports have no screen yet).
///
/// Visibility uses the existing business [Authz] checks. Each reused screen
/// still performs its own permission check, so hiding an entry is never the
/// only protection.
final List<PortalDestination> userPortalDestinations = [
  PortalDestination(
    id: 'dashboard',
    icon: Icons.dashboard_outlined,
    label: (l) => l.navDashboard,
    builder: (_) => const HomeScreen(),
  ),
  PortalDestination(
    id: 'activities',
    icon: Icons.description_outlined,
    label: (l) => l.navActivities,
    builder: (_) => const ActivityScreen(),
    isAllowed: () => Authz.can(Permissions.activityView),
  ),
  PortalDestination(
    id: 'live-monitor',
    icon: Icons.monitor_heart_outlined,
    label: (l) => l.navLiveMonitor,
    builder: (_) => const MonitorScreen(),
    isAllowed: () => Authz.can(Permissions.activityView),
  ),
  PortalDestination(
    id: 'activity-queue',
    icon: Icons.view_list_outlined,
    label: (l) => l.navActivityQueue,
  ),
  PortalDestination(
    id: 'customers',
    icon: Icons.people_outline,
    label: (l) => l.navCustomers,
    builder: (_) => CustomerManagementScreen(),
    isAllowed: () => Authz.can(Permissions.customerView),
  ),
  PortalDestination(
    id: 'vehicles',
    icon: Icons.local_shipping_outlined,
    label: (l) => l.navVehicles,
    builder: (_) => VehicleManagementScreen(),
    isAllowed: () => Authz.can(Permissions.vehicleView),
  ),
  PortalDestination(
    id: 'services',
    icon: Icons.build_outlined,
    label: (l) => l.navServices,
    builder: (_) => ServiceManagementScreen(),
    isAllowed: () => Authz.can(Permissions.serviceView),
  ),
  PortalDestination(
    id: 'payments',
    icon: Icons.account_balance_wallet_outlined,
    label: (l) => l.navPayments,
    builder: (_) => const PaymentHistoryScreen(),
  ),
  PortalDestination(
    id: 'bills',
    icon: Icons.receipt_long_outlined,
    label: (l) => l.navBills,
  ),
  PortalDestination(
    id: 'expenses',
    icon: Icons.payments_outlined,
    label: (l) => l.navExpenses,
    isAllowed: () => Authz.can(Permissions.expenseView),
  ),
  PortalDestination(
    id: 'reports',
    icon: Icons.bar_chart_outlined,
    label: (l) => l.navReports,
  ),
  PortalDestination(
    id: 'sync-center',
    icon: Icons.sync_outlined,
    label: (l) => l.navSyncCenter,
    builder: (_) => const SyncRecordsScreen(),
  ),
  PortalDestination(
    id: 'profile',
    icon: Icons.person_outline,
    label: (l) => l.navProfile,
    builder: (_) => const ProfileScreen(),
  ),
  PortalDestination(
    id: 'settings',
    icon: Icons.settings_outlined,
    label: (l) => l.navSettings,
    builder: (_) => const SettingsScreen(),
  ),
];
