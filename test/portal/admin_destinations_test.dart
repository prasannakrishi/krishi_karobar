import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/portal/admin/admin_destinations.dart';
import 'package:krishi_karobar/portal/admin/platform_access.dart';
import 'package:krishi_karobar/portal/shared/portal_destination.dart';

List<String> idsFor(Map<String, dynamic> claims) => visibleDestinations(
  adminDestinations(PlatformAccess.fromClaims(claims)),
).map((e) => e.id).toList();

Map<String, dynamic> platform(List<String> roles) => {
  'platform': {'v': 1, 'roles': roles},
};

void main() {
  test('business admin claims show nothing', () {
    expect(idsFor({'admin': true, 'super_admin': true}), isEmpty);
  });

  test('super admin sees every section', () {
    expect(idsFor(platform(['platform_super_admin'])).length, 12);
  });

  test('auditor sees audit logs and no organizations', () {
    final ids = idsFor(platform(['auditor']));
    expect(ids, contains('audit-logs'));
    expect(ids, isNot(contains('organizations')));
    expect(ids.first, 'admin-dashboard');
  });

  test('support operator cannot see the database explorer or security', () {
    final ids = idsFor(platform(['support_operator']));
    expect(ids, isNot(contains('database-explorer')));
    expect(ids, isNot(contains('security')));
  });

  test('no destination offers a write: only dashboard and explorer note have screens', () {
    final all = adminDestinations(
      PlatformAccess.fromClaims(platform(['platform_super_admin'])),
    );
    expect(
      all.where((e) => !e.isPlanned).map((e) => e.id),
      ['admin-dashboard', 'database-explorer'],
    );
  });
}
