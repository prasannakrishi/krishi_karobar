import 'package:sembast/sembast.dart';

import '../offline_constants.dart';
import '../offline_models.dart';

/// One row a schema migration set aside instead of guessing its workspace.
class QuarantinedEntry {
  const QuarantinedEntry({
    required this.quarantineId,
    required this.sourceStore,
    required this.sourceKey,
    required this.reason,
    required this.value,
    this.detail,
  });

  factory QuarantinedEntry.fromMap(Map<String, Object?> map) {
    final raw = map['value'];
    return QuarantinedEntry(
      quarantineId: map['quarantineId']?.toString() ?? '',
      sourceStore: map['sourceStore']?.toString() ?? '',
      sourceKey: map['sourceKey']?.toString() ?? '',
      reason: map['reason']?.toString() ?? '',
      detail: map['detail']?.toString(),
      value: raw is Map ? deepCopyMap(raw) : <String, Object?>{},
    );
  }

  final String quarantineId;
  final String sourceStore;
  final String sourceKey;
  final String reason;
  final String? detail;

  /// The complete original row, exactly as it was stored before migration.
  final Map<String, Object?> value;
}

/// Read-only access to `migration_quarantine`. Nothing in the app deletes
/// from this store: a quarantined row leaves only through an explicit,
/// reviewed recovery (see `docs/architecture/OFFLINE_SCHEMA_V3_MIGRATION.md`).
class MigrationQuarantineDao {
  MigrationQuarantineDao(this._db);

  final Database _db;
  final StoreRef<String, Map<String, Object?>> _store = stringMapStoreFactory
      .store(OfflineStores.migrationQuarantine);

  Future<List<QuarantinedEntry>> list({DatabaseClient? client}) async {
    final snapshots = await _store.find(client ?? _db);
    return [for (final s in snapshots) QuarantinedEntry.fromMap(s.value)];
  }

  Future<int> count({DatabaseClient? client}) => _store.count(client ?? _db);
}
