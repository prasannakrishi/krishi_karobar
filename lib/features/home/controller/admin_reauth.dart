import 'package:firebase_auth/firebase_auth.dart';

/// Why a password confirmation was refused. Never a success in disguise.
enum AdminReauthFailure {
  emptyPassword,
  noPasswordCredential,
  incorrectPassword,
  offline,
  tooManyAttempts,
  unavailable,
}

class AdminReauthException implements Exception {
  const AdminReauthException(this.failure, this.message);

  final AdminReauthFailure failure;
  final String message;

  @override
  String toString() => message;
}

typedef ReauthenticateWithPassword = Future<void> Function(
  String email,
  String password,
);

/// Confirms the signed-in user's password with Firebase Auth.
///
/// There is no local fallback: when the account has no email/password
/// credential (for example an OTP-only session) or Firebase cannot be
/// reached, the confirmation fails closed with a specific reason.
class AdminReauth {
  AdminReauth._();

  static Future<void> verify({
    required String? email,
    required String password,
    required ReauthenticateWithPassword reauthenticate,
  }) async {
    final trimmed = password.trim();
    if (trimmed.isEmpty) {
      throw const AdminReauthException(
        AdminReauthFailure.emptyPassword,
        'Password is required.',
      );
    }

    final address = email?.trim() ?? '';
    if (address.isEmpty) {
      throw const AdminReauthException(
        AdminReauthFailure.noPasswordCredential,
        'This session cannot confirm a password. Sign in with your '
        'password, or ask an Admin to delete these records.',
      );
    }

    try {
      await reauthenticate(address, trimmed);
    } on FirebaseAuthException catch (e) {
      throw AdminReauthException(_failureOf(e.code), _messageOf(e.code));
    } catch (_) {
      throw const AdminReauthException(
        AdminReauthFailure.unavailable,
        'Password confirmation is unavailable right now. Try again.',
      );
    }
  }

  static AdminReauthFailure _failureOf(String code) {
    switch (code) {
      case 'wrong-password':
      case 'invalid-credential':
      case 'invalid-login-credentials':
        return AdminReauthFailure.incorrectPassword;
      case 'network-request-failed':
        return AdminReauthFailure.offline;
      case 'too-many-requests':
        return AdminReauthFailure.tooManyAttempts;
      default:
        return AdminReauthFailure.unavailable;
    }
  }

  static String _messageOf(String code) {
    switch (_failureOf(code)) {
      case AdminReauthFailure.incorrectPassword:
        return 'Incorrect password. Try again.';
      case AdminReauthFailure.offline:
        return 'Password confirmation needs an internet connection.';
      case AdminReauthFailure.tooManyAttempts:
        return 'Too many attempts. Wait a moment and try again.';
      default:
        return 'Password confirmation is unavailable right now. Try again.';
    }
  }
}
