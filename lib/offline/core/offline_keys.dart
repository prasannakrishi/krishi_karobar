import '../offline_exceptions.dart';

/// The parts of a record key `environment|owner|entityType|recordId`.
class OfflineKeyParts {
  const OfflineKeyParts({
    required this.environment,
    required this.ownerUserId,
    required this.entityType,
    required this.recordId,
  });

  final String environment;
  final String ownerUserId;
  final String entityType;
  final String recordId;

  String get workspaceId => '$environment${OfflineKeys.separator}$ownerUserId';

  @override
  bool operator ==(Object other) =>
      other is OfflineKeyParts &&
      other.environment == environment &&
      other.ownerUserId == ownerUserId &&
      other.entityType == entityType &&
      other.recordId == recordId;

  @override
  int get hashCode =>
      Object.hash(environment, ownerUserId, entityType, recordId);

  @override
  String toString() => 'OfflineKeyParts($workspaceId, $entityType, $recordId)';
}

/// The only place Sembast keys of `ops_records`, `sync_queue`,
/// `ref_snapshot` and `sync_conflicts` are built or taken apart.
///
/// * Record, queue entry and snapshot key:
///   `environment|owner|entityType|recordId`
///   (that is `workspaceId|entityType|recordId`).
/// * Conflict key: `environment|owner|conflictId`.
///
/// A workspace id is exactly `environment|owner`: two non-empty, trimmed
/// parts. An entity type holds no separator. Only the LAST part of a key (the
/// record id) may contain `|`, so every key still splits back into the same
/// parts it was built from and two workspaces can never produce one key.
class OfflineKeys {
  OfflineKeys._();

  static const String separator = '|';

  static bool _isSegment(String value) =>
      value.isNotEmpty && value.trim() == value;

  /// `environment|owner`, nothing else (no vehicle part, no blanks).
  static bool isWorkspaceId(String? value) {
    if (value == null) return false;
    final parts = value.split(separator);
    return parts.length == 2 && parts.every(_isSegment);
  }

  static bool isEntityType(String? value) =>
      value != null && _isSegment(value) && !value.contains(separator);

  /// A record id may contain `|`: it is always the last part of a key.
  static bool isRecordId(String? value) => value != null && _isSegment(value);

  /// Key of a business record, its queue entry or its reference snapshot.
  static String record(
    String workspaceId,
    String entityType,
    String recordId,
  ) {
    requireWorkspaceId(workspaceId);
    if (!isEntityType(entityType)) {
      throw OfflineDataException.invalid(
        message: 'The record type is invalid.',
        details: 'entityType "$entityType"',
      );
    }
    if (!isRecordId(recordId)) {
      throw OfflineDataException.invalid(
        message: 'The record id is invalid.',
        details: 'recordId "$recordId"',
      );
    }
    return '$workspaceId$separator$entityType$separator$recordId';
  }

  /// Key of a sync conflict.
  static String conflict(String workspaceId, String conflictId) {
    requireWorkspaceId(workspaceId);
    if (!isEntityType(conflictId)) {
      throw OfflineDataException.invalid(
        message: 'The conflict id is invalid.',
        details: 'conflictId "$conflictId"',
      );
    }
    return '$workspaceId$separator$conflictId';
  }

  /// Throws [OfflineScopeException] for a missing or malformed workspace id.
  static void requireWorkspaceId(String? workspaceId) {
    if (!isWorkspaceId(workspaceId)) {
      throw OfflineScopeException.invalid(
        details: 'workspaceId "${workspaceId ?? ''}" is not environment|owner',
      );
    }
  }

  /// Splits a record key, or returns `null` when it is not in the
  /// `environment|owner|entityType|recordId` shape.
  static OfflineKeyParts? tryParseRecord(String key) {
    final parts = key.split(separator);
    if (parts.length < 4) return null;

    final environment = parts[0];
    final owner = parts[1];
    final type = parts[2];
    final recordId = parts.sublist(3).join(separator);

    if (!_isSegment(environment) ||
        !_isSegment(owner) ||
        !isEntityType(type) ||
        !isRecordId(recordId)) {
      return null;
    }

    return OfflineKeyParts(
      environment: environment,
      ownerUserId: owner,
      entityType: type,
      recordId: recordId,
    );
  }

  static OfflineKeyParts parseRecord(String key) {
    final parts = tryParseRecord(key);
    if (parts == null) {
      throw OfflineDataException.invalid(
        message: 'The stored record key is malformed.',
        details: 'key "$key"',
      );
    }
    return parts;
  }

  /// `(workspaceId, conflictId)` of a conflict key, or `null`.
  static (String, String)? tryParseConflict(String key) {
    final parts = key.split(separator);
    if (parts.length != 3) return null;

    final workspaceId = '${parts[0]}$separator${parts[1]}';
    if (!isWorkspaceId(workspaceId) || !isEntityType(parts[2])) return null;

    return (workspaceId, parts[2]);
  }
}
