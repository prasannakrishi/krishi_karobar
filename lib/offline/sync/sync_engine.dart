import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../services/sequences_service.dart';
import '../core/workspace_scope.dart';
import '../data/sync_queue_dao.dart';
import '../offline_constants.dart';
import '../offline_models.dart';
import '../offline_storage.dart';
import '../uid/expense_uid_service.dart';
import 'record_comparator.dart';
import 'sync_adapter.dart';
import 'sync_adapter_registry.dart';
import 'sync_error_classifier.dart';
import 'sync_remote_gateway.dart';

/// Serialized, idempotent background sync for the currently open workspace.
/// UI operations must persist locally first; this engine never runs on the UI
/// call stack and never deletes a local record until Firebase read-back passes.
///
/// Reliability rules (Stage 4):
/// * one run at a time, and one live claim per queue entry (`markSyncing`),
///   so two runs or two tabs never process the same entry;
/// * every failure is classified ([SyncErrorClassifier]): transient errors
///   back off and retry, permanent ones stop until the user retries, and a
///   sign-in problem pauses the run without spending the entry's attempts;
/// * a `syncing` entry whose worker died is recovered after [staleLease];
/// * children wait (`blocked`) for their parents, never fail because of them;
/// * a result is only applied if the record is unchanged (`completeSync`
///   compares revisions), so a late acknowledgement never overwrites a newer
///   local edit;
/// * no run touches a workspace other than the one it was started for.
class SyncEngine {
  SyncEngine({
    required OfflineStorage storage,
    required SyncRemoteGateway remote,
    required SequenceService sequences,
    required ExpenseUidService expenseUid,
    SyncAdapterRegistry? registry,
    this.maxAttempts = 12,
    this.staleLease = const Duration(minutes: 3),
    this.shutdownGrace = const Duration(seconds: 5),
  }) : _storage = storage,
       _remote = remote,
       _sequences = sequences,
       _expenseUid = expenseUid,
       _registry = registry ?? SyncAdapterRegistry.standard();

  final OfflineStorage _storage;
  final SyncRemoteGateway _remote;
  final SequenceService _sequences;
  final ExpenseUidService _expenseUid;
  final SyncAdapterRegistry _registry;
  final int maxAttempts;

  /// How long a `syncing` claim is trusted. Longer than the slowest possible
  /// entry (several bounded Firebase calls), so a live worker is never
  /// mistaken for a dead one.
  final Duration staleLease;

  /// How long [stop] / [dispose] wait for the entry being written right now
  /// before giving its claim back. Writes are never abandoned: a late result
  /// is still applied, and a claim released early is only a `pending` entry
  /// that the idempotent create/update/delete logic runs again safely.
  final Duration shutdownGrace;

  WorkspaceScope? _scope;
  _InFlight? _inFlight;
  StreamSubscription<bool>? _connectionSubscription;
  Future<void>? _running;
  Timer? _retryTimer;
  bool _disposed = false;
  bool _pausedByAuth = false;

  final ValueNotifier<bool> isSyncing = ValueNotifier<bool>(false);
  final ValueNotifier<int> syncedCount = ValueNotifier<int>(0);
  final ValueNotifier<int> pendingCount = ValueNotifier<int>(0);
  final ValueNotifier<double> progress = ValueNotifier<double>(0);

  /// A run can finish after [dispose]; its notifiers are gone by then.
  void _publish<T>(ValueNotifier<T> notifier, T value) {
    if (!_disposed) notifier.value = value;
  }

  /// Must be called only after WorkspaceRepository.open(scope) succeeds.
  Future<void> start(WorkspaceScope scope) async {
    debugPrint('[SYNC_ENGINE_START_REQUESTED] scope=$scope');
    scope.validate();
    debugPrint(
      '[SYNC_SCOPE_RESOLVED] workspaceId=${scope.workspaceId} authUid=${scope.authUid}',
    );
    if (_disposed) return;
    if (_scope?.workspaceId == scope.workspaceId &&
        _connectionSubscription != null) {
      if (await _remote.isConnected()) unawaited(syncNow());
      return;
    }
    _scope = scope;
    _retryTimer?.cancel();
    await _connectionSubscription?.cancel();
    _connectionSubscription = _remote.connectionChanges().listen(
      (connected) {
        debugPrint('[SYNC_CONNECTIVITY_CHANGED] connected=$connected');
        if (connected) unawaited(syncNow());
      },
      onError: (Object error, StackTrace stack) {
        debugPrint('Offline sync connection stream: $error');
      },
    );
    if (await _remote.isConnected()) unawaited(syncNow());
  }

  /// Stops syncing for the current workspace (logout, account switch, lock).
  /// A run in flight stops before its next entry; the entry being written
  /// right now gets [shutdownGrace] to finish, and if it does not, its claim
  /// is given back so it can never stay `syncing`. Nothing is deleted.
  /// Safe to call repeatedly and while a sync is running.
  Future<void> stop() async {
    _scope = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    final subscription = _connectionSubscription;
    _connectionSubscription = null;
    await subscription?.cancel();
    await _settleActiveRun();
  }

  /// Waits for the active run (bounded) and releases the claim it still
  /// holds. Never throws: the run reports its own failures.
  Future<void> _settleActiveRun() async {
    final active = _running;
    if (active != null) {
      await active
          .timeout(shutdownGrace, onTimeout: () {})
          .catchError((Object _) {});
    }
    final stuck = _inFlight;
    _inFlight = null;
    if (stuck == null) return;
    try {
      await _storage.queue.releaseClaim(
        stuck.workspaceId,
        stuck.entityType,
        stuck.recordId,
      );
    } catch (error) {
      debugPrint('[SYNC_CLAIM_RELEASE_FAILED] $error');
    }
  }

  /// Startup recovery: puts entries an INTERRUPTED run left in `syncing` back
  /// to `pending`. While a sync is in flight its `syncing` entries are live,
  /// not stale, so nothing is reset then (repeated workspace activation can
  /// never push in-flight entries back to pending). Runs under the same
  /// single-flight guard as [syncNow], so a sync cannot start halfway
  /// through the reset. Returns how many entries were reset.
  Future<int> recoverInterruptedEntries(String workspaceId) async {
    if (_disposed || _running != null) return 0;

    final recovery = _storage.queue.resetSyncingToPending(workspaceId);
    final run = recovery.then<void>((_) {}, onError: (Object _) {});
    _running = run;
    try {
      return await recovery;
    } finally {
      if (identical(_running, run)) _running = null;
    }
  }

  /// Can be called from connectivity callbacks, app resume, or a manual
  /// refresh. Concurrent calls share the same future (no duplicate writes).
  Future<void> syncNow({bool isManual = false}) {
    if (_disposed || _scope == null) return Future<void>.value();
    if (isManual) {
      debugPrint('[SYNC_MANUAL_TRIGGER] Manual sync requested by user.');
    }
    final active = _running;
    if (active != null) return active;
    final run = _runQueue(isManual: isManual);
    _running = run;
    return run.whenComplete(() {
      if (identical(_running, run)) _running = null;
    });
  }

  /// True while [scope] is still the workspace this engine serves and the
  /// local database still has it open. Checked before every entry, so a
  /// logout or account switch in the middle of a run stops it.
  Future<bool> _scopeIsCurrent(WorkspaceScope scope) async {
    if (_disposed || _scope?.workspaceId != scope.workspaceId) return false;
    final info = await _storage.workspaces.current();
    return info != null && info.workspaceId == scope.workspaceId;
  }

  Future<void> _runQueue({bool isManual = false}) async {
    final scope = _scope;
    if (scope == null || _disposed) return;

    final connected = await _remote.isConnected();
    debugPrint(
      '[SYNC_ENGINE_STARTED] Workspace=${scope.workspaceId} manual=$isManual',
    );
    debugPrint('[SYNC_CONNECTION_STATE] connected=$connected');

    if (!connected) return;

    _publish(isSyncing, true);
    _publish(syncedCount, 0);
    _pausedByAuth = false;
    try {
      final recovered = await _storage.queue.resetStaleSyncing(
        scope.workspaceId,
        lease: staleLease,
      );
      if (recovered > 0) {
        debugPrint('[SYNC_STALE_RECOVERED] entries=$recovered');
      }

      final counts = await _storage.queue.countsByStatus(scope.workspaceId);
      final runnable = await _runnableCount(scope);
      _publish(pendingCount, runnable);
      debugPrint('[SYNC_QUEUE_COUNTS] statusCounts=$counts runnable=$runnable');

      if (runnable == 0 && !isManual) {
        _publish(progress, 1.0);
        return;
      }
      _publish(progress, 0.0);

      // Repeat passes so child records blocked by a parent in the first pass
      // can sync after that parent has completed. Every pass is finite.
      var madeProgress = true;
      var passes = 0;
      while (madeProgress && passes++ < 4 && _scope != null && !_disposed) {
        madeProgress = false;
        final entries = _orderForSync(
          await _storage.queue.nextRunnable(
            scope.workspaceId,
            DateTime.now().toUtc(),
            ignoreBackoff: isManual,
          ),
        );

        debugPrint(
          '[SYNC_QUEUE_FETCHED] Fetched ${entries.length} entries for processing.',
        );

        for (final entry in entries) {
          if (_pausedByAuth) return;
          if (!await _scopeIsCurrent(scope)) return;
          if (!await _remote.isConnected()) return;
          debugPrint(
            '[SYNC_QUEUE_ITEM_SELECTED] id=${entry.recordId} entityType=${entry.entityType} op=${entry.operation}',
          );
          final bool didSync;
          try {
            didSync = await _syncEntry(scope, entry);
          } finally {
            _inFlight = null;
          }
          if (didSync) {
            madeProgress = true;
            _publish(syncedCount, syncedCount.value + 1);
            debugPrint(
              '[SYNC_QUEUE_COMPLETED] Successfully completed id=${entry.recordId} entityType=${entry.entityType}',
            );
          }
          if (_disposed) return;
          _publish(pendingCount, await _runnableCount(scope));
          final total = syncedCount.value + pendingCount.value;
          _publish(
            progress,
            total == 0
                ? 1.0
                : (syncedCount.value / total).clamp(0.0, 1.0).toDouble(),
          );
        }
      }
    } catch (error, stack) {
      debugPrint('Offline SyncEngine queue error: $error\n$stack');
    } finally {
      _publish(isSyncing, false);
      await _scheduleNextRetry(scope);
    }
  }

  /// Parents before children (adapter rank), then oldest first. Deletes run
  /// after every create/update, children before parents.
  List<SyncQueueEntry> _orderForSync(List<SyncQueueEntry> entries) {
    int rank(SyncQueueEntry entry) {
      final adapter = _registry.tryAdapterFor(_canonicalType(entry.entityType));
      final base = adapter?.dependencyRank ?? 50;
      return entry.operation == SyncOperation.delete ? 1000 - base : base;
    }

    int phase(SyncQueueEntry entry) =>
        entry.operation == SyncOperation.delete ? 1 : 0;

    final sorted = List<SyncQueueEntry>.of(entries);
    sorted.sort((a, b) {
      final byPhase = phase(a).compareTo(phase(b));
      if (byPhase != 0) return byPhase;
      final byRank = rank(a).compareTo(rank(b));
      if (byRank != 0) return byRank;
      return a.createdAt.compareTo(b.createdAt);
    });
    return sorted;
  }

  /// Entries that are backing off are only picked up by a later run. Without
  /// a timer a transient failure on a device that stays online would wait for
  /// the next connectivity change, so the next due time is scheduled here.
  Future<void> _scheduleNextRetry(WorkspaceScope scope) async {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (_disposed || _scope?.workspaceId != scope.workspaceId) return;
    if (_pausedByAuth) return;

    try {
      final entries = await _storage.queue.list(
        scope.workspaceId,
        statuses: const [QueueStatus.pending, QueueStatus.blocked],
      );
      final now = DateTime.now().toUtc();
      DateTime? next;
      for (final entry in entries) {
        final at = entry.nextAttemptAt;
        if (at == null) continue;
        if (next == null || at.isBefore(next)) next = at;
      }
      if (next == null) return;

      var delay = next.difference(now);
      if (delay < const Duration(seconds: 1)) {
        delay = const Duration(seconds: 1);
      }
      if (delay > OfflineBackoff.max) delay = OfflineBackoff.max;
      _retryTimer = Timer(delay, () {
        _retryTimer = null;
        unawaited(syncNow());
      });
    } catch (error) {
      debugPrint('Offline SyncEngine retry schedule: $error');
    }
  }

  /// Pending/syncing entries (deletes included) of the workspace.
  Future<int> _runnableCount(WorkspaceScope scope) async {
    final entries = await _storage.queue.list(scope.workspaceId);
    return entries
        .where(
          (e) =>
              e.status == QueueStatus.pending ||
              e.status == QueueStatus.syncing,
        )
        .length;
  }

  Future<bool> _syncEntry(WorkspaceScope scope, SyncQueueEntry entry) async {
    final type = _canonicalType(entry.entityType);

    // Queue ownership: an entry of another workspace is never processed.
    if (entry.workspaceId != scope.workspaceId) {
      debugPrint(
        '[SYNC_WORKSPACE_MISMATCH] entry=${entry.workspaceId} scope=${scope.workspaceId}',
      );
      return false;
    }

    final adapter = _registry.tryAdapterFor(type);
    if (adapter == null) {
      await _storage.queue.markFailed(
        scope.workspaceId,
        entry.entityType,
        entry.recordId,
        category: SyncErrorCategory.validation,
        message: 'No sync adapter registered for ${entry.entityType}.',
      );
      return false;
    }

    LocalRecord? record = await _storage.localRecords.getRecord(
      scope,
      entry.entityType,
      entry.recordId,
    );
    // Existing local records may have been written with the canonical type.
    record ??= await _storage.localRecords.getRecord(
      scope,
      type,
      entry.recordId,
    );

    if (record != null && record.workspaceId != scope.workspaceId) {
      await _storage.queue.markFailed(
        scope.workspaceId,
        entry.entityType,
        entry.recordId,
        category: SyncErrorCategory.validation,
        message: 'The record belongs to a different workspace.',
      );
      return false;
    }

    // A delete needs only the type, id and path, never the record body, so
    // it also runs when the local record is already gone.
    if (entry.operation == SyncOperation.delete) {
      return _syncDeleteEntry(scope, entry, adapter, record);
    }

    if (record == null) {
      await _storage.queue.markFailed(
        scope.workspaceId,
        entry.entityType,
        entry.recordId,
        category: SyncErrorCategory.validation,
        message: 'Queue points to a missing local record.',
      );
      return false;
    }

    try {
      // Dependencies first: a waiting child is not claimed and not counted
      // as an attempt.
      if (await _isBlockedByParent(scope, entry, adapter, record)) {
        return false;
      }

      final claimed = await _storage.queue.markSyncing(
        scope.workspaceId,
        entry.entityType,
        entry.recordId,
        lease: staleLease,
      );
      if (!claimed) {
        debugPrint(
          '[SYNC_CLAIM_REFUSED] id=${entry.recordId} entityType=$type',
        );
        return false;
      }
      _inFlight = _InFlight(
        scope.workspaceId,
        entry.entityType,
        entry.recordId,
      );

      final context = SyncAdapterContext(
        scope: scope,
        reference: (referenceType, id) async {
          final local = await _storage.snapshots.get(
            scope.workspaceId,
            referenceType,
            id,
          );
          if (local != null) return local;
          final refAdapter = _registry.tryAdapterFor(
            _canonicalType(referenceType),
          );
          final path =
              refAdapter?.remotePath ?? _referenceRemotePath(referenceType);
          if (path == null) return null;
          return _remote.readRecord(path, id);
        },
        expenseUid: _expenseUid,
        generateSequence: _sequences.generateSequence,
        generateActivityUid: _sequences.generateActivityUid,
      );

      debugPrint(
        '[SYNC_ADAPTER_STARTED] id=${entry.recordId} entityType=$type adapter=${adapter.runtimeType}',
      );
      debugPrint(
        '[SYNC_FIREBASE_WRITE_STARTED] id=${entry.recordId} path=${adapter.remotePath}',
      );

      if (entry.operation == SyncOperation.create || record.isNew) {
        return await _syncCreate(scope, entry, adapter, context, record);
      }
      return await _syncUpdate(scope, entry, adapter, record);
    } catch (error, stack) {
      debugPrint(
        '[SYNC_FIREBASE_WRITE_FAILED] id=${entry.recordId} entityType=$type error=$error\n$stack',
      );
      await _recordFailure(scope, entry, error);
    }
    return false;
  }

  Future<bool> _syncCreate(
    WorkspaceScope scope,
    SyncQueueEntry entry,
    SyncAdapter adapter,
    SyncAdapterContext context,
    LocalRecord record,
  ) async {
    final uid = await adapter.resolveUid(
      context,
      record,
      uidClaimed: entry.uidClaimed,
    );
    if (uid != null && uid.changed) {
      record = await _storage.localRecords.applyEngineUpdate(
        scope,
        entityType: record.entityType,
        recordId: record.recordId,
        patch: {'uId': uid.uId},
        uidClaimed: adapter.entityType == SyncEntity.expense,
      );
    }
    final payload = adapter.buildCreatePayload(record, opId: entry.opId);

    if (adapter.writeMode == SyncWriteMode.merge) {
      await _remote.mergeRecord(adapter.remotePath, record.recordId, payload);
      final acknowledged =
          adapter.verification == SyncVerification.writeAcknowledged;
      final server = acknowledged
          ? payload
          : await _remote.readRecord(adapter.remotePath, record.recordId);
      if (server == null ||
          !RecordComparator.matches(expected: payload, actual: server)) {
        throw StateError('Firebase read-back did not match the saved payload.');
      }
      await _storage.localRecords.completeSync(
        scope,
        entityType: record.entityType,
        recordId: record.recordId,
        syncedRevision: record.revision,
        verifiedServerData: server,
        referenceType: adapter.referenceType,
      );
      debugPrint(
        '[SYNC_FIREBASE_WRITE_SUCCESS] id=${entry.recordId} path=${adapter.remotePath}',
      );
      return true;
    }

    // Remember what is about to be sent: if the write lands but its
    // acknowledgement is lost, the retry recognizes its own earlier write.
    await _storage.queue.recordAttemptPayload(
      scope.workspaceId,
      entry.entityType,
      entry.recordId,
      payload,
    );

    final result = await _remote.createIfAbsent(
      adapter.remotePath,
      record.recordId,
      payload,
    );
    final server = await _remote.readRecord(
      adapter.remotePath,
      record.recordId,
    );
    if (server == null) {
      throw TimeoutException(
        'Firebase write was not visible during read-back.',
      );
    }

    if (result == RemoteCreateResult.alreadyExists &&
        !RecordComparator.matches(expected: payload, actual: server)) {
      final earlier = SyncQueueDao.decodeSentPayloads(entry.sentPayloads);
      final isOwnEarlierWrite =
          (server['_lastOpId']?.toString() == entry.opId) ||
          earlier.any(
            (sent) => RecordComparator.matches(expected: sent, actual: server),
          );

      if (!isOwnEarlierWrite) {
        await _storage.localRecords.raiseConflict(
          scope,
          entityType: record.entityType,
          recordId: record.recordId,
          conflictType: ConflictType.idConflict,
          detail: 'A different server record already uses this immutable id.',
          remoteData: server,
        );
        return false;
      }

      // The create landed earlier (acknowledgement lost) and the record was
      // edited since: bring the server copy up to the current local data.
      final patch = adapter.buildUpdatePatch(record);
      await _remote.mergeRecord(adapter.remotePath, record.recordId, patch);
      final verified =
          adapter.verification == SyncVerification.writeAcknowledged
          ? {...server, ...patch}
          : await _remote.readRecord(adapter.remotePath, record.recordId);
      if (verified == null ||
          !RecordComparator.matches(expected: patch, actual: verified)) {
        throw StateError('Firebase update read-back did not match the patch.');
      }
      await _storage.localRecords.completeSync(
        scope,
        entityType: record.entityType,
        recordId: record.recordId,
        syncedRevision: record.revision,
        verifiedServerData: verified,
        serverUpdatedAt: verified['updatedAt']?.toString(),
        referenceType: adapter.referenceType,
      );
      debugPrint(
        '[SYNC_CREATE_RECOVERED_LOST_ACK] id=${entry.recordId} path=${adapter.remotePath}',
      );
      return true;
    }

    if (!RecordComparator.matches(expected: payload, actual: server)) {
      throw StateError('Firebase read-back did not match the saved payload.');
    }
    await _storage.localRecords.completeSync(
      scope,
      entityType: record.entityType,
      recordId: record.recordId,
      syncedRevision: record.revision,
      verifiedServerData: server,
      serverUpdatedAt: server['updatedAt']?.toString(),
      referenceType: adapter.referenceType,
    );
    debugPrint(
      '[SYNC_FIREBASE_WRITE_SUCCESS] id=${entry.recordId} path=${adapter.remotePath}',
    );
    return true;
  }

  Future<bool> _syncUpdate(
    WorkspaceScope scope,
    SyncQueueEntry entry,
    SyncAdapter adapter,
    LocalRecord record,
  ) async {
    Map<String, Object?>? server;
    if (adapter.verification == SyncVerification.readBack) {
      server = await _remote.readRecord(adapter.remotePath, record.recordId);
      if (server == null) {
        await _storage.localRecords.raiseConflict(
          scope,
          entityType: record.entityType,
          recordId: record.recordId,
          conflictType: ConflictType.updateVsDelete,
          detail:
              'The server record was deleted by another device after it was loaded.',
          remoteDeleted: true,
        );
        return false;
      }
      final base = record.baseUpdatedAt;
      final remoteUpdatedAt = server['updatedAt']?.toString();
      if (base != null &&
          remoteUpdatedAt != null &&
          !RecordComparator.sameValue(base, remoteUpdatedAt)) {
        await _storage.localRecords.raiseConflict(
          scope,
          entityType: record.entityType,
          recordId: record.recordId,
          conflictType: ConflictType.dataConflict,
          detail: 'The server record changed after it was loaded.',
          remoteData: server,
        );
        return false;
      }
    }

    final patch = adapter.buildUpdatePatch(record, opId: entry.opId);
    await _remote.mergeRecord(adapter.remotePath, record.recordId, patch);
    final verified = adapter.verification == SyncVerification.writeAcknowledged
        ? {...?server, ...patch}
        : await _remote.readRecord(adapter.remotePath, record.recordId);
    if (verified == null ||
        !RecordComparator.matches(expected: patch, actual: verified)) {
      throw StateError('Firebase update read-back did not match the patch.');
    }
    await _storage.localRecords.completeSync(
      scope,
      entityType: record.entityType,
      recordId: record.recordId,
      syncedRevision: record.revision,
      verifiedServerData: verified,
      serverUpdatedAt: verified['updatedAt']?.toString(),
      referenceType: adapter.referenceType,
    );
    debugPrint(
      '[SYNC_FIREBASE_WRITE_SUCCESS] id=${entry.recordId} path=${adapter.remotePath}',
    );
    return true;
  }

  /// True (and the entry is marked `blocked`, or failed for a cycle) when a
  /// parent record must sync first.
  Future<bool> _isBlockedByParent(
    WorkspaceScope scope,
    SyncQueueEntry entry,
    SyncAdapter adapter,
    LocalRecord record,
  ) async {
    final cycle = await _findCycle(scope, entry.entityType, entry.recordId);
    if (cycle != null) {
      await _storage.queue.markFailed(
        scope.workspaceId,
        entry.entityType,
        entry.recordId,
        category: SyncErrorCategory.validation,
        message: 'Circular dependency: $cycle.',
      );
      return true;
    }

    for (final parent in adapter.parentsOf(record)) {
      final parentAdapter = _registry.tryAdapterFor(
        _canonicalType(parent.entityType),
      );
      if (parentAdapter == null) continue;

      final blockedBy = '${parent.entityType}/${parent.recordId}';

      // A parent that is itself still queued (waiting, running, failed or in
      // conflict) must finish first.
      final parentEntry = await _storage.queue.get(
        scope.workspaceId,
        parent.entityType,
        parent.recordId,
      );
      if (parentEntry != null) {
        final reason = switch (parentEntry.status) {
          QueueStatus.failed => 'Parent $blockedBy failed and needs a retry.',
          QueueStatus.conflict =>
            'Parent $blockedBy has an unresolved conflict.',
          _ => 'Waiting for local parent $blockedBy.',
        };
        debugPrint(
          '[SYNC_BLOCKED] ${entry.entityType}/${entry.recordId}: $reason',
        );
        await _storage.queue.markBlocked(
          scope.workspaceId,
          entry.entityType,
          entry.recordId,
          message: reason,
          blockedBy: blockedBy,
        );
        return true;
      }

      final localSnapshot = await _storage.snapshots.get(
        scope.workspaceId,
        parent.entityType,
        parent.recordId,
      );
      if (localSnapshot != null) continue;

      final parentRemote = await _remote.readRecord(
        parentAdapter.remotePath,
        parent.recordId,
      );
      if (parentRemote == null) {
        debugPrint(
          '[SYNC_BLOCKED] Parent $blockedBy not found on remote or snapshot',
        );
        await _storage.queue.markBlocked(
          scope.workspaceId,
          entry.entityType,
          entry.recordId,
          message: 'Waiting for remote parent $blockedBy.',
          blockedBy: blockedBy,
          retryAfter: const Duration(seconds: 5),
        );
        return true;
      }
    }
    return false;
  }

  /// Returns a readable cycle (`a -> b -> a`) among queued parents, or null.
  /// Depth is bounded, so a corrupt chain can never loop forever.
  Future<String?> _findCycle(
    WorkspaceScope scope,
    String entityType,
    String recordId,
  ) async {
    final startKey = '${_canonicalType(entityType)}/$recordId';
    final path = <String>[startKey];

    Future<String?> visit(String type, String id, int depth) async {
      if (depth > 16) return null;
      final adapter = _registry.tryAdapterFor(_canonicalType(type));
      if (adapter == null) return null;
      final record =
          await _storage.localRecords.getRecord(scope, type, id) ??
          await _storage.localRecords.getRecord(
            scope,
            _canonicalType(type),
            id,
          );
      if (record == null) return null;

      for (final parent in adapter.parentsOf(record)) {
        final key = '${_canonicalType(parent.entityType)}/${parent.recordId}';
        if (key == startKey) return [...path, key].join(' -> ');
        if (path.contains(key)) continue;
        final queued = await _storage.queue.get(
          scope.workspaceId,
          parent.entityType,
          parent.recordId,
        );
        if (queued == null) continue;
        path.add(key);
        final found = await visit(
          parent.entityType,
          parent.recordId,
          depth + 1,
        );
        if (found != null) return found;
        path.removeLast();
      }
      return null;
    }

    return visit(entityType, recordId, 0);
  }

  /// Removes a locally deleted record from Firebase and then cleans up.
  ///
  /// The tombstone and its queue entry stay until Firebase has confirmed the
  /// record is gone, so a failure, a restart or a lost connection just runs
  /// the delete again; removing a record that is already absent succeeds,
  /// which makes the whole step idempotent. Only the type, id and path are
  /// used, so it also works when the local record body is gone.
  ///
  /// A server copy that another device changed after this workspace loaded
  /// it is NOT deleted: the delete becomes a delete-versus-update conflict.
  Future<bool> _syncDeleteEntry(
    WorkspaceScope scope,
    SyncQueueEntry entry,
    SyncAdapter adapter,
    LocalRecord? record,
  ) async {
    final type = _canonicalType(entry.entityType);

    // Never remove a live record because of a stray queue entry.
    if (record != null && !record.isDeleted) {
      await _storage.queue.markFailed(
        scope.workspaceId,
        entry.entityType,
        entry.recordId,
        category: SyncErrorCategory.validation,
        message: 'A delete is queued for a record that is not deleted.',
      );
      return false;
    }

    try {
      final claimed = await _storage.queue.markSyncing(
        scope.workspaceId,
        entry.entityType,
        entry.recordId,
        lease: staleLease,
      );
      if (!claimed) return false;
      _inFlight = _InFlight(
        scope.workspaceId,
        entry.entityType,
        entry.recordId,
      );

      debugPrint(
        '[SYNC_DELETE_STARTED] id=${entry.recordId} entityType=$type path=${adapter.remotePath}',
      );

      // A create that never got confirmed may not exist on Firebase at all.
      // When that is certain nothing is sent; when it can not be checked the
      // (idempotent) delete below runs anyway.
      final neverConfirmed =
          record != null && record.isNew && record.baseUpdatedAt == null;
      if (neverConfirmed && await _isAbsentRemotely(adapter, entry.recordId)) {
        await _storage.localRecords.completeDelete(
          scope,
          entityType: entry.entityType,
          recordId: entry.recordId,
          referenceType: adapter.referenceType,
        );
        debugPrint(
          '[SYNC_DELETE_SKIPPED_NEVER_UPLOADED] id=${entry.recordId} entityType=$type',
        );
        return true;
      }

      if (record != null &&
          await _deleteHitsNewerServerCopy(scope, adapter, record)) {
        return false;
      }

      await _remote.deleteRecord(adapter.remotePath, entry.recordId);

      if (adapter.verification == SyncVerification.readBack) {
        final remaining = await _remote.readRecord(
          adapter.remotePath,
          entry.recordId,
        );
        if (remaining != null) {
          throw StateError('Firebase record still exists after the delete.');
        }
      }

      await _storage.localRecords.completeDelete(
        scope,
        entityType: entry.entityType,
        recordId: entry.recordId,
        referenceType: adapter.referenceType,
      );
      debugPrint('[SYNC_DELETE_SUCCESS] id=${entry.recordId} entityType=$type');
      return true;
    } catch (error, stack) {
      debugPrint(
        '[SYNC_DELETE_FAILED] id=${entry.recordId} entityType=$type error=$error\n$stack',
      );
      await _recordFailure(scope, entry, error);
    }
    return false;
  }

  /// Raises a delete-versus-update conflict and returns true when the server
  /// copy changed after the deleted record was loaded. Only a record with a
  /// known base (`baseUpdatedAt`) can be compared; without one the delete
  /// proceeds as before.
  Future<bool> _deleteHitsNewerServerCopy(
    WorkspaceScope scope,
    SyncAdapter adapter,
    LocalRecord record,
  ) async {
    final base = record.baseUpdatedAt;
    if (base == null || adapter.verification != SyncVerification.readBack) {
      return false;
    }

    final server = await _remote.readRecord(
      adapter.remotePath,
      record.recordId,
    );
    final remoteUpdatedAt = server?['updatedAt']?.toString();
    if (server == null ||
        remoteUpdatedAt == null ||
        RecordComparator.sameValue(base, remoteUpdatedAt)) {
      return false;
    }

    await _storage.localRecords.raiseConflict(
      scope,
      entityType: record.entityType,
      recordId: record.recordId,
      conflictType: ConflictType.deleteVsUpdate,
      detail:
          'The server record was changed by another device after it was loaded; it was not deleted.',
      remoteData: server,
    );
    return true;
  }

  /// True only when Firebase positively reports no record. Any failure to
  /// find out (a role that may not read this path, no connection) is
  /// "unknown", and the caller then deletes anyway.
  Future<bool> _isAbsentRemotely(SyncAdapter adapter, String recordId) async {
    if (adapter.verification != SyncVerification.readBack) return false;
    try {
      return await _remote.readRecord(adapter.remotePath, recordId) == null;
    } catch (_) {
      return false;
    }
  }

  /// Persists the outcome of a failed step. Transient failures back off
  /// exponentially up to [maxAttempts] (then need a manual retry, keeping
  /// the real category); permanent failures stop at once; a sign-in problem
  /// pauses the run and does not spend an attempt. A failure while recording
  /// the failure is logged only: the entry stays `syncing` and the stale
  /// lease recovers it, so it can never be stuck for good.
  Future<void> _recordFailure(
    WorkspaceScope scope,
    SyncQueueEntry entry,
    Object error,
  ) async {
    final failure = SyncErrorClassifier.classify(error);
    try {
      if (failure.pausesRun) {
        _pausedByAuth = true;
        await _storage.queue.markRetryLater(
          scope.workspaceId,
          entry.entityType,
          entry.recordId,
          category: failure.category,
          message: failure.message,
          retryAfter: const Duration(minutes: 1),
          countAttempt: false,
        );
        return;
      }

      if (!failure.retryable) {
        await _storage.queue.markFailed(
          scope.workspaceId,
          entry.entityType,
          entry.recordId,
          category: failure.category,
          message: failure.message,
        );
        return;
      }

      final attempts = entry.attemptCount + 1;
      if (attempts >= maxAttempts) {
        await _storage.queue.markFailed(
          scope.workspaceId,
          entry.entityType,
          entry.recordId,
          category: failure.category,
          message: 'Gave up after $attempts attempts: ${failure.message}',
        );
        return;
      }

      await _storage.queue.markRetryLater(
        scope.workspaceId,
        entry.entityType,
        entry.recordId,
        category: failure.category,
        message: failure.message,
        retryAfter: OfflineBackoff.delayFor(attempts),
      );
    } catch (error, stack) {
      debugPrint('[SYNC_FAILURE_NOT_RECORDED] $error\n$stack');
    }
  }

  String? _referenceRemotePath(String type) {
    switch (type) {
      case 'vehicle':
        return 'vehicles';
      case 'service':
        return 'services';
      case 'expense_category':
      case 'expenseCategory':
        return 'expensecategories';
      case 'activity_location':
      case 'activity_locations':
        return 'activity_locations';
      case 'expense_location':
      case 'expense_locations':
        return 'expense_locations';
      default:
        return null;
    }
  }

  String _canonicalType(String type) => SyncEntity.canonical(type);

  /// Idempotent. Stops syncing, then disposes the notifiers; a run that is
  /// still unwinding checks `_disposed` before it touches them.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    isSyncing.dispose();
    syncedCount.dispose();
    pendingCount.dispose();
    progress.dispose();
  }
}

/// The queue entry this engine currently holds a claim on.
class _InFlight {
  const _InFlight(this.workspaceId, this.entityType, this.recordId);

  final String workspaceId;
  final String entityType;
  final String recordId;
}
