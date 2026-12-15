import '../../../models/models.dart';
import '../../../services/authorization_service.dart';

/// Which option the person picked on the web login screen.
///
/// This is only a *request*. Both options sign in through the same
/// phone + OTP flow and end in a session that carries exactly the roles
/// stored on the person's own record - choosing [admin] never adds one.
enum LoginType { user, admin }

/// Thrown when someone signs in through Admin Login without being an
/// authorized administrator.
class AdminLoginDeniedException implements Exception {
  const AdminLoginDeniedException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Decides whether an OTP-verified account may continue through Admin Login.
///
/// Two independent sources must both say "administrator":
///  1. the business record (`users/{id}`), checked through the central
///     [Authz] matrix so the role must also carry administrator permissions;
///  2. the backend mapping (`authUsers/{uid}/roles`), which is the record the
///     Realtime Database rules actually enforce.
///
/// Any missing or disagreeing source fails closed. This only ever *denies*:
/// it never creates, changes or elevates a role or permission.
class AdminLoginGuard {
  AdminLoginGuard._();

  static const String deniedMessage =
      'This phone number is not authorized for Admin Login. '
      'Please use User Login instead.';

  static const List<String> adminRoles = [
    UserRoles.superAdmin,
    UserRoles.admin,
  ];

  /// Held by Super Admin and Admin only; Manager and below do not have it.
  static const String _adminPermission = Permissions.settingsEdit;

  static bool isAuthorized({
    required UserModel profile,
    required Map<String, dynamic>? authRecord,
  }) {
    return _profileIsAdmin(profile) && _backendGrantsAdmin(authRecord);
  }

  /// Throws [AdminLoginDeniedException] unless [isAuthorized].
  static void verify({
    required UserModel profile,
    required Map<String, dynamic>? authRecord,
  }) {
    if (!isAuthorized(profile: profile, authRecord: authRecord)) {
      throw const AdminLoginDeniedException(deniedMessage);
    }
  }

  static bool _profileIsAdmin(UserModel profile) {
    // can() already requires an authenticated, active, non-guest user.
    if (!Authz.can(_adminPermission, actor: profile)) return false;

    return adminRoles.any(
      (role) =>
          profile.hasRole(role) &&
          UserRoles.isAllowedForUserType(role, profile.userType),
    );
  }

  static bool _backendGrantsAdmin(Map<String, dynamic>? authRecord) {
    if (authRecord == null) return false;

    final status = authRecord['status']?.toString().trim().toLowerCase();
    if (status != 'active') return false;

    final roles = authRecord['roles'];
    if (roles is! Map) return false;

    return adminRoles.any((role) => roles[role] == true);
  }
}
