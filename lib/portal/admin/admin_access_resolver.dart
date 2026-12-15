import 'package:firebase_auth/firebase_auth.dart';

import 'admin_config.dart';
import 'platform_access.dart';
import 'platform_whoami_client.dart';

/// Resolves a signed-in Firebase user to platform access.
///
/// Always forces a token refresh so recently granted or revoked claims are
/// seen, and never consults business roles or the business profile.
class AdminAccessResolver {
  AdminAccessResolver({PlatformWhoAmIClient? whoAmI})
    : _whoAmI =
          whoAmI ??
          (AdminConfig.apiBaseUrl.isEmpty
              ? null
              : PlatformWhoAmIClient(baseUrl: AdminConfig.apiBaseUrl));

  final PlatformWhoAmIClient? _whoAmI;

  Future<PlatformAccess> resolve(User user) async {
    try {
      final result = await user.getIdTokenResult(true);
      final fromClaims = PlatformAccess.fromClaims(result.claims);
      if (!fromClaims.hasAccess) return PlatformAccess.none;

      final api = _whoAmI;
      final token = result.token;
      if (api == null) return fromClaims;
      if (token == null) return PlatformAccess.none;

      // Server confirmation wins, including when it grants less.
      return await api.fetch(token);
    } catch (_) {
      return PlatformAccess.none;
    }
  }
}
