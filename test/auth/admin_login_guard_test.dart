import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/features/authentication/controllers/admin_login_guard.dart';
import 'package:krishi_karobar/models/models.dart';

UserModel _user({
  String userType = UserTypes.organization,
  List<String> roles = const [],
  String status = 'active',
}) {
  return UserModel(
    id: 'user-1',
    uId: 'U-0001',
    nId: '',
    fullname: 'Test User',
    phone: '9800000000',
    userType: userType,
    roles: roles,
    status: status,
    createdAt: DateTime.utc(2026, 1, 1),
  );
}

/// The shape of `authUsers/{uid}` the Realtime Database rules read.
Map<String, dynamic> _authRecord({
  Iterable<String> granted = const [],
  String status = 'active',
}) {
  return {
    'recordId': 'user-1',
    'status': status,
    'roles': {
      for (final role in UserRoles.values) role: granted.contains(role),
    },
  };
}

bool _allowed(UserModel profile, Map<String, dynamic>? authRecord) =>
    AdminLoginGuard.isAuthorized(profile: profile, authRecord: authRecord);

void main() {
  group('authorized administrators', () {
    test('an Admin holding the role in both records is allowed', () {
      final profile = _user(roles: [UserRoles.admin]);

      expect(_allowed(profile, _authRecord(granted: [UserRoles.admin])), isTrue);
    });

    test('a Super Admin holding the role in both records is allowed', () {
      final profile = _user(roles: [UserRoles.superAdmin]);

      expect(
        _allowed(profile, _authRecord(granted: [UserRoles.superAdmin])),
        isTrue,
      );
    });

    test('verify() returns normally for an authorized administrator', () {
      final profile = _user(roles: [UserRoles.admin]);

      expect(
        () => AdminLoginGuard.verify(
          profile: profile,
          authRecord: _authRecord(granted: [UserRoles.admin]),
        ),
        returnsNormally,
      );
    });
  });

  group('unauthorized users are rejected', () {
    test('a Driver is rejected', () {
      final profile = _user(roles: [UserRoles.driver]);

      expect(
        _allowed(profile, _authRecord(granted: [UserRoles.driver])),
        isFalse,
      );
    });

    test('a Manager is rejected: business role without admin permission', () {
      final profile = _user(roles: [UserRoles.manager]);

      expect(
        _allowed(profile, _authRecord(granted: [UserRoles.manager])),
        isFalse,
      );
    });

    test('a Guest with no role is rejected', () {
      final profile = _user(userType: UserTypes.guest);

      expect(_allowed(profile, _authRecord()), isFalse);
    });

    test('a user with no roles at all is rejected', () {
      expect(_allowed(_user(), _authRecord()), isFalse);
    });

    test('verify() throws AdminLoginDeniedException with the user message', () {
      final profile = _user(roles: [UserRoles.driver]);

      expect(
        () => AdminLoginGuard.verify(
          profile: profile,
          authRecord: _authRecord(granted: [UserRoles.driver]),
        ),
        throwsA(
          isA<AdminLoginDeniedException>().having(
            (e) => e.message,
            'message',
            AdminLoginGuard.deniedMessage,
          ),
        ),
      );
    });
  });

  group('both records must agree (fail closed)', () {
    test('profile says admin but the backend mapping does not', () {
      final profile = _user(roles: [UserRoles.admin]);

      expect(_allowed(profile, _authRecord()), isFalse);
    });

    test('backend mapping says admin but the profile does not', () {
      final profile = _user(roles: [UserRoles.driver]);

      expect(
        _allowed(profile, _authRecord(granted: [UserRoles.admin])),
        isFalse,
      );
    });

    test('a missing authUsers record is rejected', () {
      final profile = _user(roles: [UserRoles.admin]);

      expect(_allowed(profile, null), isFalse);
    });

    test('a malformed roles node is rejected', () {
      final profile = _user(roles: [UserRoles.admin]);

      expect(
        _allowed(profile, {'status': 'active', 'roles': 'admin'}),
        isFalse,
      );
      expect(_allowed(profile, {'status': 'active'}), isFalse);
    });

    test('an admin flag that is not exactly true is rejected', () {
      final profile = _user(roles: [UserRoles.admin]);

      expect(
        _allowed(profile, {
          'status': 'active',
          'roles': {'admin': 'true'},
        }),
        isFalse,
      );
    });
  });

  group('account state and user type', () {
    test('a suspended Admin is rejected', () {
      final profile = _user(roles: [UserRoles.admin], status: 'suspended');

      expect(_allowed(profile, _authRecord(granted: [UserRoles.admin])), isFalse);
    });

    test('an inactive Admin is rejected', () {
      final profile = _user(roles: [UserRoles.admin], status: 'inactive');

      expect(_allowed(profile, _authRecord(granted: [UserRoles.admin])), isFalse);
    });

    test('an Admin whose authUsers record is not active is rejected', () {
      final profile = _user(roles: [UserRoles.admin]);

      expect(
        _allowed(
          profile,
          _authRecord(granted: [UserRoles.admin], status: 'suspended'),
        ),
        isFalse,
      );
    });

    test('an External user can never be an administrator', () {
      final profile = _user(
        userType: UserTypes.external,
        roles: [UserRoles.admin],
      );

      expect(_allowed(profile, _authRecord(granted: [UserRoles.admin])), isFalse);
    });
  });

  test('the guard never alters the roles it inspects', () {
    final profile = _user(roles: [UserRoles.driver]);

    _allowed(profile, _authRecord(granted: [UserRoles.driver]));

    expect(profile.roles, [UserRoles.driver]);
  });

  test('User Login is the default request', () {
    expect(LoginType.values.first, LoginType.user);
  });
}
