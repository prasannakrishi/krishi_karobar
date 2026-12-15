/// Platform-level (Enterprise Admin) authorization on the client.
///
/// Read from the Firebase ID token's namespaced `platform` custom claim only:
///
///   { "platform": { "v": 1, "roles": ["auditor", ...] } }
///
/// The existing business roles (`admin`, `super_admin`, ...) are never read
/// here, and no business profile is loaded. This is a UI gate; the Cloud
/// Functions backend verifies the token and permissions on every operation
/// (docs/architecture/ADMIN_BACKEND_SECURITY_DESIGN.md) and stays authoritative.
library;

const String kPlatformClaimKey = 'platform';
const int kPlatformClaimVersion = 1;

/// Platform roles, exactly as named in functions/src/auth/claims.ts.
const List<String> kPlatformRoles = [
  'platform_super_admin',
  'platform_admin',
  'database_manager',
  'auditor',
  'support_operator',
  'developer',
];

/// Resources each role may READ in production, used only to decide which
/// sidebar entries to show. Kept in step with functions/src/auth/permissions.ts
/// by a test in functions/ (src/clientParity.test.ts). `developer` has
/// database read only outside production, so it is not listed here.
const Map<String, List<String>> kPlatformReadableResources = {
  'platform_super_admin': [
    'database',
    'organizations',
    'users',
    'vehicles',
    'activities',
    'finance',
    'sync',
    'auditLogs',
    'systemLogs',
    'security',
    'configuration',
  ],
  'platform_admin': [
    'database',
    'organizations',
    'users',
    'vehicles',
    'activities',
    'finance',
    'sync',
    'auditLogs',
    'systemLogs',
    'security',
    'configuration',
  ],
  'database_manager': ['database'],
  'auditor': [
    'auditLogs',
    'database',
    'finance',
    'security',
    'sync',
    'systemLogs',
  ],
  'support_operator': ['users', 'organizations', 'activities', 'vehicles', 'sync'],
  'developer': ['systemLogs', 'sync', 'configuration'],
};

class PlatformAccess {
  const PlatformAccess(this.roles);

  /// No platform access. The result of anything missing or malformed.
  static const PlatformAccess none = PlatformAccess([]);

  final List<String> roles;

  bool get hasAccess => roles.isNotEmpty;

  bool canRead(String resource) => roles.any(
    (role) => kPlatformReadableResources[role]?.contains(resource) ?? false,
  );

  /// Fails closed: a missing claim, wrong version, wrong types or unknown role
  /// names never grant anything. Unknown role names are dropped.
  factory PlatformAccess.fromClaims(Map<String, dynamic>? claims) {
    final claim = claims?[kPlatformClaimKey];

    if (claim is! Map) return none;
    if (claim['v'] is! num || (claim['v'] as num) != kPlatformClaimVersion) {
      return none;
    }

    final raw = claim['roles'];
    if (raw is! List) return none;

    final roles = <String>[];
    for (final value in raw) {
      if (value is String &&
          kPlatformRoles.contains(value) &&
          !roles.contains(value)) {
        roles.add(value);
      }
    }

    return PlatformAccess(List.unmodifiable(roles));
  }
}
