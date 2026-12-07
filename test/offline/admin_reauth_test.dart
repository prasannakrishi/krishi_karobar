import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/features/home/controller/admin_reauth.dart';

void main() {
  Future<AdminReauthException> failure(
    String? email,
    String password,
    ReauthenticateWithPassword reauth,
  ) async {
    try {
      await AdminReauth.verify(
        email: email,
        password: password,
        reauthenticate: reauth,
      );
    } on AdminReauthException catch (e) {
      return e;
    }
    fail('verification must not succeed');
  }

  test('an arbitrary six-character password is never accepted', () async {
    var called = false;
    final e = await failure(null, 'abcdef', (_, __) async => called = true);
    expect(e.failure, AdminReauthFailure.noPasswordCredential);
    expect(called, isFalse);
  });

  test('an empty email never reaches Firebase', () async {
    var called = false;
    final e = await failure('  ', 'abcdef', (_, __) async => called = true);
    expect(e.failure, AdminReauthFailure.noPasswordCredential);
    expect(called, isFalse);
  });

  test('an empty password is refused', () async {
    final e = await failure('a@b.c', '   ', (_, __) async {});
    expect(e.failure, AdminReauthFailure.emptyPassword);
  });

  test('a correct password re-authenticates with the trimmed value', () async {
    String? gotEmail;
    String? gotPassword;
    await AdminReauth.verify(
      email: 'a@b.c',
      password: ' secret1 ',
      reauthenticate: (email, password) async {
        gotEmail = email;
        gotPassword = password;
      },
    );
    expect(gotEmail, 'a@b.c');
    expect(gotPassword, 'secret1');
  });

  test('Firebase rejections keep a specific, non-success outcome', () async {
    Future<AdminReauthFailure> codeOf(String code) async => (await failure(
      'a@b.c',
      'secret1',
      (_, __) async => throw FirebaseAuthException(code: code),
    )).failure;

    expect(
      await codeOf('wrong-password'),
      AdminReauthFailure.incorrectPassword,
    );
    expect(
      await codeOf('invalid-credential'),
      AdminReauthFailure.incorrectPassword,
    );
    expect(await codeOf('network-request-failed'), AdminReauthFailure.offline);
    expect(
      await codeOf('too-many-requests'),
      AdminReauthFailure.tooManyAttempts,
    );
    expect(await codeOf('something-else'), AdminReauthFailure.unavailable);
  });

  test('an unexpected error fails closed', () async {
    final e = await failure(
      'a@b.c',
      'secret1',
      (_, __) async => throw StateError('boom'),
    );
    expect(e.failure, AdminReauthFailure.unavailable);
  });
}
