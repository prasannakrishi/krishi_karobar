import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:krishi_karobar/portal/admin/platform_whoami_client.dart';

void main() {
  PlatformWhoAmIClient clientFor(http.Response Function(http.Request) handler) =>
      PlatformWhoAmIClient(
        baseUrl: 'http://localhost:5001/demo/asia-south1/',
        client: MockClient((r) async => handler(r)),
      );

  test('sends the bearer token to /platformWhoAmI and parses roles', () async {
    late http.Request seen;
    final client = clientFor((r) {
      seen = r;
      return http.Response(
        jsonEncode({'uid': 'u', 'roles': ['auditor'], 'grants': []}),
        200,
      );
    });

    final access = await client.fetch('tok');

    expect(seen.url.path, endsWith('/platformWhoAmI'));
    expect(seen.headers['Authorization'], 'Bearer tok');
    expect(access.roles, ['auditor']);
  });

  test('non-200 answers give no access', () async {
    for (final status in [401, 403, 500]) {
      final access = await clientFor((_) => http.Response('{}', status)).fetch('t');
      expect(access.hasAccess, isFalse, reason: 'status $status');
    }
  });

  test('malformed body and network errors fail closed', () async {
    expect((await clientFor((_) => http.Response('nope', 200)).fetch('t')).hasAccess, isFalse);
    final failing = PlatformWhoAmIClient(
      baseUrl: 'http://x',
      client: MockClient((_) async => throw Exception('offline')),
    );
    expect((await failing.fetch('t')).hasAccess, isFalse);
  });

  test('server-granted unknown roles are dropped', () async {
    final access = await clientFor(
      (_) => http.Response(jsonEncode({'roles': ['platform_super_admin', 'root']}), 200),
    ).fetch('t');
    expect(access.roles, ['platform_super_admin']);
  });
}
