import 'dart:async';

import 'package:firebase_core/firebase_core.dart' show FirebaseException;

import '../../utils/exceptions/app_exceptions.dart';
import '../offline_constants.dart';
import '../offline_exceptions.dart';

/// How the engine treats a failed sync step.
class SyncFailure {
  const SyncFailure({
    required this.category,
    required this.message,
    this.retryable = true,
    this.pausesRun = false,
  });

  /// A [SyncErrorCategory] value, persisted on the queue entry.
  final String category;
  final String message;

  /// Transient: retried automatically with backoff. Permanent failures stop
  /// until the user retries manually.
  final bool retryable;

  /// The whole run should stop: every other entry would fail the same way
  /// (no signed-in user, no access). The entry is released unchanged and its
  /// attempt counter is not consumed.
  final bool pausesRun;
}

/// Maps any exception thrown while syncing to a [SyncFailure].
class SyncErrorClassifier {
  SyncErrorClassifier._();

  static const Set<String> _permissionCodes = {
    'permission-denied',
    'permission_denied',
  };

  static const Set<String> _authCodes = {
    'unauthenticated',
    'user-token-expired',
    'invalid-user-token',
    'expired-token',
    'user-not-found',
    'user-disabled',
  };

  static const Set<String> _transientCodes = {
    'unavailable',
    'network-error',
    'network_error',
    'disconnected',
    'deadline-exceeded',
    'timeout',
    'cancelled',
    'overridden-by-set',
    'max-retries',
    'data-stale',
    'resource-exhausted',
    'aborted',
  };

  static const Set<String> _permanentCodes = {
    'invalid-argument',
    'invalid-path',
    'invalid-data',
    'failed-precondition',
    'not-found',
    'already-exists',
  };

  static SyncFailure classify(Object error) {
    if (error is SyncPreparationException) {
      return SyncFailure(
        category: SyncErrorCategory.validation,
        message: error.message,
        retryable: false,
      );
    }
    if (error is OfflineDataException) {
      return SyncFailure(
        category: SyncErrorCategory.validation,
        message: error.message,
        retryable: false,
      );
    }
    if (error is TimeoutException) {
      return SyncFailure(
        category: SyncErrorCategory.network,
        message: 'Firebase did not answer in time.',
      );
    }
    if (error is FirebaseException) {
      return _fromCode(error.code, error.message ?? error.toString());
    }
    if (error is AuthenticationException) {
      return SyncFailure(
        category: SyncErrorCategory.unauthenticated,
        message: error.message,
        pausesRun: true,
      );
    }
    if (error is AuthorizationException || error is RecordAccessException) {
      return SyncFailure(
        category: SyncErrorCategory.permission,
        message: (error as AppException).message,
        retryable: false,
      );
    }
    if (error is DataValidationException) {
      return SyncFailure(
        category: SyncErrorCategory.validation,
        message: error.message,
        retryable: false,
      );
    }
    if (error is NetworkException) {
      return SyncFailure(
        category: SyncErrorCategory.network,
        message: error.message,
      );
    }
    if (error is AppException) {
      final code = error.code;
      if (code != null && code.isNotEmpty) {
        return _fromCode(code, error.message);
      }
      return SyncFailure(
        category: SyncErrorCategory.server,
        message: error.message,
      );
    }
    if (error is StateError) {
      // Read-back mismatch and similar: Firebase may simply not have caught
      // up yet, so it is retried, never treated as a permanent rejection.
      return SyncFailure(
        category: SyncErrorCategory.server,
        message: error.message,
      );
    }
    return SyncFailure(
      category: SyncErrorCategory.unknown,
      message: error.toString(),
    );
  }

  static SyncFailure _fromCode(String rawCode, String message) {
    final code = rawCode.toLowerCase().replaceAll('_', '-');
    final text = message.toLowerCase();

    if (_permissionCodes.contains(rawCode.toLowerCase()) ||
        _permissionCodes.contains(code) ||
        text.contains('permission denied')) {
      return SyncFailure(
        category: SyncErrorCategory.permission,
        message: 'Firebase permission denied: $message',
        retryable: false,
      );
    }
    if (_authCodes.contains(code)) {
      return SyncFailure(
        category: SyncErrorCategory.unauthenticated,
        message: message,
        pausesRun: true,
      );
    }
    if (_transientCodes.contains(code)) {
      return SyncFailure(
        category: SyncErrorCategory.network,
        message: message,
      );
    }
    if (_permanentCodes.contains(code)) {
      return SyncFailure(
        category: SyncErrorCategory.validation,
        message: message,
        retryable: false,
      );
    }
    return SyncFailure(category: SyncErrorCategory.server, message: message);
  }
}
