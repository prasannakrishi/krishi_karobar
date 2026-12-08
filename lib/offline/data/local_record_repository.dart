import 'package:sembast/sembast.dart';

import '../core/record_index.dart';
import '../core/workspace_scope.dart';
import '../offline_constants.dart';
import '../offline_exceptions.dart';
import '../offline_models.dart';
import '../sync/three_way_merger.dart';
import 'local_record_dao.dart';
import 'reference_snapshot_dao.dart';
import 'sync_conflict_dao.dart';
import 'sync_queue_dao.dart';
import 'workspace_repository.dart';

/// One activity settled by a payment. [buildPatch] receives the activity's
/// authoritative base inside the repository transaction and returns the
/// fields to change; it throws to refuse (for example an overpayment), which
/// rolls the whole payment back. [serverBase] is the server copy used only
/// when the activity is not stored locally yet.
class ActivitySettlement {
  const ActivitySettlement({
    required this.activityId,
    required this.buildPatch,
    this.serverBase,
  });

  final String activityId;
  final Map<String, Object?>? serverBase;
  final Map<String, Object?> Function(Map<String, Object?> base) buildPatch;
}

/// A brand-new record for [LocalRecordRepository.saveNewRecords].
class NewLocalRecord {
  const NewLocalRecord({
    required this.entityType,
    required this.recordId,
    required this.data,
  });

  final String entityType;
  final String recordId;
  final Map<String, Object?> data;
}

/// Scoped access to pending business records.
///
/// Every public method needs a [WorkspaceScope] and verifies it against the
/// open workspace (environment, owner, auth identity). A record and its
/// queue entry are always written in ONE transaction, so a pending record
/// can never exist without a sync reference.
///
/// There is one workspace per environment and owner. A record's vehicle is
/// its own `vehicleId` field (indexed), and the owner's access policy
/// (`WorkspaceAccess`: roles per entity, assigned vehicles) decides whether
/// it may be written or read.
class LocalRecordRepository {
  LocalRecordRepository({
    required Database database,
    required WorkspaceRepository workspaces,
    required LocalRecordDao records,
    required SyncQueueDao queue,
    required SyncConflictDao conflicts,
    required ReferenceSnapshotDao snapshots,
    this.onQueued,
  }) : _db = database,
       _workspaces = workspaces,
       _records = records,
       _queue = queue,
       _conflicts = conflicts,
       _snapshots = snapshots;

  /// Fields that decide how much a payment or activity is paid or due. A
  /// patch touching them must say when it was computed (`updatedAt`) so an
  /// older calculation can never overwrite a newer one.
  static const Set<String> staleGuardedFields = {
    'paidAmount',
    'dueAmount',
    'discountAmount',
    'status',
    'paidAt',
    'receivedBy',
  };

  static const Set<String> _staleGuardedEntities = {
    SyncEntity.activity,
    SyncEntity.payment,
  };

  final Database _db;
  final WorkspaceRepository _workspaces;
  final LocalRecordDao _records;
  final SyncQueueDao _queue;
  final SyncConflictDao _conflicts;
  final ReferenceSnapshotDao _snapshots;
  final void Function()? onQueued;

  LocalRecordDao get dao => _records;

  /// Saves a full record created or edited offline and queues it
  /// atomically.
  ///
  /// * New record: [isNew] true -> queued as `create`.
  /// * Server record edited offline: [isNew] false and [baseUpdatedAt] =
  ///   the server `updatedAt` it was loaded with -> queued as `update`.
  /// * Saving an existing local record MERGES [data] into it (keys not in
  ///   [data], such as engine-set fields, are kept) and keeps one queue
  ///   entry; a create stays a create.
  /// * A tombstoned (locally deleted) record is never edited or revived.
  /// * A save whose `updatedAt` is older than the stored one is refused
  ///   ([OfflineDataException.stale]).
  ///
  /// The immutable `id` is checked: [data]`['id']`, when present, must
  /// equal [recordId]. `uId` rewrites after sync go through
  /// [applyEngineUpdate], not here.
  Future<LocalRecord> saveRecord(
    WorkspaceScope scope, {
    required String entityType,
    required String recordId,
    required Map<String, Object?> data,
    required bool isNew,
    String? baseUpdatedAt,
  }) async {
    _requireText(entityType, 'entityType');
    _requireText(recordId, 'recordId');

    final type = SyncEntity.canonical(entityType);
    final cleaned = _validatedData(data, recordId);

    final saved = await _db.transaction((txn) async {
      await _requireWorkspace(txn, scope, writeType: type);

      final existing = await _records.get(
        scope.workspaceId,
        type,
        recordId,
        client: txn,
      );

      if (existing != null && existing.isDeleted) {
        throw OfflineDataException.tombstoned(details: '$type/$recordId');
      }
      if (existing != null) {
        _assertNotStale(existing.data, cleaned, '$type/$recordId');
      }

      final record = await _store(
        txn,
        scope,
        type: type,
        recordId: recordId,
        existing: existing,
        data: existing == null ? cleaned : {...existing.data, ...cleaned},
        isNew: isNew,
        baseUpdatedAt: baseUpdatedAt,
      );

      return record;
    });
    // The UI waits only for the local transaction. Sync runs asynchronously.
    onQueued?.call();
    return saved;
  }

  /// Changes some fields of a record without replacing the rest.
  ///
  /// * The record exists locally: [patch] is merged into it (a pending
  ///   create stays a create).
  /// * Not local yet: the verified server copy kept in the reference
  ///   snapshot is the base, and the record is queued as an `update` whose
  ///   `baseUpdatedAt` is that copy's `updatedAt`, so the engine can detect
  ///   that the server changed meanwhile. With no base there is nothing to
  ///   patch, and a blind partial write is refused.
  /// * [staleGuardedFields] (paid/due/discount/status...) on an activity or
  ///   payment need an `updatedAt` in [patch], and it must not be older than
  ///   the base's `updatedAt`.
  Future<LocalRecord> patchRecord(
    WorkspaceScope scope, {
    required String entityType,
    required String recordId,
    required Map<String, Object?> patch,
  }) async {
    _requireText(entityType, 'entityType');
    _requireText(recordId, 'recordId');

    if (patch.containsKey('id')) {
      throw const OfflineDataException.invalid(
        message: 'The immutable record id cannot be changed.',
      );
    }

    final type = SyncEntity.canonical(entityType);
    final cleaned = _validatedData(patch, null);

    final saved = await _db.transaction((txn) async {
      await _requireWorkspace(txn, scope, writeType: type);

      final existing = await _records.get(
        scope.workspaceId,
        type,
        recordId,
        client: txn,
      );

      if (existing != null && existing.isDeleted) {
        throw OfflineDataException.tombstoned(details: '$type/$recordId');
      }

      Map<String, Object?> base;
      String? baseUpdatedAt;
      if (existing != null) {
        base = existing.data;
      } else {
        final snapshot = await _snapshots.get(
          scope.workspaceId,
          type,
          recordId,
          client: txn,
        );
        if (snapshot == null) {
          throw OfflineDataException.missingRecord(
            details: '$type/$recordId has no local or server base to patch',
          );
        }
        base = snapshot;
        baseUpdatedAt = snapshot['updatedAt']?.toString();
      }

      if (_staleGuardedEntities.contains(type) &&
          cleaned.keys.any(staleGuardedFields.contains)) {
        if (_time(cleaned['updatedAt']) == null) {
          throw OfflineDataException.invalid(
            message: 'A payment or balance change must carry its updatedAt.',
            details: '$type/$recordId',
          );
        }
      }
      _assertNotStale(base, cleaned, '$type/$recordId');

      return _store(
        txn,
        scope,
        type: type,
        recordId: recordId,
        existing: existing,
        data: {...base, ...cleaned, 'id': recordId},
        isNew: false,
        baseUpdatedAt: baseUpdatedAt,
      );
    });

    onQueued?.call();
    return saved;
  }

  /// Saves a payment and the balance change of every activity it settles in
  /// ONE transaction: either the payment and all its activity changes are
  /// stored and queued, or nothing is (a failure rolls the whole transaction
  /// back, so a retry can never collect the same money twice).
  ///
  /// Each [ActivitySettlement.buildPatch] runs INSIDE the transaction against
  /// the authoritative base of that activity: the local record when there is
  /// one (it already carries earlier unsynchronized payments), otherwise the
  /// server copy in [ActivitySettlement.serverBase] (an activity older than
  /// the cached window is paid this way and queued as an `update` with that
  /// copy's `updatedAt` as its base, so the engine can detect a concurrent
  /// server change). The base must be this customer's own activity - an
  /// arbitrary activity id is refused - and the same stale-value guard as
  /// [patchRecord] applies.
  ///
  /// A payment id that is already stored is refused, never applied twice.
  Future<LocalRecord> savePaymentWithSettlements(
    WorkspaceScope scope, {
    required String paymentId,
    required Map<String, Object?> payment,
    required List<ActivitySettlement> settlements,
  }) async {
    _requireText(paymentId, 'paymentId');

    if (settlements.isEmpty) {
      throw const OfflineDataException.invalid(
        message: 'A payment must settle at least one activity.',
      );
    }

    final cleanedPayment = _validatedData(payment, paymentId);
    final customerId = cleanedPayment['customerId']?.toString().trim() ?? '';
    if (customerId.isEmpty) {
      throw const OfflineDataException.invalid(
        message: 'A payment must belong to a customer.',
      );
    }

    final seen = <String>{};
    for (final settlement in settlements) {
      _requireText(settlement.activityId, 'activityId');
      if (!seen.add(settlement.activityId)) {
        throw OfflineDataException.invalid(
          message: 'An activity can only be settled once per payment.',
          details: settlement.activityId,
        );
      }
    }

    final saved = await _db.transaction((txn) async {
      await _requireWorkspace(txn, scope, writeType: SyncEntity.payment);
      await _requireWorkspace(txn, scope, writeType: SyncEntity.activity);

      final existingPayment = await _records.get(
        scope.workspaceId,
        SyncEntity.payment,
        paymentId,
        client: txn,
      );
      if (existingPayment != null) {
        throw OfflineDataException.invalid(
          message: 'This payment was already saved on this device.',
          details: '${SyncEntity.payment}/$paymentId',
        );
      }

      final record = await _store(
        txn,
        scope,
        type: SyncEntity.payment,
        recordId: paymentId,
        existing: null,
        data: cleanedPayment,
        isNew: true,
        baseUpdatedAt: null,
      );

      for (final settlement in settlements) {
        final activityId = settlement.activityId;

        final existing = await _records.get(
          scope.workspaceId,
          SyncEntity.activity,
          activityId,
          client: txn,
        );

        if (existing != null && existing.isDeleted) {
          throw OfflineDataException.tombstoned(
            details: '${SyncEntity.activity}/$activityId',
          );
        }

        final Map<String, Object?> base;
        String? baseUpdatedAt;
        if (existing != null) {
          base = existing.data;
        } else {
          final server = settlement.serverBase;
          if (server == null) {
            throw OfflineDataException.missingRecord(
              details:
                  '${SyncEntity.activity}/$activityId has no local or server base to settle',
            );
          }
          base = deepCopyMap(server);
          baseUpdatedAt = base['updatedAt']?.toString();
        }

        if (base['id']?.toString() != activityId ||
            base['customerId']?.toString() != customerId) {
          throw OfflineDataException.invalid(
            message:
                'The activity does not belong to this payment\'s customer.',
            details: '${SyncEntity.activity}/$activityId',
          );
        }

        final patch = _validatedData(
          settlement.buildPatch(deepCopyMap(base)),
          null,
        );
        if (patch.containsKey('id')) {
          throw const OfflineDataException.invalid(
            message: 'The immutable record id cannot be changed.',
          );
        }
        if (patch.keys.any(staleGuardedFields.contains) &&
            _time(patch['updatedAt']) == null) {
          throw OfflineDataException.invalid(
            message: 'A payment or balance change must carry its updatedAt.',
            details: '${SyncEntity.activity}/$activityId',
          );
        }
        _assertNotStale(base, patch, '${SyncEntity.activity}/$activityId');

        await _store(
          txn,
          scope,
          type: SyncEntity.activity,
          recordId: activityId,
          existing: existing,
          data: {...base, ...patch, 'id': activityId},
          isNew: false,
          baseUpdatedAt: baseUpdatedAt,
        );
      }

      return record;
    });

    onQueued?.call();
    return saved;
  }

  /// Saves several NEW records (for example a manual activity and its
  /// payment) in ONE transaction: all are stored and queued, or none is, so
  /// a failed save never leaves half of a business operation behind for a
  /// retry to duplicate. An id that already exists locally is refused.
  Future<List<LocalRecord>> saveNewRecords(
    WorkspaceScope scope,
    List<NewLocalRecord> records,
  ) async {
    if (records.isEmpty) {
      throw const OfflineDataException.invalid(
        message: 'There is nothing to save.',
      );
    }

    final prepared = <(String, String, Map<String, Object?>)>[];
    final seen = <String>{};
    for (final record in records) {
      _requireText(record.entityType, 'entityType');
      _requireText(record.recordId, 'recordId');
      final type = SyncEntity.canonical(record.entityType);
      if (!seen.add('$type|${record.recordId}')) {
        throw OfflineDataException.invalid(
          message: 'The same record was given twice.',
          details: '$type/${record.recordId}',
        );
      }
      prepared.add((
        type,
        record.recordId,
        _validatedData(record.data, record.recordId),
      ));
    }

    final saved = await _db.transaction((txn) async {
      final stored = <LocalRecord>[];

      for (final (type, recordId, data) in prepared) {
        await _requireWorkspace(txn, scope, writeType: type);

        final existing = await _records.get(
          scope.workspaceId,
          type,
          recordId,
          client: txn,
        );
        if (existing != null) {
          throw OfflineDataException.invalid(
            message: 'This record was already saved on this device.',
            details: '$type/$recordId',
          );
        }

        stored.add(
          await _store(
            txn,
            scope,
            type: type,
            recordId: recordId,
            existing: null,
            data: data,
            isNew: true,
            baseUpdatedAt: null,
          ),
        );
      }

      return stored;
    });

    onQueued?.call();
    return saved;
  }

  /// Marks a local record deleted (tombstone) and queues a `delete`. The
  /// original record and its data are kept: a deletion is never allowed to
  /// destroy unsynchronized data, and a remote refresh can consult
  /// [tombstones] so it does not bring the record back. Deleting an
  /// already-tombstoned record is a no-op.
  Future<LocalRecord> markDeleted(
    WorkspaceScope scope, {
    required String entityType,
    required String recordId,
  }) async {
    _requireText(entityType, 'entityType');
    _requireText(recordId, 'recordId');

    final type = SyncEntity.canonical(entityType);

    final deleted = await _db.transaction((txn) async {
      await _requireWorkspace(txn, scope, writeType: type);

      final existing = await _records.get(
        scope.workspaceId,
        type,
        recordId,
        client: txn,
      );

      if (existing == null) {
        throw OfflineDataException.missingRecord(details: '$type/$recordId');
      }
      if (existing.isDeleted) return existing;

      final now = DateTime.now().toUtc();
      final tombstone = existing.copyWith(
        deletedAt: now,
        revision: existing.revision + 1,
        updatedAt: now,
      );

      await _records.put(tombstone, client: txn);
      await _queue.upsertForDelete(
        workspaceId: scope.workspaceId,
        entityType: type,
        recordId: recordId,
        client: txn,
      );

      return tombstone;
    });

    onQueued?.call();
    return deleted;
  }

  /// Permanently removes a local record or cancels an unsynced update on a
  /// synced base record without generating a remote delete tombstone.
  Future<LocalDeleteOutcome> deleteLocalOnly(
    WorkspaceScope scope, {
    required String entityType,
    required String recordId,
  }) async {
    scope.validate();
    final canonical = SyncEntity.canonical(entityType);
    if (canonical == SyncEntity.payment) {
      throw const OfflineDataException.invalid(
        message:
            'Payment records cannot be deleted directly to preserve financial settlement history.',
      );
    }
    await _requireWorkspace(_db, scope);

    return _db.transaction((txn) async {
      final record = await _records.get(
        scope.workspaceId,
        canonical,
        recordId,
        client: txn,
      );

      if (record != null && !record.isNew) {
        // Pending/Failed UPDATE on existing synced base record!
        // Delete only the unsynced update queue operation and restore Sembast ops_records to base snapshot
        await _queue.remove(
          scope.workspaceId,
          canonical,
          recordId,
          client: txn,
        );
        if (canonical == SyncEntity.activity) {
          await _queue.remove(
            scope.workspaceId,
            SyncEntity.activityLocation,
            recordId,
            client: txn,
          );
        } else if (canonical == SyncEntity.expense) {
          await _queue.remove(
            scope.workspaceId,
            SyncEntity.expenseLocation,
            recordId,
            client: txn,
          );
        }

        final baseSnap = await _snapshots.get(
          scope.workspaceId,
          canonical,
          recordId,
          client: txn,
        );
        if (baseSnap != null) {
          final restoredRecord = LocalRecord(
            workspaceId: scope.workspaceId,
            entityType: canonical,
            recordId: recordId,
            data: baseSnap,
            isNew: false,
            revision: 1,
            createdAt: record.createdAt,
            updatedAt: DateTime.now().toUtc(),
          );
          await _records.put(restoredRecord, client: txn);
        } else {
          await _records.delete(
            scope.workspaceId,
            canonical,
            recordId,
            client: txn,
          );
        }
        return LocalDeleteOutcome.restoredBase;
      }

      // Pending/Failed CREATE: purge local record and queue entry completely
      await _records.delete(
        scope.workspaceId,
        canonical,
        recordId,
        client: txn,
      );
      await _queue.remove(scope.workspaceId, canonical, recordId, client: txn);
      await _snapshots.delete(
        scope.workspaceId,
        canonical,
        recordId,
        client: txn,
      );

      if (canonical == SyncEntity.activity) {
        await _records.delete(
          scope.workspaceId,
          SyncEntity.activityLocation,
          recordId,
          client: txn,
        );
        await _queue.remove(
          scope.workspaceId,
          SyncEntity.activityLocation,
          recordId,
          client: txn,
        );
        await _snapshots.delete(
          scope.workspaceId,
          SyncEntity.activityLocation,
          recordId,
          client: txn,
        );
      } else if (canonical == SyncEntity.expense) {
        await _records.delete(
          scope.workspaceId,
          SyncEntity.expenseLocation,
          recordId,
          client: txn,
        );
        await _queue.remove(
          scope.workspaceId,
          SyncEntity.expenseLocation,
          recordId,
          client: txn,
        );
        await _snapshots.delete(
          scope.workspaceId,
          SyncEntity.expenseLocation,
          recordId,
          client: txn,
        );
      }

      return LocalDeleteOutcome.purged;
    });
  }

  /// Deletes a record the way a user means it: afterwards it must not come
  /// back from Firebase, a snapshot or a cache refresh.
  ///
  /// * Never sent to Firebase (a pending create with no sync attempt, or no
  ///   local record at all): removed locally with its queue entry and
  ///   location document; nothing is sent ([LocalDeleteOutcome.purged]).
  /// * Possibly on Firebase (already synced, edited, or a create that was
  ///   attempted and may have landed): a tombstone and a `delete` queue
  ///   entry are written for it and for its location document, and the
  ///   engine removes them remotely before cleaning up
  ///   ([LocalDeleteOutcome.tombstoned]). Repeating the call is a no-op.
  Future<LocalDeleteOutcome> requestDelete(
    WorkspaceScope scope, {
    required String entityType,
    required String recordId,
  }) async {
    scope.validate();
    _requireText(entityType, 'entityType');
    _requireText(recordId, 'recordId');
    final type = SyncEntity.canonical(entityType);
    final locationType = _locationTypeOf(type);

    final outcome = await _db.transaction((txn) async {
      await _requireWorkspace(txn, scope, writeType: type);

      final record = await _records.get(
        scope.workspaceId,
        type,
        recordId,
        client: txn,
      );
      final entry = await _queue.get(
        scope.workspaceId,
        type,
        recordId,
        client: txn,
      );

      // A record that already synced has no local copy, only a server
      // snapshot. That snapshot proves it exists on Firebase, so it must
      // be deleted there, not just forgotten here.
      final snapshot = record == null
          ? await _snapshots.get(scope.workspaceId, type, recordId, client: txn)
          : null;

      final neverSent = record != null
          ? (record.isNew &&
                !record.isDeleted &&
                (entry == null ||
                    (entry.attemptCount == 0 && entry.lastAttemptAt == null)))
          : snapshot == null;

      if (neverSent) {
        await _purgeIn(txn, scope, type, recordId, locationType);
        return LocalDeleteOutcome.purged;
      }

      await _tombstoneIn(txn, scope, type, recordId, base: snapshot);
      if (locationType != null) {
        final locationBase = await _snapshots.get(
          scope.workspaceId,
          locationType,
          recordId,
          client: txn,
        );
        await _tombstoneIn(
          txn,
          scope,
          locationType,
          recordId,
          base: locationBase,
        );
      }
      return LocalDeleteOutcome.tombstoned;
    });

    if (outcome == LocalDeleteOutcome.tombstoned) onQueued?.call();
    return outcome;
  }

  /// Finishes a synchronized delete. Call ONLY after the engine knows the
  /// record is gone from Firebase (deleted and confirmed, or confirmed
  /// absent). Removes the tombstone, its queue entry and the reference
  /// snapshot ([referenceType]) so the record can not reappear after a
  /// relogin or a cache reload. A record that is not a tombstone is never
  /// touched. Repeating the call is safe.
  Future<void> completeDelete(
    WorkspaceScope scope, {
    required String entityType,
    required String recordId,
    String? referenceType,
  }) {
    final type = SyncEntity.canonical(entityType);

    return _db.transaction((txn) async {
      await _requireWorkspace(txn, scope);

      final record = await _records.get(
        scope.workspaceId,
        type,
        recordId,
        client: txn,
      );

      if (record != null && !record.isDeleted) return;

      if (record != null) {
        await _records.delete(scope.workspaceId, type, recordId, client: txn);
      }
      await _queue.remove(scope.workspaceId, type, recordId, client: txn);

      if (referenceType != null) {
        await _snapshots.delete(
          scope.workspaceId,
          referenceType,
          recordId,
          client: txn,
        );
      }
    });
  }

  /// The location document that lives next to an activity / expense.
  static String? _locationTypeOf(String type) {
    if (type == SyncEntity.activity) return SyncEntity.activityLocation;
    if (type == SyncEntity.expense) return SyncEntity.expenseLocation;
    return null;
  }

  Future<void> _purgeIn(
    DatabaseClient txn,
    WorkspaceScope scope,
    String type,
    String recordId,
    String? locationType,
  ) async {
    await _records.delete(scope.workspaceId, type, recordId, client: txn);
    await _queue.remove(scope.workspaceId, type, recordId, client: txn);

    if (locationType != null) {
      await _records.delete(
        scope.workspaceId,
        locationType,
        recordId,
        client: txn,
      );
      await _queue.remove(
        scope.workspaceId,
        locationType,
        recordId,
        client: txn,
      );
    }
  }

  /// Tombstones one local record and queues its `delete`. An already
  /// deleted one is left as it is. When there is no local record but a
  /// server snapshot ([base]) the tombstone is built from it; with neither,
  /// nothing is written.
  Future<void> _tombstoneIn(
    DatabaseClient txn,
    WorkspaceScope scope,
    String type,
    String recordId, {
    Map<String, Object?>? base,
  }) async {
    var existing = await _records.get(
      scope.workspaceId,
      type,
      recordId,
      client: txn,
    );

    if (existing == null && base != null) {
      // Stored as a confirmed (not new) record, so the engine treats the
      // delete as a delete of something that exists on Firebase.
      existing = await _store(
        txn,
        scope,
        type: type,
        recordId: recordId,
        existing: null,
        data: {...base, 'id': recordId},
        isNew: false,
        baseUpdatedAt: base['updatedAt']?.toString(),
      );
    }
    if (existing == null || existing.isDeleted) return;

    final now = DateTime.now().toUtc();
    await _records.put(
      existing.copyWith(
        deletedAt: now,
        revision: existing.revision + 1,
        updatedAt: now,
      ),
      client: txn,
    );
    await _queue.upsertForDelete(
      workspaceId: scope.workspaceId,
      entityType: type,
      recordId: recordId,
      client: txn,
    );
  }

  /// One record, or `null`. A record of a vehicle the owner may not use is
  /// refused rather than returned.
  ///
  /// [allowUnopenedWorkspace] is for read-only projections that run while a
  /// session is being established, before the workspace is activated. The
  /// scope is still validated and, when a workspace IS open, it must belong
  /// to the same environment and owner; only the "a workspace must be open"
  /// requirement is waived, and the key is still `environment|owner|...`,
  /// so another owner's rows can never be returned. Writes never use it.
  Future<LocalRecord?> getRecord(
    WorkspaceScope scope,
    String entityType,
    String recordId, {
    bool allowUnopenedWorkspace = false,
  }) async {
    final type = SyncEntity.canonical(entityType);
    final info = await _requireReadScope(
      scope,
      allowUnopened: allowUnopenedWorkspace,
    );
    final record = await _records.get(scope.workspaceId, type, recordId);

    if (record != null && info != null) _requireReadable(info, record);
    return record;
  }

  /// Records of the workspace. Filters use the flat index fields
  /// (`entityType`, `vehicleId`, `customerId`, `recordStatus`,
  /// `isDeleted`). Records of vehicles the owner may not use are left out.
  /// See [getRecord] for [allowUnopenedWorkspace].
  Future<List<LocalRecord>> listRecords(
    WorkspaceScope scope, {
    String? entityType,
    String? vehicleId,
    String? customerId,
    String? status,
    bool includeDeleted = true,
    bool allowUnopenedWorkspace = false,
  }) async {
    final info = await _requireReadScope(
      scope,
      allowUnopened: allowUnopenedWorkspace,
    );

    final records = await _records.list(
      scope.workspaceId,
      entityType: entityType,
      vehicleId: vehicleId,
      customerId: customerId,
      status: status,
      includeDeleted: includeDeleted,
    );

    final access = info?.access;
    if (access == null) return records;
    return records
        .where((record) => access.canUseVehicle(record.vehicleId))
        .toList();
  }

  /// Locally deleted records whose deletion is not synchronized yet. A
  /// remote refresh must not restore them.
  Future<List<LocalRecord>> tombstones(
    WorkspaceScope scope, {
    String? entityType,
  }) async {
    await _requireWorkspace(_db, scope);

    final all = await _records.listTombstones(scope.workspaceId);
    if (entityType == null) return all;

    final type = SyncEntity.canonical(entityType);
    return all.where((record) => record.entityType == type).toList();
  }

  /// Engine-side change to a record's data that is NOT a user edit (for
  /// example the new `uId` after a sequence conflict). The revision is left
  /// alone so it is not mistaken for an edit made during sync. The
  /// immutable `id` cannot be patched.
  Future<LocalRecord> applyEngineUpdate(
    WorkspaceScope scope, {
    required String entityType,
    required String recordId,
    required Map<String, Object?> patch,
    bool uidClaimed = false,
  }) {
    if (patch.containsKey('id')) {
      throw const OfflineDataException.invalid(
        message: 'The immutable record id cannot be changed.',
      );
    }

    final type = SyncEntity.canonical(entityType);
    final cleaned = _validatedData(patch, null);

    return _db.transaction((txn) async {
      await _requireWorkspace(txn, scope);

      final record = await _records.get(
        scope.workspaceId,
        type,
        recordId,
        client: txn,
      );

      if (record == null) {
        throw OfflineDataException.missingRecord(details: '$type/$recordId');
      }

      final updated = record.copyWith(
        data: {...record.data, ...cleaned},
        updatedAt: DateTime.now().toUtc(),
      );

      await _records.put(updated, client: txn);

      if (uidClaimed) {
        await _queue.markUidClaimed(
          scope.workspaceId,
          type,
          recordId,
          client: txn,
        );
      }

      return updated;
    });
  }

  /// Finishes a record's sync. Call ONLY after the engine has written the
  /// record, read it back from Firebase and confirmed the expected data
  /// ([verifiedServerData] is that confirmed server copy).
  ///
  /// * Tombstoned record: nothing is removed; the deletion is still
  ///   pending ([SyncCompletion.keptTombstone]).
  /// * Unchanged since the engine read it ([syncedRevision] matches): the
  ///   local copy and queue entry are removed and the server copy moves to
  ///   the read-only reference snapshot (when [referenceType] is given), so
  ///   the offline view keeps showing it.
  /// * Edited during the sync: nothing is discarded; the record becomes an
  ///   `update` on top of the now-existing server record.
  Future<SyncCompletion> completeSync(
    WorkspaceScope scope, {
    required String entityType,
    required String recordId,
    required int syncedRevision,
    required Map<String, Object?> verifiedServerData,
    String? serverUpdatedAt,
    String? referenceType,
  }) {
    final type = SyncEntity.canonical(entityType);

    return _db.transaction((txn) async {
      await _requireWorkspace(txn, scope);

      final record = await _records.get(
        scope.workspaceId,
        type,
        recordId,
        client: txn,
      );

      if (record != null && record.isDeleted) {
        await _records.put(
          record.copyWith(isNew: false, baseUpdatedAt: serverUpdatedAt),
          client: txn,
        );

        await _queue.resetToPending(
          scope.workspaceId,
          type,
          recordId,
          operation: SyncOperation.delete,
          resetAttempts: true,
          client: txn,
        );

        return SyncCompletion.keptTombstone;
      }

      if (record != null && record.revision != syncedRevision) {
        await _records.put(
          record.copyWith(isNew: false, baseUpdatedAt: serverUpdatedAt),
          client: txn,
        );

        await _queue.resetToPending(
          scope.workspaceId,
          type,
          recordId,
          operation: SyncOperation.update,
          resetAttempts: true,
          client: txn,
        );

        return SyncCompletion.changedDuringSync;
      }

      if (referenceType != null) {
        await _snapshots.put(
          workspaceId: scope.workspaceId,
          type: referenceType,
          recordId: recordId,
          data: verifiedServerData,
          client: txn,
        );
      }

      await _records.delete(scope.workspaceId, type, recordId, client: txn);
      await _queue.remove(scope.workspaceId, type, recordId, client: txn);

      return SyncCompletion.removed;
    });
  }

  /// Records a conflict and stops the queue entry. The local record is
  /// kept untouched (never deleted, never overwritten).
  Future<SyncConflict> raiseConflict(
    WorkspaceScope scope, {
    required String entityType,
    required String recordId,
    required String conflictType,
    String? detail,
    Map<String, Object?>? remoteData,
    bool remoteDeleted = false,
  }) {
    final type = SyncEntity.canonical(entityType);

    return _db.transaction((txn) async {
      await _requireWorkspace(txn, scope);

      final record = await _records.get(
        scope.workspaceId,
        type,
        recordId,
        client: txn,
      );

      if (record == null) {
        throw OfflineDataException.missingRecord(details: '$type/$recordId');
      }

      final conflict = await _conflicts.open(
        workspaceId: scope.workspaceId,
        entityType: type,
        recordId: recordId,
        conflictType: conflictType,
        detail: detail,
        localData: deepCopyMap(record.data),
        remoteData: remoteData == null ? null : deepCopyMap(remoteData),
        remoteUpdatedAt: remoteData?['updatedAt']?.toString(),
        remoteDeleted: remoteDeleted,
        client: txn,
      );

      await _queue.markConflict(
        scope.workspaceId,
        type,
        recordId,
        message: detail ?? conflictType,
        client: txn,
      );

      return conflict;
    });
  }

  /// Resolves an open conflict. Nothing is lost silently: the local record
  /// is kept for [ConflictResolution.keepLocal] / [ConflictResolution.merge]
  /// and only discarded for [ConflictResolution.keepServer], which is an
  /// explicit choice to take the server's state.
  ///
  /// * keep local / merge: the entry is retried on top of the server state
  ///   the user has now seen. A server-side delete turns the record back
  ///   into a create; a local delete against a changed server record is
  ///   confirmed and runs against the new server state.
  /// * keep server: the local record and its queue entry are removed. The
  ///   conflict keeps the server copy, which also goes to the reference
  ///   snapshot so the offline view shows it. A server-side delete just
  ///   drops the local record and snapshot.
  ///
  /// The workspace must be open and its owner's access policy must allow
  /// writing the entity (an unauthorized role can not resolve it).
  Future<void> resolveConflict(
    WorkspaceScope scope, {
    required String conflictId,
    required String resolution,
  }) {
    return _db.transaction((txn) async {
      final conflict = await _conflicts.get(
        scope.workspaceId,
        conflictId,
        client: txn,
      );

      if (conflict == null) {
        await _requireWorkspace(txn, scope);
        return;
      }
      if (!conflict.isOpen) return;

      await _requireWorkspace(txn, scope, writeType: conflict.entityType);

      final type = conflict.entityType;
      final record = await _records.get(
        scope.workspaceId,
        type,
        conflict.recordId,
        client: txn,
      );

      if (resolution == ConflictResolution.merge &&
          record != null &&
          conflict.remoteData != null) {
        final mergeResult = ThreeWayMerger.merge(
          base: conflict.localData,
          local: record.data,
          remote: conflict.remoteData!,
        );

        if (!mergeResult.success) {
          throw OfflineDataException.invalid(
            message:
                'Field merge failed due to overlapping edits on: '
                '${mergeResult.conflictingFields.join(', ')}. Please select Keep Local or Keep Server.',
          );
        }

        final mergedRecord = record.copyWith(
          data: mergeResult.mergedData!,
          baseUpdatedAt: conflict.remoteUpdatedAt ?? record.baseUpdatedAt,
        );
        await _records.put(mergedRecord, client: txn);

        await _queue.resetToPending(
          scope.workspaceId,
          type,
          conflict.recordId,
          operation: SyncOperation.update,
          resetAttempts: true,
          client: txn,
        );
      } else if (resolution == ConflictResolution.keepServer) {
        if (record != null) {
          await _records.delete(
            scope.workspaceId,
            type,
            conflict.recordId,
            client: txn,
          );
        }
        await _queue.remove(
          scope.workspaceId,
          type,
          conflict.recordId,
          client: txn,
        );
        final referenceType = _referenceTypeOf(type);
        if (referenceType != null) {
          if (conflict.remoteDeleted || conflict.remoteData == null) {
            if (conflict.remoteDeleted) {
              await _snapshots.delete(
                scope.workspaceId,
                referenceType,
                conflict.recordId,
                client: txn,
              );
            }
          } else {
            await _snapshots.put(
              workspaceId: scope.workspaceId,
              type: referenceType,
              recordId: conflict.recordId,
              data: conflict.remoteData!,
              client: txn,
            );
          }
        }
      } else if (record != null) {
        if (conflict.remoteDeleted && !record.isDeleted) {
          // The server copy is gone: keeping the local version re-creates it.
          await _records.put(
            record.copyWith(isNew: true, clearBaseUpdatedAt: true),
            client: txn,
          );
          await _queue.resetToPending(
            scope.workspaceId,
            type,
            conflict.recordId,
            operation: SyncOperation.create,
            resetAttempts: true,
            client: txn,
          );
        } else {
          if (conflict.remoteUpdatedAt != null) {
            await _records.put(
              record.copyWith(baseUpdatedAt: conflict.remoteUpdatedAt),
              client: txn,
            );
          }
          await _queue.resetToPending(
            scope.workspaceId,
            type,
            conflict.recordId,
            resetAttempts: true,
            client: txn,
          );
        }
      } else {
        await _queue.resetToPending(
          scope.workspaceId,
          type,
          conflict.recordId,
          resetAttempts: true,
          client: txn,
        );
      }

      await _conflicts.resolve(
        scope.workspaceId,
        conflictId,
        resolution: resolution,
        client: txn,
      );
    });
  }

  static String? _referenceTypeOf(String type) {
    switch (type) {
      case SyncEntity.customer:
        return ReferenceType.customer;
      case SyncEntity.activity:
        return ReferenceType.activity;
      case SyncEntity.expense:
        return ReferenceType.expense;
      case SyncEntity.payment:
        return ReferenceType.payment;
      case SyncEntity.vehicle:
        return ReferenceType.vehicle;
      case SyncEntity.service:
        return ReferenceType.service;
      case SyncEntity.user:
        return ReferenceType.user;
      case SyncEntity.expenseCategory:
        return ReferenceType.expenseCategory;
      default:
        return null;
    }
  }

  /// Builds the stored record (index fields, owner type) and writes it with
  /// its queue entry. Runs inside the caller's transaction.
  Future<LocalRecord> _store(
    DatabaseClient txn,
    WorkspaceScope scope, {
    required String type,
    required String recordId,
    required LocalRecord? existing,
    required Map<String, Object?> data,
    required bool isNew,
    required String? baseUpdatedAt,
  }) async {
    final info = (await _workspaces.current(client: txn))!;
    final index = LocalRecordIndex.derive(
      entityType: type,
      recordId: recordId,
      data: data,
    );

    final access = info.access;
    if (access != null && !access.canUseVehicle(index.vehicleId)) {
      throw OfflineScopeException.notAllowed(
        details: 'vehicle ${index.vehicleId}',
      );
    }

    final now = DateTime.now().toUtc();
    final ownerType = access?.userType ?? '';

    final record = existing == null
        ? LocalRecord(
            workspaceId: scope.workspaceId,
            entityType: type,
            recordId: recordId,
            data: data,
            isNew: isNew,
            revision: 1,
            baseUpdatedAt: isNew ? null : baseUpdatedAt,
            createdAt: now,
            updatedAt: now,
            vehicleId: index.vehicleId,
            customerId: index.customerId,
            recordStatus: index.status,
            ownerType: ownerType,
          )
        : existing.copyWith(
            data: data,
            revision: existing.revision + 1,
            updatedAt: now,
            vehicleId: index.vehicleId,
            customerId: index.customerId,
            recordStatus: index.status,
            ownerType: ownerType,
          );

    await _records.put(record, client: txn);

    await _queue.upsertForSave(
      workspaceId: scope.workspaceId,
      entityType: type,
      recordId: recordId,
      isNew: record.isNew,
      client: txn,
    );

    return record;
  }

  /// Validates [scope] against the open workspace and returns it.
  ///
  /// * the scope itself must be well formed (no blank part);
  /// * environment, owner and auth identity must equal the open workspace's;
  /// * with [writeType] (a write): the workspace must be unlocked and the
  ///   owner's access policy must allow writing that entity. A workspace
  ///   without an access profile cannot be written to until the owner opens
  ///   it again with one.
  Future<WorkspaceInfo> _requireWorkspace(
    DatabaseClient client,
    WorkspaceScope scope, {
    String? writeType,
  }) async {
    scope.validate();

    final info = await _workspaces.current(client: client);

    if (info == null) throw const OfflineScopeException.noWorkspace();

    _requireSameWorkspace(info, scope);

    if (writeType != null) {
      if (info.isLocked) throw const OfflineScopeException.locked();

      final access = info.access;
      if (access == null) {
        throw const OfflineScopeException.notAllowed(
          details: 'the workspace has no access profile',
        );
      }
      if (!access.canWrite(writeType)) {
        throw OfflineScopeException.notAllowed(
          details: '${access.userType} may not write $writeType',
        );
      }
    }

    return info;
  }

  /// Read-side scope check. With [allowUnopened] a missing open workspace is
  /// accepted (returns `null`); an open workspace of another environment or
  /// owner is always refused.
  Future<WorkspaceInfo?> _requireReadScope(
    WorkspaceScope scope, {
    required bool allowUnopened,
  }) async {
    if (!allowUnopened) return _requireWorkspace(_db, scope);

    scope.validate();

    final info = await _workspaces.current();
    if (info != null) _requireSameWorkspace(info, scope);
    return info;
  }

  void _requireSameWorkspace(WorkspaceInfo info, WorkspaceScope scope) {
    if (info.environment != scope.environment ||
        info.ownerUserId != scope.ownerUserId) {
      throw OfflineScopeException.mismatch(
        details:
            'open=${info.workspaceId} (owner=${info.ownerUserId}) requested=${scope.workspaceId} (owner=${scope.ownerUserId})',
      );
    }
  }

  void _requireReadable(WorkspaceInfo info, LocalRecord record) {
    final access = info.access;
    if (access != null && !access.canUseVehicle(record.vehicleId)) {
      throw OfflineScopeException.notAllowed(
        details: 'vehicle ${record.vehicleId}',
      );
    }
  }

  static DateTime? _time(Object? value) {
    return value is String ? DateTime.tryParse(value)?.toUtc() : null;
  }

  /// Refuses a change computed before the value it would overwrite: when
  /// both carry an `updatedAt` and the incoming one is older.
  void _assertNotStale(
    Map<String, Object?> current,
    Map<String, Object?> incoming,
    String what,
  ) {
    final incomingAt = _time(incoming['updatedAt']);
    final currentAt = _time(current['updatedAt']);

    if (incomingAt != null &&
        currentAt != null &&
        incomingAt.isBefore(currentAt)) {
      throw OfflineDataException.stale(
        details: '$what incoming=$incomingAt current=$currentAt',
      );
    }
  }

  void _requireText(String value, String name) {
    if (value.trim().isEmpty) {
      throw OfflineDataException.invalid(message: '$name must not be empty.');
    }
  }

  /// Copies [data] and rejects anything Sembast cannot store faithfully
  /// (for example a raw `DateTime`): failing loudly beats silently
  /// corrupting a financial record. Models already emit ISO strings.
  Map<String, Object?> _validatedData(
    Map<String, Object?> data,
    String? recordId,
  ) {
    if (data.isEmpty) {
      throw const OfflineDataException.invalid(
        message: 'An empty record cannot be saved.',
      );
    }

    final id = data['id'];
    if (recordId != null && id != null && id.toString() != recordId) {
      throw OfflineDataException.invalid(
        message: 'The immutable record id cannot be changed.',
        details: 'recordId=$recordId data.id=$id',
      );
    }

    _assertEncodable(data, 'data');
    return deepCopyMap(data);
  }

  void _assertEncodable(Object? value, String path) {
    if (value == null || value is bool || value is num || value is String) {
      return;
    }

    if (value is List) {
      for (var i = 0; i < value.length; i++) {
        _assertEncodable(value[i], '$path[$i]');
      }
      return;
    }

    if (value is Map) {
      for (final entry in value.entries) {
        if (entry.key is! String) {
          throw OfflineDataException.invalid(
            details: '$path has a non-string key "${entry.key}"',
          );
        }
        _assertEncodable(entry.value, '$path.${entry.key}');
      }
      return;
    }

    throw OfflineDataException.invalid(
      details: '$path has unsupported type ${value.runtimeType}',
    );
  }
}
