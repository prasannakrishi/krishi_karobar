import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/portal/admin/platform_access.dart';

void main() {
  group('PlatformAccess.fromClaims', () {
    test('null, empty and business-only claims give no access', () {
      expect(PlatformAccess.fromClaims(null).hasAccess, isFalse);
      expect(PlatformAccess.fromClaims({}).hasAccess, isFalse);
      expect(
        PlatformAccess.fromClaims({
          'admin': true,
          'super_admin': true,
          'roles': {'admin': true, 'super_admin': true},
        }).hasAccess,
        isFalse,
      );
    });

    test('wrong version or shape fails closed', () {
      expect(
        PlatformAccess.fromClaims({
          'platform': {'v': 2, 'roles': ['platform_super_admin']},
        }).hasAccess,
        isFalse,
      );
      expect(
        PlatformAccess.fromClaims({
          'platform': {'v': 1, 'roles': 'platform_super_admin'},
        }).hasAccess,
        isFalse,
      );
      expect(
        PlatformAccess.fromClaims({
          'platform': ['platform_super_admin'],
        }).hasAccess,
        isFalse,
      );
    });

    test('keeps only known roles, deduplicated, accepts numeric 1.0', () {
      final access = PlatformAccess.fromClaims({
        'platform': {
          'v': 1.0,
          'roles': ['auditor', 'auditor', 'admin', 7, 'developer'],
        },
      });
      expect(access.roles, ['auditor', 'developer']);
    });
  });

  group('PlatformAccess.canRead', () {
    PlatformAccess only(String role) => PlatformAccess.fromClaims({
      'platform': {'v': 1, 'roles': [role]},
    });

    test('auditor reads audit logs but not users', () {
      final a = only('auditor');
      expect(a.canRead('auditLogs'), isTrue);
      expect(a.canRead('users'), isFalse);
    });

    test('developer has no database read in the client table', () {
      expect(only('developer').canRead('database'), isFalse);
    });

    test('no roles reads nothing', () {
      expect(PlatformAccess.none.canRead('database'), isFalse);
    });
  });
}
