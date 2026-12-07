import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sembast/sembast.dart';

import '../offline_constants.dart';
import '../offline_exceptions.dart';
import '../offline_models.dart';
import 'offline_keys.dart';
import 'record_index.dart';
import 'workspace_scope.dart';

/// Database version and migrations for the single offline Sembast database.
///
/// Version history
///  * 1 - original layout (one workspace per owner+vehicle, records keyed by
///    whatever entity spelling the caller used, snapshots keyed by
///    `users.id`).
///  * 2 - one workspace per environment+owner (`environment|owner`),
///    vehicle as a record-level indexed field, canonical entity and
///    reference types, flat index fields and tombstone fields on
///    `ops_records`, reference snapshots in the same workspace namespace.
///    Keys were still `entityType|recordId` (no workspace in the key).
///  * 3 - workspace-scoped composite keys in `ops_records`, `sync_queue` and
///    `ref_snapshot` (`environment|owner|entityType|recordId`) and
///    `sync_conflicts` (`environment|owner|conflictId`), see [OfflineKeys].
///    Rows that cannot be re-keyed without guessing a workspace move into
///    the `migration_quarantine` store, whole and recoverable.
///
/// Rollback: a migrated file cannot be opened by an older app version -
/// restore the pre-upgrade copy of the `kk_offline_<env>.db` file instead
/// (`DatabaseBackup`, written before the first upgrade on Android). The
/// migration itself is atomic: it runs in ONE transaction together with its
/// own verification, so if anything throws nothing is changed and the app
/// starts without offline storage (see `OfflineStorage.initializationError`).
///
/// Migrations only add, re-key or re-home data. They never delete a
/// business record, queue entry, conflict or snapshot: a row that cannot be
/// moved safely is quarantined, not dropped. They are safe to run twice.
class OfflineSchema {
  OfflineSchema._();

  static const int version = 3;

  /// What the last [migrate] run did (`null` when it migrated nothing).
  static MigrationReport? lastReport;

  /// Test hook: runs inside the migration transaction after every row moved
  /// and was verified, just before commit. Throwing from it proves that the
  /// whole migration rolls back.
  @visibleForTesting
  static FutureOr<void> Function()? beforeCommitHook;

  /// Sembast `onVersionChanged` callback. [environment] names the database
  /// (`dev` / `prod`); it resolves v1 snapshots that were keyed by user id.
  static Future<void> migrate(
    Database db,
    int oldVersion,
    int newVersion, {
    required String environment,
  }) async {
    // 0 = brand-new file: nothing to migrate.
    if (oldVersion == 0) return;

    // A newer file than this app knows is never touched or reinterpreted:
    // opening it with older code would read keys it does not understand.
    if (oldVersion > newVersion) {
      throw OfflineStorageException.downgradeRefused(
        details: 'database version $oldVersion, app schema $newVersion',
      );
    }
    if (oldVersion == newVersion) return;

    try {
      lastReport = await db.transaction((txn) async {
        if (oldVersion < 2) await _v1ToV2(txn, environment);

        MigrationReport? report;
        if (oldVersion < 3) report = await _v2ToV3(txn);

        await beforeCommitHook?.call();
        return report;
      });
    } catch (error) {
      throw OfflineStorageException.migrationFailed(details: error);
    }
  }

  static final _ops = stringMapStoreFactory.store(OfflineStores.opsRecords);
  static final _queue = stringMapStoreFactory.store(OfflineStores.syncQueue);
  static final _conflicts = stringMapStoreFactory.store(
    OfflineStores.syncConflicts,
  );
  static final _snapshots = stringMapStoreFactory.store(
    OfflineStores.refSnapshot,
  );
  static final _quarantine = stringMapStoreFactory.store(
    OfflineStores.migrationQuarantine,
  );

  /// v1/v2 keys: `entityType|recordId`, no workspace part.
  static String _legacyKey(String entityType, String recordId) =>
      '$entityType|$recordId';

  static Future<void> _v1ToV2(DatabaseClient txn, String environment) async {
    for (final snap in await _ops.find(txn)) {
      await _migrateRecord(txn, snap.key, snap.value);
    }

    for (final snap in await _snapshots.find(txn)) {
      await _migrateSnapshot(txn, snap.key, snap.value, environment);
    }

    await _migrateWorkspaceMeta(txn);
  }

  static Future<void> _migrateRecord(
    DatabaseClient txn,
    String oldKey,
    Map<String, Object?> value,
  ) async {
    final oldType = value['entityType']?.toString() ?? '';
    final recordId = value['recordId']?.toString() ?? '';
    if (oldType.isEmpty || recordId.isEmpty) return;

    final type = SyncEntity.canonical(oldType);
    final newKey = _legacyKey(type, recordId);

    // Never overwrite a different record that already owns the new key.
    if (newKey != oldKey && await _ops.record(newKey).exists(txn)) return;

    final data = value['data'] is Map
        ? deepCopyMap(value['data']! as Map)
        : <String, Object?>{};

    final oldWorkspace = value['workspaceId']?.toString() ?? '';
    final workspace = _targetWorkspace(oldWorkspace);
    final scopeVehicle = _legacyVehicleOf(oldWorkspace);

    final index = LocalRecordIndex.derive(
      entityType: type,
      recordId: recordId,
      data: data,
      scopeVehicleId: scopeVehicle,
    );

    final migrated = Map<String, Object?>.from(value)
      ..['entityType'] = type
      ..['workspaceId'] = workspace
      // Keep a vehicle an earlier run (or the old workspace) supplied when
      // the record itself names none, so re-running is a no-op.
      ..['vehicleId'] = index.vehicleId.isNotEmpty
          ? index.vehicleId
          : (value['vehicleId']?.toString() ?? '')
      ..['customerId'] = index.customerId
      ..['recordStatus'] = index.status
      ..['ownerType'] = value['ownerType']?.toString() ?? ''
      ..['deletedAt'] = value['deletedAt']
      ..['isDeleted'] = value['deletedAt'] != null;

    await _ops.record(newKey).put(txn, migrated);
    if (newKey != oldKey) await _ops.record(oldKey).delete(txn);

    final queueValue = await _queue.record(oldKey).get(txn);
    if (queueValue != null) {
      final movedQueue = Map<String, Object?>.from(queueValue)
        ..['entityType'] = type
        ..['workspaceId'] = workspace
        ..['queueId'] = newKey;
      await _queue.record(newKey).put(txn, movedQueue);
      if (newKey != oldKey) await _queue.record(oldKey).delete(txn);
    }

    if (type != oldType || workspace != oldWorkspace) {
      final related = await _conflicts.find(
        txn,
        finder: Finder(
          filter: Filter.and([
            Filter.equals('entityType', oldType),
            Filter.equals('recordId', recordId),
          ]),
        ),
      );
      for (final conflict in related) {
        await _conflicts
            .record(conflict.key)
            .put(
              txn,
              Map<String, Object?>.from(conflict.value)
                ..['entityType'] = type
                ..['workspaceId'] = workspace,
            );
      }
    }
  }

  static Future<void> _migrateSnapshot(
    DatabaseClient txn,
    String oldKey,
    Map<String, Object?> value,
    String environment,
  ) async {
    final oldType = value['type']?.toString() ?? '';
    final recordId = value['recordId']?.toString() ?? '';
    if (oldType.isEmpty || recordId.isEmpty) return;

    final type = ReferenceType.canonical(oldType);
    final newKey = _legacyKey(type, recordId);

    final oldWorkspace = value['workspaceId']?.toString() ?? '';
    // v1 snapshots were keyed by the bare user id (cache layer) or by the
    // old vehicle workspace id (engine).
    var workspace = _targetWorkspace(oldWorkspace);
    if (!oldWorkspace.contains('|') && oldWorkspace.isNotEmpty) {
      workspace = WorkspaceScope.idFor(environment, oldWorkspace);
    }

    final migrated = Map<String, Object?>.from(value)
      ..['type'] = type
      ..['workspaceId'] = workspace;

    if (newKey != oldKey) {
      final existing = await _snapshots.record(newKey).get(txn);
      final existingLoaded = existing?['loadedAt']?.toString() ?? '';
      final incomingLoaded = value['loadedAt']?.toString() ?? '';
      // Snapshots are replaceable copies of server data: keep the newer.
      if (existing == null || incomingLoaded.compareTo(existingLoaded) > 0) {
        await _snapshots.record(newKey).put(txn, migrated);
      }
      await _snapshots.record(oldKey).delete(txn);
    } else {
      await _snapshots.record(oldKey).put(txn, migrated);
    }
  }

  /// `environment|owner|vehicle` -> `environment|owner`. Anything not in
  /// that shape is left as it is (kept, counted as unsynced, never dropped).
  static String _targetWorkspace(String workspaceId) {
    final parts = workspaceId.split('|');
    if (parts.length < 2 || parts[0].isEmpty || parts[1].isEmpty) {
      return workspaceId;
    }
    return WorkspaceScope.idFor(parts[0], parts[1]);
  }

  /// The vehicle a v1 workspace was opened for, used as the record's
  /// vehicle only when the record itself names none. Placeholders are not
  /// vehicles.
  static String? _legacyVehicleOf(String workspaceId) {
    final parts = workspaceId.split('|');
    if (parts.length != 3) return null;
    final vehicle = parts[2];
    if (vehicle.isEmpty || vehicle == 'default' || vehicle == '_global') {
      return null;
    }
    return vehicle;
  }

  /// The single `current` workspace descriptor follows the new id; its
  /// vehicle field is dropped.
  static Future<void> _migrateWorkspaceMeta(DatabaseClient txn) async {
    final store = stringMapStoreFactory.store(OfflineStores.workspaceMeta);
    final current = await store.record('current').get(txn);
    if (current == null) return;

    final migrated = Map<String, Object?>.from(current)
      ..['workspaceId'] = _targetWorkspace(
        current['workspaceId']?.toString() ?? '',
      )
      ..remove('vehicleId');
    await store.record('current').put(txn, migrated);
  }

  // -------------------------------------------------------------------------
  // v2 -> v3: workspace-scoped composite keys
  // -------------------------------------------------------------------------

  static StoreRef<String, Map<String, Object?>> _storeOf(String name) {
    switch (name) {
      case OfflineStores.opsRecords:
        return _ops;
      case OfflineStores.syncQueue:
        return _queue;
      case OfflineStores.syncConflicts:
        return _conflicts;
      default:
        return _snapshots;
    }
  }

  /// Plans every row first (reads only), then applies the plan, then
  /// verifies it - all inside the caller's transaction. A row is either
  /// re-keyed under its OWN workspace or quarantined whole; it is never
  /// assigned to a workspace it did not name and never dropped.
  static Future<MigrationReport> _v2ToV3(DatabaseClient txn) async {
    final ops = await _ops.find(txn);
    final queue = await _queue.find(txn);
    final conflicts = await _conflicts.find(txn);
    final snapshots = await _snapshots.find(txn);

    final before = <String, int>{
      OfflineStores.opsRecords: ops.length,
      OfflineStores.syncQueue: queue.length,
      OfflineStores.syncConflicts: conflicts.length,
      OfflineStores.refSnapshot: snapshots.length,
    };

    final plan = <_Step>[];
    final claimed = <String, Map<String, String>>{
      for (final store in before.keys) store: <String, String>{},
    };

    // The new key is free when no other row of this store holds it or is
    // about to.
    Future<bool> keyTaken(String store, String oldKey, String newKey) async {
      final owner = claimed[store]![newKey];
      if (owner != null && owner != oldKey) return true;
      if (newKey == oldKey) return false;
      return _storeOf(store).record(newKey).exists(txn);
    }

    // ---- records, each with the queue entry that shares its old key ------
    final queueByKey = {for (final q in queue) q.key: q};
    final handledQueue = <String>{};

    for (final snap in ops) {
      final oldKey = snap.key;
      final keyed = _recordKey(oldKey, snap.value);
      final entry = queueByKey[oldKey];

      String? reason = keyed.reason;
      String? detail = keyed.detail;

      if (reason == null && entry != null) {
        final entryKeyed = _recordKey(oldKey, entry.value);
        if (entryKeyed.reason != null || entryKeyed.newKey != keyed.newKey) {
          reason = 'record-queue-mismatch';
          detail =
              'the record and its queue entry name different workspaces '
              'or records';
        }
      }

      if (reason == null &&
          await keyTaken(OfflineStores.opsRecords, oldKey, keyed.newKey!)) {
        reason = 'target-key-taken';
        detail = 'another row already holds "${keyed.newKey}"';
      }
      if (reason == null &&
          entry != null &&
          await keyTaken(OfflineStores.syncQueue, oldKey, keyed.newKey!)) {
        reason = 'target-key-taken';
        detail = 'another queue entry already holds "${keyed.newKey}"';
      }

      if (reason == null) {
        final newKey = keyed.newKey!;
        claimed[OfflineStores.opsRecords]![newKey] = oldKey;
        plan.add(
          _Step.move(
            OfflineStores.opsRecords,
            oldKey,
            newKey,
            Map<String, Object?>.from(snap.value)
              ..['entityType'] = keyed.entityType,
          ),
        );

        if (entry != null) {
          handledQueue.add(oldKey);
          claimed[OfflineStores.syncQueue]![newKey] = oldKey;
          plan.add(
            _Step.move(
              OfflineStores.syncQueue,
              oldKey,
              newKey,
              Map<String, Object?>.from(entry.value)
                ..['entityType'] = keyed.entityType
                ..['queueId'] = newKey,
            ),
          );
        }
      } else {
        plan.add(
          _Step.quarantine(
            OfflineStores.opsRecords,
            oldKey,
            snap.value,
            reason,
            detail,
          ),
        );
        if (entry != null) {
          handledQueue.add(oldKey);
          plan.add(
            _Step.quarantine(
              OfflineStores.syncQueue,
              oldKey,
              entry.value,
              'paired-record-quarantined',
              'its record was quarantined: $reason',
            ),
          );
        }
      }
    }

    // ---- queue entries whose record is not in this database --------------
    for (final snap in queue) {
      final oldKey = snap.key;
      if (handledQueue.contains(oldKey)) continue;

      final keyed = _recordKey(oldKey, snap.value);
      String? reason = keyed.reason;
      String? detail = keyed.detail;

      if (reason == null &&
          await keyTaken(OfflineStores.syncQueue, oldKey, keyed.newKey!)) {
        reason = 'target-key-taken';
        detail = 'another queue entry already holds "${keyed.newKey}"';
      }

      if (reason == null) {
        final newKey = keyed.newKey!;
        claimed[OfflineStores.syncQueue]![newKey] = oldKey;
        plan.add(
          _Step.move(
            OfflineStores.syncQueue,
            oldKey,
            newKey,
            Map<String, Object?>.from(snap.value)
              ..['entityType'] = keyed.entityType
              ..['queueId'] = newKey,
          ),
        );
      } else {
        plan.add(
          _Step.quarantine(
            OfflineStores.syncQueue,
            oldKey,
            snap.value,
            reason,
            detail,
          ),
        );
      }
    }

    // ---- conflicts (resolved ones too) ------------------------------------
    for (final snap in conflicts) {
      final oldKey = snap.key;
      final keyed = _conflictKey(oldKey, snap.value);
      String? reason = keyed.reason;
      String? detail = keyed.detail;

      if (reason == null &&
          await keyTaken(OfflineStores.syncConflicts, oldKey, keyed.newKey!)) {
        reason = 'target-key-taken';
        detail = 'another conflict already holds "${keyed.newKey}"';
      }

      if (reason == null) {
        final newKey = keyed.newKey!;
        claimed[OfflineStores.syncConflicts]![newKey] = oldKey;
        plan.add(
          _Step.move(
            OfflineStores.syncConflicts,
            oldKey,
            newKey,
            Map<String, Object?>.from(snap.value)
              ..['conflictId'] = keyed.recordId,
          ),
        );
      } else {
        plan.add(
          _Step.quarantine(
            OfflineStores.syncConflicts,
            oldKey,
            snap.value,
            reason,
            detail,
          ),
        );
      }
    }

    // ---- reference snapshots ----------------------------------------------
    for (final snap in snapshots) {
      final oldKey = snap.key;
      final keyed = _snapshotKey(oldKey, snap.value);
      String? reason = keyed.reason;
      String? detail = keyed.detail;

      if (reason == null &&
          await keyTaken(OfflineStores.refSnapshot, oldKey, keyed.newKey!)) {
        reason = 'target-key-taken';
        detail = 'another snapshot already holds "${keyed.newKey}"';
      }

      if (reason == null) {
        final newKey = keyed.newKey!;
        claimed[OfflineStores.refSnapshot]![newKey] = oldKey;
        plan.add(
          _Step.move(
            OfflineStores.refSnapshot,
            oldKey,
            newKey,
            Map<String, Object?>.from(snap.value)..['type'] = keyed.entityType,
          ),
        );
      } else {
        plan.add(
          _Step.quarantine(
            OfflineStores.refSnapshot,
            oldKey,
            snap.value,
            reason,
            detail,
          ),
        );
      }
    }

    // ---- apply -----------------------------------------------------------
    final moved = <String, int>{};
    final quarantined = <QuarantinedRow>[];
    final quarantinedBy = <String, int>{};

    for (final step in plan) {
      final store = _storeOf(step.store);

      if (step.isMove) {
        await store.record(step.newKey!).put(txn, step.value);
        if (step.newKey != step.oldKey) {
          await store.record(step.oldKey).delete(txn);
        }
        moved[step.store] = (moved[step.store] ?? 0) + 1;
      } else {
        await _quarantine.record(step.quarantineKey).put(txn, {
          'quarantineId': step.quarantineKey,
          'sourceStore': step.store,
          'sourceKey': step.oldKey,
          'sourceVersion': 2,
          'reason': step.reason,
          'detail': step.detail,
          'quarantinedAt': nowUtcIso(),
          // The complete original row, untouched.
          'value': deepCopyMap(step.value),
        });
        await store.record(step.oldKey).delete(txn);
        quarantinedBy[step.store] = (quarantinedBy[step.store] ?? 0) + 1;
        quarantined.add(
          QuarantinedRow(
            store: step.store,
            key: step.oldKey,
            reason: step.reason!,
            detail: step.detail,
          ),
        );
      }
    }

    // ---- verify (still inside the transaction: a failure rolls back) -----
    for (final store in before.keys) {
      final after = await _storeOf(store).count(txn);
      final expected = before[store]! - (quarantinedBy[store] ?? 0);
      if (after != expected) {
        throw StateError(
          'v3 migration verification failed for $store: '
          'expected $expected rows, found $after',
        );
      }
    }
    for (final step in plan) {
      final store = _storeOf(step.store);
      if (step.isMove) {
        if (!await store.record(step.newKey!).exists(txn)) {
          throw StateError('v3 migration lost ${step.store}/${step.newKey}');
        }
      } else {
        if (!await _quarantine.record(step.quarantineKey).exists(txn)) {
          throw StateError(
            'v3 migration could not quarantine ${step.store}/${step.oldKey}',
          );
        }
        if (await store.record(step.oldKey).exists(txn)) {
          throw StateError(
            'v3 migration left quarantined ${step.store}/${step.oldKey}',
          );
        }
      }
    }

    return MigrationReport(
      fromVersion: 2,
      toVersion: 3,
      moved: moved,
      quarantined: quarantined,
    );
  }

  /// New key of a record / queue-entry row, or why it cannot be derived
  /// without guessing.
  static _Keyed _recordKey(String oldKey, Map<String, Object?> value) {
    final workspaceId = value['workspaceId']?.toString() ?? '';
    final type = value['entityType']?.toString() ?? '';
    final id = value['recordId']?.toString() ?? '';

    if (!OfflineKeys.isWorkspaceId(workspaceId)) {
      return _Keyed.bad('malformed-workspace', 'workspaceId "$workspaceId"');
    }
    if (!OfflineKeys.isEntityType(type)) {
      return _Keyed.bad('malformed-entity-type', 'entityType "$type"');
    }
    if (!OfflineKeys.isRecordId(id)) {
      return _Keyed.bad('malformed-record-id', 'recordId "$id"');
    }

    final canonical = SyncEntity.canonical(type);
    final newKey = OfflineKeys.record(workspaceId, canonical, id);

    if (oldKey != newKey &&
        oldKey != _legacyKey(type, id) &&
        oldKey != _legacyKey(canonical, id)) {
      return _Keyed.bad(
        'key-mismatch',
        'key "$oldKey" does not match the row\'s own type and id',
      );
    }

    return _Keyed(newKey, canonical, id);
  }

  static _Keyed _snapshotKey(String oldKey, Map<String, Object?> value) {
    final workspaceId = value['workspaceId']?.toString() ?? '';
    final type = value['type']?.toString() ?? '';
    final id = value['recordId']?.toString() ?? '';

    if (!OfflineKeys.isWorkspaceId(workspaceId)) {
      return _Keyed.bad('malformed-workspace', 'workspaceId "$workspaceId"');
    }
    if (!OfflineKeys.isEntityType(type)) {
      return _Keyed.bad('malformed-entity-type', 'type "$type"');
    }
    if (!OfflineKeys.isRecordId(id)) {
      return _Keyed.bad('malformed-record-id', 'recordId "$id"');
    }

    final canonical = ReferenceType.canonical(type);
    final newKey = OfflineKeys.record(workspaceId, canonical, id);

    if (oldKey != newKey &&
        oldKey != _legacyKey(type, id) &&
        oldKey != _legacyKey(canonical, id)) {
      return _Keyed.bad(
        'key-mismatch',
        'key "$oldKey" does not match the row\'s own type and id',
      );
    }

    return _Keyed(newKey, canonical, id);
  }

  static _Keyed _conflictKey(String oldKey, Map<String, Object?> value) {
    final workspaceId = value['workspaceId']?.toString() ?? '';
    if (!OfflineKeys.isWorkspaceId(workspaceId)) {
      return _Keyed.bad('malformed-workspace', 'workspaceId "$workspaceId"');
    }

    final fieldId = value['conflictId']?.toString() ?? '';
    final conflictId = fieldId.isNotEmpty ? fieldId : oldKey;
    if (!OfflineKeys.isEntityType(conflictId)) {
      return _Keyed.bad('malformed-conflict-id', 'conflictId "$conflictId"');
    }

    final newKey = OfflineKeys.conflict(workspaceId, conflictId);
    if (oldKey != newKey && oldKey != conflictId) {
      return _Keyed.bad(
        'key-mismatch',
        'key "$oldKey" does not match conflictId "$conflictId"',
      );
    }

    return _Keyed(newKey, '', conflictId);
  }
}

class _Keyed {
  const _Keyed(this.newKey, this.entityType, this.recordId)
    : reason = null,
      detail = null;

  const _Keyed.bad(this.reason, this.detail)
    : newKey = null,
      entityType = '',
      recordId = '';

  final String? newKey;
  final String entityType;
  final String recordId;
  final String? reason;
  final String? detail;
}

class _Step {
  const _Step.move(this.store, this.oldKey, String this.newKey, this.value)
    : reason = null,
      detail = null;

  const _Step.quarantine(
    this.store,
    this.oldKey,
    this.value,
    String this.reason,
    this.detail,
  ) : newKey = null;

  final String store;
  final String oldKey;
  final String? newKey;
  final Map<String, Object?> value;
  final String? reason;
  final String? detail;

  bool get isMove => newKey != null;

  String get quarantineKey => 'v2|$store|$oldKey';
}

/// One row the v3 migration moved to `migration_quarantine`.
class QuarantinedRow {
  const QuarantinedRow({
    required this.store,
    required this.key,
    required this.reason,
    this.detail,
  });

  final String store;
  final String key;
  final String reason;
  final String? detail;
}

class MigrationReport {
  const MigrationReport({
    required this.fromVersion,
    required this.toVersion,
    required this.moved,
    required this.quarantined,
  });

  final int fromVersion;
  final int toVersion;

  /// Rows re-keyed, per store.
  final Map<String, int> moved;
  final List<QuarantinedRow> quarantined;

  int get quarantinedCount => quarantined.length;
}
