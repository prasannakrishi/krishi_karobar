import 'dart:convert';

import 'package:http/http.dart' as http;

import 'platform_access.dart';

/// Asks the Cloud Functions backend who the caller is. The server verifies the
/// ID token (including revocation) and derives roles from the verified claims,
/// so its answer is authoritative; the client only displays it.
class PlatformWhoAmIClient {
  PlatformWhoAmIClient({required this.baseUrl, http.Client? client})
    : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;

  /// Returns the server-confirmed access, or [PlatformAccess.none] for any
  /// non-200 answer, malformed body or network failure (fail closed).
  Future<PlatformAccess> fetch(String idToken) async {
    try {
      final uri = Uri.parse('${baseUrl.replaceFirst(RegExp(r'/+$'), '')}/platformWhoAmI');
      final response = await _client
          .get(uri, headers: {'Authorization': 'Bearer $idToken'})
          .timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) return PlatformAccess.none;

      final body = jsonDecode(response.body);
      if (body is! Map || body['roles'] is! List) return PlatformAccess.none;

      return PlatformAccess.fromClaims({
        kPlatformClaimKey: {
          'v': kPlatformClaimVersion,
          'roles': body['roles'],
        },
      });
    } catch (_) {
      return PlatformAccess.none;
    }
  }
}
