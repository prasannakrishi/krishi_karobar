import 'dart:async';

import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/models/user_types.dart';
import 'package:krishi_karobar/offline/core/workspace_access.dart';
import 'package:krishi_karobar/offline/core/workspace_scope.dart';
import 'package:krishi_karobar/offline/offline_constants.dart';
import 'package:krishi_karobar/offline/offline_models.dart';
import 'package:krishi_karobar/offline/offline_storage.dart';
import 'package:krishi_karobar/offline/sync/sync_engine.dart';
import 'package:krishi_karobar/offline/sync/sync_error_classifier.dart';
import 'package:krishi_karobar/offline/sync/sync_remote_gateway.dart';
import 'package:krishi_karobar/offline/uid/expense_uid_service.dart';
import 'package:krishi_karobar/services/sequences_service.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_memory.dart';

/// In-memory Firebase with failure injection.
class _Remote implements SyncRemoteGateway {
  final Map<String, Map<String, Object?>> store = {};
  bool connected = true;
  int createCalls = 0;
  int deleteCalls = 0;
  int mergeCalls = 0;

  /// Thrown by the next write call (then cleared).
  Object? failNextWrite;

  /// The next createIfAbsent lands, then reports a timeout (lost ack).
  bool loseNextCreateAck = false;

  /// When set, createIfAbsent signals [createEntered] and waits for the gate
  /// before writing: a Firebase call that is still in flight.
  Completer<void>? createGate;
  Completer<void>? createEntered;

  @override
  Stream<bool> connectionChanges() => const Stream<bool>.empty();

  @override
  Future<bool> isConnected() async => connected;

  @override
  Future<Map<String, Object?>?> readRecord(String path, String id) async {
    final value = store['$path/$id'];
    return value == null ? null : deepCopyMap(value);
  }

  void _maybeFail() {
    final error = failNextWrite;
    if (error != null) {
      failNextWrite = null;
      throw error;
    }
  }

  @override
  Future<RemoteCreateResult> createIfAbsent(
    String path,
    String id,
    Map<String, Object?> payload,
  ) async {
    createCalls++;
    final gate = createGate;
    if (gate != null) {
      createEntered?.complete();
      await gate.future;
    }
    _maybeFail();
    if (store.containsKey('$path/$id')) return RemoteCreateResult.alreadyExists;
    store['$path/$id'] = deepCopyMap(payload);
    if (loseNextCreateAck) {
      loseNextCreateAck = false;
      throw TimeoutException('ack lost');
    }
    return RemoteCreateResult.created;
  }

  @override
  Future<void> mergeRecord(
    String path,
    String id,
    Map<String, Object?> patch,
  ) async {
    mergeCalls++;
    _maybeFail();
    store['$path/$id'] = {...?store['$path/$id'], ...deepCopyMap(patch)};
  }

  @override
  Future<void> deleteRecord(String path, String id) async {
    deleteCalls++;
    _maybeFail();
    store.remove('$path/$id');
  }
}

class _FakeSequences extends Fake implements SequenceService {}

class _FakeExpenseUid extends Fake implements ExpenseUidService {}

void main() {
  late Database db;
  late OfflineStorage storage;
  late WorkspaceScope scope;
  late _Remote remote;
  late SyncEngine engine;

  Future<void> openWorkspace(WorkspaceScope s) => storage.workspaces.open(
    s,
    ownerPhone: '9800000000',
    access: const WorkspaceAccess(
      userType: UserTypes.organization,
      roles: ['admin'],
      allVehicles: true,
    ),
  );

  setUp(() async {
    db = await newDatabaseFactoryMemory().openDatabase(
      'stage4_${DateTime.now().microsecondsSinceEpoch}.db',
    );
    storage = OfflineStorage.forDatabase(db);
    scope = const WorkspaceScope(
      environment: 'dev',
      ownerUserId: 'user-1',
      authUid: 'auth-1',
    );
    await openWorkspace(scope);
    remote = _Remote();
    engine = SyncEngine(
      storage: storage,
      remote: remote,
      sequences: _FakeSequences(),
      expenseUid: _FakeExpenseUid(),
    );
    await engine.start(scope);
  });

  tearDown(() async {
    await engine.dispose();
    await db.close();
  });

  Future<void> saveCustomer(
    String id, {
    String name = 'Ram',
    bool isNew = true,
    String? baseUpdatedAt,
    String updatedAt = '2026-12-01T00:00:00.000Z',
  }) => storage.localRecords.saveRecord(
    scope,
    entityType: SyncEntity.customer,
    recordId: id,
    data: {'id': id, 'uId': 'C-$id', 'name': name, 'updatedAt': updatedAt},
    isNew: isNew,
    baseUpdatedAt: baseUpdatedAt,
  );

  Future<void> saveActivity(String id, String customerId) =>
      storage.localRecords.saveRecord(
        scope,
        entityType: SyncEntity.activity,
        recordId: id,
        data: {
          'id': id,
          'uId': 'A-$id',
          'customerId': customerId,
          'updatedAt': '2026-12-01T00:00:00.000Z',
        },
        isNew: true,
      );

  Future<SyncQueueEntry?> entry(String type, String id) =>
      storage.queue.get(scope.workspaceId, type, id);

  group('error classification', () {
    test('permission denied is permanent', () {
      final f = SyncErrorClassifier.classify(
        FirebaseException(plugin: 'db', code: 'permission-denied'),
      );
      expect(f.category, SyncErrorCategory.permission);
      expect(f.retryable, isFalse);
    });

    test('timeout and unavailable are transient', () {
      expect(
        SyncErrorClassifier.classify(TimeoutException('x')).retryable,
        isTrue,
      );
      final f = SyncErrorClassifier.classify(
        FirebaseException(plugin: 'db', code: 'unavailable'),
      );
      expect(f.category, SyncErrorCategory.network);
      expect(f.retryable, isTrue);
    });

    test('expired sign-in pauses the run', () {
      final f = SyncErrorClassifier.classify(
        FirebaseException(plugin: 'auth', code: 'user-token-expired'),
      );
      expect(f.category, SyncErrorCategory.unauthenticated);
      expect(f.pausesRun, isTrue);
    });
  });

  group('queue lifecycle', () {
    test('create syncs, removes the local record and keeps the id', () async {
      await saveCustomer('c1');
      await engine.syncNow();

      expect(remote.store['customers/c1']!['id'], 'c1');
      expect(await entry(SyncEntity.customer, 'c1'), isNull);
      expect(
        await storage.localRecords.getRecord(scope, SyncEntity.customer, 'c1'),
        isNull,
      );
    });

    test('new queue entries carry a stable opId', () async {
      await saveCustomer('c1');
      final first = (await entry(SyncEntity.customer, 'c1'))!.opId;
      expect(first, isNotNull);
      await saveCustomer('c1', name: 'Ram 2');
      expect((await entry(SyncEntity.customer, 'c1'))!.opId, first);
    });

    test('a live claim is refused, a stale one is reclaimed', () async {
      await saveCustomer('c1');
      final ws = scope.workspaceId;
      expect(
        await storage.queue.markSyncing(
          ws,
          SyncEntity.customer,
          'c1',
          lease: const Duration(minutes: 3),
        ),
        isTrue,
      );
      expect(
        await storage.queue.markSyncing(
          ws,
          SyncEntity.customer,
          'c1',
          lease: const Duration(minutes: 3),
        ),
        isFalse,
      );
      expect(
        await storage.queue.resetStaleSyncing(
          ws,
          lease: const Duration(minutes: 3),
        ),
        0,
      );
      expect(
        await storage.queue.resetStaleSyncing(
          ws,
          lease: const Duration(minutes: 3),
          now: DateTime.now().add(const Duration(minutes: 4)),
        ),
        1,
      );
      expect(
        (await entry(SyncEntity.customer, 'c1'))!.status,
        QueueStatus.pending,
      );
    });

    test('a conflicted entry can not be reopened by a stale writer', () async {
      await saveCustomer('c1');
      await storage.localRecords.raiseConflict(
        scope,
        entityType: SyncEntity.customer,
        recordId: 'c1',
        conflictType: ConflictType.dataConflict,
      );
      final ws = scope.workspaceId;
      expect(
        await storage.queue.markSyncing(ws, SyncEntity.customer, 'c1'),
        isFalse,
      );
      await storage.queue.markFailed(
        ws,
        SyncEntity.customer,
        'c1',
        category: SyncErrorCategory.network,
        message: 'late',
      );
      expect(
        (await entry(SyncEntity.customer, 'c1'))!.status,
        QueueStatus.conflict,
      );
    });

    test(
      'an entry left syncing by a dead worker is recovered by the next run',
      () async {
        await saveCustomer('c1');
        final short = SyncEngine(
          storage: storage,
          remote: remote,
          sequences: _FakeSequences(),
          expenseUid: _FakeExpenseUid(),
          staleLease: Duration.zero,
        );
        await short.start(scope);
        await storage.queue.markSyncing(
          scope.workspaceId,
          SyncEntity.customer,
          'c1',
        );
        await short.syncNow();
        expect(remote.store.containsKey('customers/c1'), isTrue);
        await short.dispose();
      },
    );
  });

  group('retry and recovery', () {
    test('a timeout backs off and keeps the entry pending', () async {
      await saveCustomer('c1');
      remote.failNextWrite = TimeoutException('slow');
      await engine.syncNow();

      final e = (await entry(SyncEntity.customer, 'c1'))!;
      expect(e.status, QueueStatus.pending);
      expect(e.attemptCount, 1);
      expect(e.lastErrorCategory, SyncErrorCategory.network);
      expect(e.nextAttemptAt, isNotNull);

      // Automatic run respects the backoff; manual ignores it.
      await engine.syncNow();
      expect(remote.createCalls, 1);
      await engine.syncNow(isManual: true);
      expect(remote.store.containsKey('customers/c1'), isTrue);
    });

    test(
      'permission denied fails once and is not retried automatically',
      () async {
        await saveCustomer('c1');
        remote.failNextWrite = FirebaseException(
          plugin: 'db',
          code: 'permission-denied',
        );
        await engine.syncNow();

        final e = (await entry(SyncEntity.customer, 'c1'))!;
        expect(e.status, QueueStatus.failed);
        expect(e.lastErrorCategory, SyncErrorCategory.permission);

        await engine.syncNow();
        expect(remote.createCalls, 1);

        // Manual retry runs it again.
        await storage.queue.retryFailed(scope.workspaceId);
        await engine.syncNow(isManual: true);
        expect(remote.store.containsKey('customers/c1'), isTrue);
      },
    );

    test('retries stop at the limit and keep the real category', () async {
      final limited = SyncEngine(
        storage: storage,
        remote: remote,
        sequences: _FakeSequences(),
        expenseUid: _FakeExpenseUid(),
        maxAttempts: 2,
      );
      await limited.start(scope);
      await saveCustomer('c1');

      remote.failNextWrite = TimeoutException('1');
      await limited.syncNow(isManual: true);
      remote.failNextWrite = TimeoutException('2');
      await limited.syncNow(isManual: true);

      final e = (await entry(SyncEntity.customer, 'c1'))!;
      expect(e.status, QueueStatus.failed);
      expect(e.lastErrorCategory, SyncErrorCategory.network);
      await limited.dispose();
    });

    test('an expired sign-in pauses without spending attempts', () async {
      await saveCustomer('c1');
      remote.failNextWrite = FirebaseException(
        plugin: 'auth',
        code: 'user-token-expired',
      );
      await engine.syncNow();

      final e = (await entry(SyncEntity.customer, 'c1'))!;
      expect(e.status, QueueStatus.pending);
      expect(e.attemptCount, 0);
      expect(e.lastErrorCategory, SyncErrorCategory.unauthenticated);
    });

    test('offline: nothing is written and nothing is lost', () async {
      await saveCustomer('c1');
      remote.connected = false;
      await engine.syncNow();
      expect(remote.createCalls, 0);
      expect(
        (await entry(SyncEntity.customer, 'c1'))!.status,
        QueueStatus.pending,
      );
    });
  });

  group('idempotency', () {
    test(
      'write succeeded but acknowledgement lost: retry does not conflict',
      () async {
        await saveCustomer('c1');
        remote.loseNextCreateAck = true;
        await engine.syncNow();

        expect(remote.store.containsKey('customers/c1'), isTrue);
        expect(
          (await entry(SyncEntity.customer, 'c1'))!.status,
          QueueStatus.pending,
        );

        await engine.syncNow(isManual: true);

        expect(await entry(SyncEntity.customer, 'c1'), isNull);
        expect(await storage.conflicts.listOpen(scope.workspaceId), isEmpty);
        expect(remote.store.length, 1);
      },
    );

    test(
      'lost acknowledgement then a local edit: server gets the edit',
      () async {
        await saveCustomer('c1');
        remote.loseNextCreateAck = true;
        await engine.syncNow();

        await saveCustomer('c1', name: 'Ram Edited');
        await engine.syncNow(isManual: true);

        expect(remote.store['customers/c1']!['name'], 'Ram Edited');
        expect(await storage.conflicts.listOpen(scope.workspaceId), isEmpty);
      },
    );

    test('a different server record on the same id conflicts', () async {
      remote.store['customers/c1'] = {'id': 'c1', 'name': 'Someone Else'};
      await saveCustomer('c1');
      await engine.syncNow();

      final open = await storage.conflicts.listOpen(scope.workspaceId);
      expect(open.single.conflictType, ConflictType.idConflict);
      expect(open.single.remoteData!['name'], 'Someone Else');
      expect(remote.store['customers/c1']!['name'], 'Someone Else');
    });

    test('repeating a delete is safe', () async {
      remote.store['customers/c1'] = {'id': 'c1', 'name': 'Ram'};
      await saveCustomer('c1', isNew: false, baseUpdatedAt: 'x');
      await storage.localRecords.markDeleted(
        scope,
        entityType: SyncEntity.customer,
        recordId: 'c1',
      );
      remote.store['customers/c1']!['updatedAt'] = 'x';
      await engine.syncNow();
      await engine.syncNow(isManual: true);
      expect(remote.store.containsKey('customers/c1'), isFalse);
      expect(await entry(SyncEntity.customer, 'c1'), isNull);
    });
  });

  group('dependencies', () {
    test(
      'child waits for a failed parent, then syncs after parent retry',
      () async {
        await saveCustomer('c1');
        await saveActivity('a1', 'c1');
        remote.failNextWrite = FirebaseException(
          plugin: 'db',
          code: 'permission-denied',
        );
        await engine.syncNow();

        expect(
          (await entry(SyncEntity.customer, 'c1'))!.status,
          QueueStatus.failed,
        );
        final child = (await entry(SyncEntity.activity, 'a1'))!;
        expect(child.status, QueueStatus.blocked);
        expect(child.blockedBy, 'customer/c1');
        expect(child.attemptCount, 0);
        expect(remote.store.containsKey('activities/a1'), isFalse);

        await storage.queue.retryFailed(scope.workspaceId);
        await engine.syncNow(isManual: true);
        expect(remote.store.containsKey('customers/c1'), isTrue);
        expect(remote.store.containsKey('activities/a1'), isTrue);
      },
    );

    test('parent syncs before child in one run', () async {
      await saveActivity('a1', 'c1');
      await saveCustomer('c1');
      await engine.syncNow();
      expect(remote.store.containsKey('customers/c1'), isTrue);
      expect(remote.store.containsKey('activities/a1'), isTrue);
    });

    test('an unrelated entry is not held back by a blocked one', () async {
      await saveCustomer('c1');
      await saveActivity('a1', 'c1');
      await saveCustomer('c2');
      remote.failNextWrite = FirebaseException(
        plugin: 'db',
        code: 'permission-denied',
      );
      await engine.syncNow();
      expect(remote.store.containsKey('customers/c2'), isTrue);
    });
  });

  group('conflicts', () {
    test('update vs update raises a conflict, keeps both', () async {
      await saveCustomer(
        'c1',
        isNew: false,
        name: 'Local',
        baseUpdatedAt: '2026-12-01T00:00:00.000Z',
      );
      remote.store['customers/c1'] = {
        'id': 'c1',
        'name': 'Remote',
        'updatedAt': '2026-12-02T00:00:00.000Z',
      };
      await engine.syncNow();

      final open = await storage.conflicts.listOpen(scope.workspaceId);
      expect(open.single.conflictType, ConflictType.dataConflict);
      expect(open.single.remoteData!['name'], 'Remote');
      expect(remote.store['customers/c1']!['name'], 'Remote');
      final local = await storage.localRecords.getRecord(
        scope,
        SyncEntity.customer,
        'c1',
      );
      expect(local!.data['name'], 'Local');
      expect(
        (await entry(SyncEntity.customer, 'c1'))!.status,
        QueueStatus.conflict,
      );
    });

    test('keep local retries on top of the seen server state', () async {
      await saveCustomer(
        'c1',
        isNew: false,
        name: 'Local',
        baseUpdatedAt: '2026-12-01T00:00:00.000Z',
        updatedAt: '2026-12-03T00:00:00.000Z',
      );
      remote.store['customers/c1'] = {
        'id': 'c1',
        'name': 'Remote',
        'updatedAt': '2026-12-02T00:00:00.000Z',
      };
      await engine.syncNow();
      final conflict = (await storage.conflicts.listOpen(
        scope.workspaceId,
      )).single;

      await storage.localRecords.resolveConflict(
        scope,
        conflictId: conflict.conflictId,
        resolution: ConflictResolution.keepLocal,
      );
      await engine.syncNow(isManual: true);

      expect(remote.store['customers/c1']!['name'], 'Local');
      expect(await storage.conflicts.listOpen(scope.workspaceId), isEmpty);
    });

    test(
      'keep server discards the local copy only on explicit choice',
      () async {
        await saveCustomer(
          'c1',
          isNew: false,
          name: 'Local',
          baseUpdatedAt: '2026-12-01T00:00:00.000Z',
        );
        remote.store['customers/c1'] = {
          'id': 'c1',
          'name': 'Remote',
          'updatedAt': '2026-12-02T00:00:00.000Z',
        };
        await engine.syncNow();
        final conflict = (await storage.conflicts.listOpen(
          scope.workspaceId,
        )).single;
        await storage.localRecords.resolveConflict(
          scope,
          conflictId: conflict.conflictId,
          resolution: ConflictResolution.keepServer,
        );

        expect(
          await storage.localRecords.getRecord(
            scope,
            SyncEntity.customer,
            'c1',
          ),
          isNull,
        );
        expect(await entry(SyncEntity.customer, 'c1'), isNull);
        expect(remote.store['customers/c1']!['name'], 'Remote');
      },
    );

    test('delete vs update: the changed server copy is not deleted', () async {
      remote.store['customers/c1'] = {
        'id': 'c1',
        'name': 'Remote',
        'updatedAt': '2026-12-02T00:00:00.000Z',
      };
      await saveCustomer(
        'c1',
        isNew: false,
        baseUpdatedAt: '2026-12-01T00:00:00.000Z',
      );
      await storage.localRecords.markDeleted(
        scope,
        entityType: SyncEntity.customer,
        recordId: 'c1',
      );
      await engine.syncNow();

      expect(remote.deleteCalls, 0);
      expect(remote.store.containsKey('customers/c1'), isTrue);
      final open = await storage.conflicts.listOpen(scope.workspaceId);
      expect(open.single.conflictType, ConflictType.deleteVsUpdate);
    });

    test('update vs delete: record is re-created only on keep local', () async {
      await saveCustomer(
        'c1',
        isNew: false,
        name: 'Local',
        baseUpdatedAt: '2026-12-01T00:00:00.000Z',
      );
      await engine.syncNow();
      final conflict = (await storage.conflicts.listOpen(
        scope.workspaceId,
      )).single;
      expect(conflict.conflictType, ConflictType.updateVsDelete);
      expect(remote.store, isEmpty);

      await storage.localRecords.resolveConflict(
        scope,
        conflictId: conflict.conflictId,
        resolution: ConflictResolution.keepLocal,
      );
      await engine.syncNow(isManual: true);
      expect(remote.store['customers/c1']!['name'], 'Local');
    });

    test('conflict persists across a restart of the engine', () async {
      remote.store['customers/c1'] = {'id': 'c1', 'name': 'Other'};
      await saveCustomer('c1');
      await engine.syncNow();

      await engine.dispose();
      engine = SyncEngine(
        storage: storage,
        remote: remote,
        sequences: _FakeSequences(),
        expenseUid: _FakeExpenseUid(),
      );
      await engine.start(scope);
      await engine.syncNow(isManual: true);

      expect(await storage.conflicts.listOpen(scope.workspaceId), hasLength(1));
      expect(
        (await entry(SyncEntity.customer, 'c1'))!.status,
        QueueStatus.conflict,
      );
    });
  });

  group('tombstones and workspace isolation', () {
    test('a failed delete keeps the tombstone and its queue entry', () async {
      remote.store['customers/c1'] = {'id': 'c1', 'name': 'Ram'};
      await saveCustomer('c1', isNew: false, baseUpdatedAt: 'x');
      await storage.localRecords.markDeleted(
        scope,
        entityType: SyncEntity.customer,
        recordId: 'c1',
      );
      remote.failNextWrite = TimeoutException('x');
      await engine.syncNow();

      final tomb = await storage.localRecords.getRecord(
        scope,
        SyncEntity.customer,
        'c1',
      );
      expect(tomb!.isDeleted, isTrue);
      expect(
        (await entry(SyncEntity.customer, 'c1'))!.operation,
        SyncOperation.delete,
      );
    });

    test('after an account switch other workspaces are untouched', () async {
      await saveCustomer('c1');
      await storage.localRecords.deleteLocalOnly(
        scope,
        entityType: SyncEntity.customer,
        recordId: 'c1',
      );
      const other = WorkspaceScope(
        environment: 'dev',
        ownerUserId: 'user-2',
        authUid: 'auth-2',
      );
      await storage.workspaces.open(
        other,
        ownerPhone: '9811111111',
        access: const WorkspaceAccess(
          userType: UserTypes.organization,
          roles: ['admin'],
          allVehicles: true,
        ),
      );
      await storage.localRecords.saveRecord(
        other,
        entityType: SyncEntity.customer,
        recordId: 'x1',
        data: {'id': 'x1', 'uId': 'C-x1', 'name': 'Other owner'},
        isNew: true,
      );

      // The engine still serves user-1's scope: it must not run user-2's
      // entries, and must not run at all once the open workspace changed.
      await engine.syncNow(isManual: true);

      expect(remote.createCalls, 0);
      expect(remote.store, isEmpty);
    });

    test('a queue entry is never visible from another workspace', () async {
      await saveCustomer('c1');
      expect(
        await storage.queue.get('dev|user-2', SyncEntity.customer, 'c1'),
        isNull,
      );
    });
  });

  group('shutdown during an active sync', () {
    Future<Completer<void>> holdCreate() async {
      final gate = Completer<void>();
      remote.createGate = gate;
      remote.createEntered = Completer<void>();
      return gate;
    }

    test(
      'dispose while a write is in flight is safe once it completes',
      () async {
        await saveCustomer('c1');
        final gate = await holdCreate();

        final run = engine.syncNow(isManual: true);
        await remote.createEntered!.future;

        final disposing = engine.dispose();
        Timer(const Duration(milliseconds: 20), gate.complete);
        await disposing;
        await run; // must not throw "ValueNotifier used after being disposed"

        expect(remote.store.containsKey('customers/c1'), isTrue);
        final left = await entry(SyncEntity.customer, 'c1');
        expect(left?.status, isNot(QueueStatus.syncing));
      },
    );

    test(
      'a write that outlives the grace period leaves the entry pending',
      () async {
        await engine.dispose();
        engine = SyncEngine(
          storage: storage,
          remote: remote,
          sequences: _FakeSequences(),
          expenseUid: _FakeExpenseUid(),
          shutdownGrace: const Duration(milliseconds: 30),
        );
        await engine.start(scope);
        await saveCustomer('c1');
        final gate = await holdCreate();

        final run = engine.syncNow(isManual: true);
        await remote.createEntered!.future;
        expect(
          (await entry(SyncEntity.customer, 'c1'))!.status,
          QueueStatus.syncing,
        );

        await engine.stop();
        expect(
          (await entry(SyncEntity.customer, 'c1'))!.status,
          QueueStatus.pending,
        );

        await engine.dispose();
        gate.complete();
        await run; // late completion after dispose must not touch notifiers
        final left = await entry(SyncEntity.customer, 'c1');
        expect(left?.status, isNot(QueueStatus.syncing));
      },
    );

    test('stop and dispose can be repeated', () async {
      await engine.stop();
      await engine.stop();
      await engine.dispose();
      await engine.dispose();
      await engine.stop();
      await engine.syncNow(); // no-op after dispose
    });

    test('a stopped engine does not sync until it is started again', () async {
      await saveCustomer('c1');
      await engine.stop();
      await engine.syncNow(isManual: true);
      expect(remote.createCalls, 0);

      await engine.start(scope);
      await engine.syncNow(isManual: true);
      expect(remote.store.containsKey('customers/c1'), isTrue);
    });
  });

  group('create id collision conflict', () {
    test('persists exactly one conflict with both versions', () async {
      remote.store['customers/c1'] = {
        'id': 'c1',
        'name': 'Someone Else',
        'updatedAt': '2026-12-02T00:00:00.000Z',
      };
      await saveCustomer('c1', name: 'Mine');

      await engine.syncNow();
      await engine.syncNow(isManual: true);
      await engine.syncNow(isManual: true);

      final all = await storage.conflicts.listOpen(scope.workspaceId);
      expect(all, hasLength(1));
      final conflict = all.single;
      expect(conflict.conflictType, ConflictType.idConflict);
      expect(conflict.workspaceId, scope.workspaceId);
      expect(conflict.entityType, SyncEntity.customer);
      expect(conflict.recordId, 'c1');
      expect(conflict.localData!['name'], 'Mine');
      expect(conflict.remoteData!['name'], 'Someone Else');

      // Neither side was overwritten, and queue state matches the conflict.
      expect(remote.store['customers/c1']!['name'], 'Someone Else');
      final local = await storage.localRecords.getRecord(
        scope,
        SyncEntity.customer,
        'c1',
      );
      expect(local!.data['name'], 'Mine');
      expect(
        (await entry(SyncEntity.customer, 'c1'))!.status,
        QueueStatus.conflict,
      );
      expect(remote.mergeCalls, 0);
    });

    test(
      'raising the same conflict again updates it, never duplicates',
      () async {
        await saveCustomer('c1');
        for (var i = 0; i < 3; i++) {
          await storage.localRecords.raiseConflict(
            scope,
            entityType: SyncEntity.customer,
            recordId: 'c1',
            conflictType: ConflictType.idConflict,
            remoteData: {'id': 'c1', 'name': 'Remote $i'},
          );
        }
        final all = await storage.conflicts.listOpen(scope.workspaceId);
        expect(all, hasLength(1));
        expect(all.single.remoteData!['name'], 'Remote 2');
      },
    );

    test('keep server after an id collision keeps the local copy', () async {
      remote.store['customers/c1'] = {'id': 'c1', 'name': 'Someone Else'};
      await saveCustomer('c1', name: 'Mine');
      await engine.syncNow();
      final conflict = (await storage.conflicts.listOpen(
        scope.workspaceId,
      )).single;

      await storage.localRecords.resolveConflict(
        scope,
        conflictId: conflict.conflictId,
        resolution: ConflictResolution.keepServer,
      );

      final resolved = await storage.conflicts.get(
        scope.workspaceId,
        conflict.conflictId,
      );
      expect(resolved!.localData!['name'], 'Mine');
      expect(remote.store['customers/c1']!['name'], 'Someone Else');
    });

    test('conflicts are scoped to their workspace', () async {
      remote.store['customers/c1'] = {'id': 'c1', 'name': 'Someone Else'};
      await saveCustomer('c1');
      await engine.syncNow();
      expect(await storage.conflicts.listOpen('dev|user-2'), isEmpty);
    });
  });

  group('migration safety', () {
    test(
      'entries written before Stage 4 (no opId) still load and sync',
      () async {
        final legacy = SyncQueueEntry.fromMap({
          'workspaceId': scope.workspaceId,
          'entityType': SyncEntity.customer,
          'recordId': 'c1',
          'operation': SyncOperation.create,
          'status': QueueStatus.pending,
          'attemptCount': 0,
          'createdAt': '2026-11-01T00:00:00.000Z',
        });
        expect(legacy.opId, isNull);
        expect(legacy.blockedBy, isNull);
        expect(legacy.sentPayloads, isNull);

        await saveCustomer('c1');
        await stringMapStoreFactory
            .store('ops_sync_queue')
            .record('${scope.workspaceId}|customer|c1')
            .put(db, legacy.toMap());
        await engine.syncNow();
        expect(remote.store.containsKey('customers/c1'), isTrue);
      },
    );

    test('queue entry round-trips the new fields', () {
      final e = SyncQueueEntry(
        workspaceId: 'dev|user-1',
        entityType: 't',
        recordId: 'r',
        operation: SyncOperation.create,
        status: QueueStatus.blocked,
        attemptCount: 0,
        createdAt: DateTime.utc(2026),
        opId: 'op-1',
        blockedBy: 'customer/c1',
      );
      final back = SyncQueueEntry.fromMap(e.toMap());
      expect(back.opId, 'op-1');
      expect(back.blockedBy, 'customer/c1');
    });
  });
}
