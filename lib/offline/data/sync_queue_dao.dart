import 'dart:convert';

import 'package:sembast/sembast.dart';
import 'package:uuid/uuid.dart';

import '../offline_constants.dart';
import '../offline_models.dart';

/// `sync_queue`: one entry per record, holding a reference only. The record
/// data stays in `ops_records`, so the queue is never a second copy.
class SyncQueueDao {
  SyncQueueDao(this._db);

  final Database _db;
  final StoreRef<String, Map<String, Object?>> _store = stringMapStoreFactory
      .store(OfflineStores.syncQueue);

  DatabaseClient _c(DatabaseClient? client) => client ?? _db;

  /// Emits whenever the queue store changes (and once on subscription).
  /// Read-only: listeners only re-read; nothing here writes.
  Stream<void> changes() => _store.query().onSnapshots(_db).map<void>((_) {});

  Future<SyncQueueEntry?> get(
    String workspaceId,
    String entityType,
    String recordId, {
    DatabaseClient? client,
  }) async {
    final value = await _store
        .record(LocalRecord.keyOf(workspaceId, entityType, recordId))
        .get(_c(client));

    if (value == null) return null;

    final entry = SyncQueueEntry.fromMap(value);
    return entry.workspaceId == workspaceId ? entry : null;
  }

  Future<List<SyncQueueEntry>> list(
    String workspaceId, {
    List<String>? statuses,
    DatabaseClient? client,
  }) async {
    final snapshots = await _store.find(
      _c(client),
      finder: Finder(
        filter: Filter.and([
          Filter.equals('workspaceId', workspaceId),
          if (statuses != null) Filter.inList('status', statuses),
        ]),
        sortOrders: [SortOrder('createdAt')],
      ),
    );

    return snapshots.map((s) => SyncQueueEntry.fromMap(s.value)).toList();
  }

  /// Entries the engine may run now: `pending` and `blocked` (a blocked
  /// entry is re-checked every pass, so it runs as soon as its parent
  /// finished) whose retry time has arrived. `failed` entries are permanent
  /// until the user retries them, so they only run on a manual sync
  /// ([ignoreBackoff]); an automatic run never retries them.
  Future<List<SyncQueueEntry>> nextRunnable(
    String workspaceId,
    DateTime now, {
    bool ignoreBackoff = false,
    DatabaseClient? client,
  }) async {
    final pending = await list(
      workspaceId,
      statuses: [
        QueueStatus.pending,
        QueueStatus.blocked,
        if (ignoreBackoff) QueueStatus.failed,
      ],
      client: client,
    );

    if (ignoreBackoff) {
      return pending;
    }

    return pending
        .where((e) => e.nextAttemptAt == null || !e.nextAttemptAt!.isAfter(now))
        .toList();
  }

  Future<Map<String, int>> countsByStatus(
    String workspaceId, {
    DatabaseClient? client,
  }) async {
    final counts = <String, int>{};

    for (final entry in await list(workspaceId, client: client)) {
      counts[entry.status] = (counts[entry.status] ?? 0) + 1;
    }

    return counts;
  }

  Future<int> total(String workspaceId, {DatabaseClient? client}) {
    return _store.count(
      _c(client),
      filter: Filter.equals('workspaceId', workspaceId),
    );
  }

  /// Called inside the same transaction as the record save.
  ///
  /// * No entry yet: create one (`create` for a never-synced record,
  ///   otherwise `update`).
  /// * Entry exists: keep it (a create stays a create across edits); a
  ///   failed/blocked entry goes back to pending so the new data is
  ///   retried; a conflict or in-flight entry keeps its status.
  Future<SyncQueueEntry> upsertForSave({
    required String workspaceId,
    required String entityType,
    required String recordId,
    required bool isNew,
    DatabaseClient? client,
  }) async {
    final existing = await get(
      workspaceId,
      entityType,
      recordId,
      client: client,
    );

    if (existing == null) {
      final entry = SyncQueueEntry(
        workspaceId: workspaceId,
        entityType: entityType,
        recordId: recordId,
        operation: isNew ? SyncOperation.create : SyncOperation.update,
        status: QueueStatus.pending,
        attemptCount: 0,
        createdAt: DateTime.now().toUtc(),
        opId: const Uuid().v4(),
      );
      await _put(entry, client);
      return entry;
    }

    final reopen =
        existing.status == QueueStatus.failed ||
        existing.status == QueueStatus.blocked;

    if (!reopen) return existing;

    final updated = existing.copyWith(
      status: QueueStatus.pending,
      clearNextAttemptAt: true,
      clearBlockedBy: true,
    );
    await _put(updated, client);
    return updated;
  }

  /// Called inside the same transaction as a tombstone write. The entry's
  /// operation becomes `delete`; an in-flight (`syncing`) or conflicted
  /// entry keeps its status so it is not run twice or silently reopened.
  Future<SyncQueueEntry> upsertForDelete({
    required String workspaceId,
    required String entityType,
    required String recordId,
    DatabaseClient? client,
  }) async {
    final existing = await get(
      workspaceId,
      entityType,
      recordId,
      client: client,
    );

    if (existing == null) {
      final entry = SyncQueueEntry(
        workspaceId: workspaceId,
        entityType: entityType,
        recordId: recordId,
        operation: SyncOperation.delete,
        status: QueueStatus.pending,
        attemptCount: 0,
        createdAt: DateTime.now().toUtc(),
        opId: const Uuid().v4(),
      );
      await _put(entry, client);
      return entry;
    }

    final keepStatus =
        existing.status == QueueStatus.syncing ||
        existing.status == QueueStatus.conflict;

    final updated = existing.copyWith(
      operation: SyncOperation.delete,
      status: keepStatus ? existing.status : QueueStatus.pending,
      clearNextAttemptAt: true,
      clearBlockedBy: true,
      // A different operation is a different identity.
      opId: existing.operation == SyncOperation.delete
          ? existing.opId
          : const Uuid().v4(),
    );
    await _put(updated, client);
    return updated;
  }

  /// Claims an entry for this run: `pending`/`blocked`/`failed`, or a
  /// `syncing` entry whose [lease] ran out (its worker died). Returns false
  /// when another worker holds a live claim or the entry is conflicted or
  /// gone, so two runs (two tabs, a late retry) never process one entry.
  Future<bool> markSyncing(
    String workspaceId,
    String entityType,
    String recordId, {
    Duration? lease,
    DatabaseClient? client,
  }) {
    final now = DateTime.now().toUtc();
    return _update(
      workspaceId,
      entityType,
      recordId,
      client,
      (entry) {
        return entry.copyWith(
          status: QueueStatus.syncing,
          lastAttemptAt: now,
          clearNextAttemptAt: true,
          clearBlockedBy: true,
        );
      },
      guard: (entry) {
        if (entry.status == QueueStatus.syncing) {
          return lease != null && _leaseExpired(entry, now, lease);
        }
        return QueueTransitions.canMove(entry.status, QueueStatus.syncing);
      },
    );
  }

  /// Retryable failure (network/server): stays pending, runs again after
  /// [retryAfter]. The attempt counter increments unless [countAttempt] is
  /// false (a paused run, e.g. sign-in expired, must not burn the budget).
  Future<void> markRetryLater(
    String workspaceId,
    String entityType,
    String recordId, {
    required String category,
    required String message,
    required Duration retryAfter,
    bool countAttempt = true,
    DatabaseClient? client,
  }) {
    return _update(workspaceId, entityType, recordId, client, (entry) {
      final now = DateTime.now().toUtc();
      return entry.copyWith(
        status: QueueStatus.pending,
        attemptCount: entry.attemptCount + (countAttempt ? 1 : 0),
        lastAttemptAt: now,
        nextAttemptAt: now.add(retryAfter),
        lastError: message,
        lastErrorCategory: category,
        clearBlockedBy: true,
      );
    }, guard: _notConflicted);
  }

  /// Non-retryable failure (permission/validation) or retries exhausted:
  /// needs the user to press Retry.
  Future<void> markFailed(
    String workspaceId,
    String entityType,
    String recordId, {
    required String category,
    required String message,
    DatabaseClient? client,
  }) {
    return _update(workspaceId, entityType, recordId, client, (entry) {
      return entry.copyWith(
        status: QueueStatus.failed,
        attemptCount: entry.attemptCount + 1,
        lastAttemptAt: DateTime.now().toUtc(),
        clearNextAttemptAt: true,
        lastError: message,
        lastErrorCategory: category,
        clearBlockedBy: true,
      );
    }, guard: _notConflicted);
  }

  /// The entry waits for a parent ([blockedBy] = `entityType/recordId`). It
  /// does not consume an attempt: waiting is not a failure. It is re-checked
  /// on every run, so it proceeds as soon as the parent is synced.
  Future<void> markBlocked(
    String workspaceId,
    String entityType,
    String recordId, {
    required String message,
    String? blockedBy,
    Duration? retryAfter,
    DatabaseClient? client,
  }) {
    return _update(workspaceId, entityType, recordId, client, (entry) {
      final now = DateTime.now().toUtc();
      return entry.copyWith(
        status: QueueStatus.blocked,
        lastAttemptAt: now,
        nextAttemptAt: retryAfter == null ? null : now.add(retryAfter),
        clearNextAttemptAt: retryAfter == null,
        lastError: message,
        lastErrorCategory: SyncErrorCategory.dependency,
        blockedBy: blockedBy,
      );
    }, guard: _notConflicted);
  }

  /// Remembers the create payload about to be sent (see
  /// [SyncQueueEntry.sentPayloads]); keeps the three most recent distinct
  /// payloads.
  Future<void> recordAttemptPayload(
    String workspaceId,
    String entityType,
    String recordId,
    Map<String, Object?> payload, {
    DatabaseClient? client,
  }) {
    final encoded = jsonEncode(payload);
    return _update(workspaceId, entityType, recordId, client, (entry) {
      final history = decodeSentPayloads(entry.sentPayloads)
          .map((p) => jsonEncode(p))
          .toList();
      if (history.isEmpty || history.last != encoded) history.add(encoded);
      final kept = history.length > 3
          ? history.sublist(history.length - 3)
          : history;
      return entry.copyWith(sentPayloads: '[${kept.join(',')}]');
    });
  }

  /// Decodes [SyncQueueEntry.sentPayloads]; anything unreadable is ignored.
  static List<Map<String, Object?>> decodeSentPayloads(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map) deepCopyMap(item),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> markConflict(
    String workspaceId,
    String entityType,
    String recordId, {
    required String message,
    DatabaseClient? client,
  }) {
    return _update(workspaceId, entityType, recordId, client, (entry) {
      return entry.copyWith(
        status: QueueStatus.conflict,
        lastAttemptAt: DateTime.now().toUtc(),
        clearNextAttemptAt: true,
        lastError: message,
        lastErrorCategory: SyncErrorCategory.dataConflict,
      );
    });
  }

  Future<void> markUidClaimed(
    String workspaceId,
    String entityType,
    String recordId, {
    DatabaseClient? client,
  }) {
    return _update(workspaceId, entityType, recordId, client, (entry) {
      return entry.copyWith(uidClaimed: true);
    });
  }

  /// Puts an entry back to pending with a clean slate (conflict resolved,
  /// manual retry, parent became available).
  Future<void> resetToPending(
    String workspaceId,
    String entityType,
    String recordId, {
    String? operation,
    bool resetAttempts = false,
    DatabaseClient? client,
  }) {
    return _update(workspaceId, entityType, recordId, client, (entry) {
      return entry.copyWith(
        operation: operation,
        status: QueueStatus.pending,
        attemptCount: resetAttempts ? 0 : entry.attemptCount,
        clearNextAttemptAt: true,
        clearError: true,
      );
    });
  }

  /// Manual "Retry Failed": every failed entry goes back to pending.
  Future<int> retryFailed(String workspaceId, {DatabaseClient? client}) async {
    final failed = await list(
      workspaceId,
      statuses: const [QueueStatus.failed],
      client: client,
    );

    for (final entry in failed) {
      await resetToPending(
        workspaceId,
        entry.entityType,
        entry.recordId,
        client: client,
      );
    }

    return failed.length;
  }

  /// Startup recovery: an entry left in `syncing` means the app stopped
  /// mid-sync. It is safe to run again because create is idempotent
  /// (existing id with identical data counts as already synced).
  Future<int> resetSyncingToPending(
    String workspaceId, {
    DatabaseClient? client,
  }) async {
    final stuck = await list(
      workspaceId,
      statuses: const [QueueStatus.syncing],
      client: client,
    );

    for (final entry in stuck) {
      await _put(
        entry.copyWith(status: QueueStatus.pending, clearNextAttemptAt: true),
        client,
      );
    }

    return stuck.length;
  }

  /// Gives a claim back without counting an attempt: used when the worker
  /// that holds it is shut down (logout, account switch) before finishing.
  /// Only a `syncing` entry moves; a result already recorded is kept.
  Future<bool> releaseClaim(
    String workspaceId,
    String entityType,
    String recordId, {
    DatabaseClient? client,
  }) {
    return _update(
      workspaceId,
      entityType,
      recordId,
      client,
      (entry) => entry.copyWith(status: QueueStatus.pending),
      guard: (entry) => entry.status == QueueStatus.syncing,
    );
  }

  /// Puts `syncing` entries whose [lease] ran out back to pending. Their
  /// worker stopped without reporting (app killed, database error inside a
  /// failure handler); a live worker keeps its entry because every claim is
  /// stamped with `lastAttemptAt`. Returns how many entries were reset.
  Future<int> resetStaleSyncing(
    String workspaceId, {
    required Duration lease,
    DateTime? now,
    DatabaseClient? client,
  }) async {
    final at = (now ?? DateTime.now()).toUtc();

    Future<int> run(DatabaseClient c) async {
      final stuck = await list(
        workspaceId,
        statuses: const [QueueStatus.syncing],
        client: c,
      );
      var reset = 0;
      for (final entry in stuck) {
        if (!_leaseExpired(entry, at, lease)) continue;
        await _put(
          entry.copyWith(
            status: QueueStatus.pending,
            clearNextAttemptAt: true,
            lastError: 'The previous sync run stopped before finishing.',
            lastErrorCategory: SyncErrorCategory.unknown,
          ),
          c,
        );
        reset++;
      }
      return reset;
    }

    if (client != null) return run(client);
    return _db.transaction(run);
  }

  Future<void> remove(
    String workspaceId,
    String entityType,
    String recordId, {
    DatabaseClient? client,
  }) async {
    final existing = await get(
      workspaceId,
      entityType,
      recordId,
      client: client,
    );

    if (existing == null) return;

    await _store.record(existing.queueId).delete(_c(client));
  }

  Future<int> deleteWorkspace(String workspaceId, {DatabaseClient? client}) {
    return _store.delete(
      _c(client),
      finder: Finder(filter: Filter.equals('workspaceId', workspaceId)),
    );
  }

  Future<void> _put(SyncQueueEntry entry, DatabaseClient? client) async {
    await _store.record(entry.queueId).put(_c(client), entry.toMap());
  }

  static bool _leaseExpired(
    SyncQueueEntry entry,
    DateTime now,
    Duration lease,
  ) {
    final last = entry.lastAttemptAt;
    return last == null || now.difference(last) >= lease;
  }

  static bool _notConflicted(SyncQueueEntry entry) =>
      entry.status != QueueStatus.conflict;

  /// Read-modify-write in one transaction. Returns whether the change was
  /// applied: false when the entry is gone or [guard] refused it.
  Future<bool> _update(
    String workspaceId,
    String entityType,
    String recordId,
    DatabaseClient? client,
    SyncQueueEntry Function(SyncQueueEntry entry) change, {
    bool Function(SyncQueueEntry entry)? guard,
  }) async {
    Future<bool> run(DatabaseClient c) async {
      final existing = await get(workspaceId, entityType, recordId, client: c);

      if (existing == null) return false;
      if (guard != null && !guard(existing)) return false;

      await _put(change(existing), c);
      return true;
    }

    if (client != null) return run(client);
    return _db.transaction(run);
  }
}
