import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/models/user_types.dart';
import 'package:krishi_karobar/offline/core/workspace_access.dart';
import 'package:krishi_karobar/offline/core/workspace_scope.dart';
import 'package:krishi_karobar/offline/offline_constants.dart';
import 'package:krishi_karobar/offline/offline_models.dart';
import 'package:krishi_karobar/offline/offline_storage.dart';
import 'package:krishi_karobar/offline/sync/sync_engine.dart';
import 'package:krishi_karobar/offline/sync/sync_remote_gateway.dart';
import 'package:krishi_karobar/offline/uid/expense_uid_service.dart';
import 'package:krishi_karobar/services/sequences_service.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_memory.dart';

/// An in-memory Firebase: `data[path][id]`.
class _MemoryGateway extends Fake implements SyncRemoteGateway {
  bool connected = false;
  final Map<String, Map<String, Map<String, Object?>>> data = {};
  final List<String> deleteCalls = [];

  /// When set, `deleteRecord` throws it (and does not delete).
  Object? deleteFailure;

  void seed(String path, String id, Map<String, Object?> value) {
    (data[path] ??= {})[id] = value;
  }

  bool has(String path, String id) => data[path]?.containsKey(id) ?? false;

  @override
  Stream<bool> connectionChanges() => const Stream<bool>.empty();

  @override
  Future<bool> isConnected() async => connected;

  @override
  Future<Map<String, Object?>?> readRecord(String path, String id) async =>
      data[path]?[id];

  @override
  Future<void> deleteRecord(String path, String id) async {
    deleteCalls.add('$path/$id');
    final failure = deleteFailure;
    if (failure != null) throw failure;
    data[path]?.remove(id); // removing an absent record succeeds
  }
}

class _FakeSequences extends Fake implements SequenceService {}

class _FakeExpenseUid extends Fake implements ExpenseUidService {}

const _customer = SyncEntity.customer;

void main() {
  late Database db;
  late OfflineStorage storage;
  late WorkspaceScope scope;
  late _MemoryGateway gateway;
  late SyncEngine engine;

  SyncEngine newEngine() => SyncEngine(
    storage: storage,
    remote: gateway,
    sequences: _FakeSequences(),
    expenseUid: _FakeExpenseUid(),
  );

  Future<void> runSync() => engine.syncNow(isManual: true);

  Future<void> saveCustomer(String id, {bool isNew = true}) {
    return storage.localRecords.saveRecord(
      scope,
      entityType: _customer,
      recordId: id,
      data: {
        'id': id,
        'uId': 'C-$id',
        'name': 'Ram',
        'updatedAt': '2026-11-30T00:00:00.000Z',
      },
      isNew: isNew,
    );
  }

  /// A create the engine tried and that failed (e.g. the connection dropped
  /// after the write): the entry is pending again but is no longer "never
  /// sent", because the write may have reached Firebase.
  Future<void> markCreateAttempted(String id) {
    return storage.queue.markRetryLater(
      scope.workspaceId,
      _customer,
      id,
      category: SyncErrorCategory.network,
      message: 'connection lost',
      retryAfter: Duration.zero,
    );
  }

  /// A customer that already synced: only a server snapshot, no local record.
  Future<void> putSyncedCustomer(String id) async {
    gateway.seed('customers', id, {'id': id, 'uId': 'C-$id', 'name': 'Ram'});
    await storage.snapshots.put(
      workspaceId: scope.workspaceId,
      type: _customer,
      recordId: id,
      data: {
        'id': id,
        'uId': 'C-$id',
        'name': 'Ram',
        'updatedAt': '2026-11-30T00:00:00.000Z',
      },
    );
  }

  Future<LocalRecord?> localRecord(String id) =>
      storage.localRecords.dao.get(scope.workspaceId, _customer, id);

  Future<SyncQueueEntry?> queueEntry(String id) =>
      storage.queue.get(scope.workspaceId, _customer, id);

  Future<Map<String, Object?>?> snapshot(String id) =>
      storage.snapshots.get(scope.workspaceId, _customer, id);

  setUp(() async {
    db = await newDatabaseFactoryMemory().openDatabase('delete_sync.db');
    storage = OfflineStorage.forDatabase(db);
    scope = const WorkspaceScope(
      environment: 'dev',
      ownerUserId: 'user-1',
      authUid: 'auth-1',
    );
    await storage.workspaces.open(
      scope,
      ownerPhone: '9800000000',
      access: const WorkspaceAccess(
        userType: UserTypes.organization,
        roles: ['admin'],
        allVehicles: true,
      ),
    );

    gateway = _MemoryGateway();
    engine = newEngine();
    await engine.start(scope);
    gateway.connected = true;
  });

  tearDown(() async {
    await engine.dispose();
    await db.close();
  });

  group('pending CREATE -> DELETE before upload', () {
    test('is removed locally and nothing is sent to Firebase', () async {
      await saveCustomer('c1');

      final outcome = await storage.localRecords.requestDelete(
        scope,
        entityType: _customer,
        recordId: 'c1',
      );
      await runSync();

      expect(outcome, LocalDeleteOutcome.purged);
      expect(await localRecord('c1'), isNull);
      expect(await queueEntry('c1'), isNull);
      expect(gateway.deleteCalls, isEmpty);
      expect(gateway.has('customers', 'c1'), isFalse);
    });

    test(
      'a create that was attempted but is absent remotely sends no delete',
      () async {
        await saveCustomer('c2');
        await markCreateAttempted('c2');

        final outcome = await storage.localRecords.requestDelete(
          scope,
          entityType: _customer,
          recordId: 'c2',
        );
        expect(outcome, LocalDeleteOutcome.tombstoned);

        await runSync();

        expect(gateway.deleteCalls, isEmpty);
        expect(await localRecord('c2'), isNull);
        expect(await queueEntry('c2'), isNull);
      },
    );

    test('a create that did land is removed from Firebase', () async {
      await saveCustomer('c3');
      await markCreateAttempted('c3');
      gateway.seed('customers', 'c3', {'id': 'c3', 'name': 'Ram'});

      await storage.localRecords.requestDelete(
        scope,
        entityType: _customer,
        recordId: 'c3',
      );
      await runSync();

      expect(gateway.deleteCalls, ['customers/c3']);
      expect(gateway.has('customers', 'c3'), isFalse);
      expect(await localRecord('c3'), isNull);
    });
  });

  group('DELETE of a record that already synced', () {
    test(
      'writes a tombstone and a pending delete that survive until acked',
      () async {
        await putSyncedCustomer('c9');

        final outcome = await storage.localRecords.requestDelete(
          scope,
          entityType: _customer,
          recordId: 'c9',
        );

        expect(outcome, LocalDeleteOutcome.tombstoned);
        expect((await localRecord('c9'))!.isDeleted, isTrue);
        final entry = (await queueEntry('c9'))!;
        expect(entry.operation, SyncOperation.delete);
        expect(entry.status, QueueStatus.pending);
        // The snapshot stays until Firebase confirms, so the record is still
        // known to exist remotely.
        expect(await snapshot('c9'), isNotNull);
      },
    );

    test(
      'remote delete success removes tombstone, queue entry and snapshot',
      () async {
        await putSyncedCustomer('c9');
        await storage.localRecords.requestDelete(
          scope,
          entityType: _customer,
          recordId: 'c9',
        );

        await runSync();

        expect(gateway.deleteCalls, ['customers/c9']);
        expect(gateway.has('customers', 'c9'), isFalse);
        expect(await localRecord('c9'), isNull);
        expect(await queueEntry('c9'), isNull);
        expect(await snapshot('c9'), isNull);
      },
    );

    test(
      'tombstone is listed so a cache refresh can keep the record gone',
      () async {
        await putSyncedCustomer('c9');
        await storage.localRecords.requestDelete(
          scope,
          entityType: _customer,
          recordId: 'c9',
        );

        final tombstones = await storage.localRecords.dao.listTombstones(
          scope.workspaceId,
        );

        expect(tombstones.map((t) => t.recordId), contains('c9'));
      },
    );
  });

  group('failure, retry and restart', () {
    test(
      'a network failure keeps the tombstone and retries successfully',
      () async {
        await putSyncedCustomer('c9');
        await storage.localRecords.requestDelete(
          scope,
          entityType: _customer,
          recordId: 'c9',
        );

        gateway.deleteFailure = TimeoutException('offline');
        await runSync();

        expect((await localRecord('c9'))!.isDeleted, isTrue);
        var entry = (await queueEntry('c9'))!;
        expect(entry.operation, SyncOperation.delete);
        expect(entry.status, QueueStatus.pending);
        expect(entry.attemptCount, 1);
        expect(gateway.has('customers', 'c9'), isTrue);

        gateway.deleteFailure = null;
        await runSync();

        expect(gateway.has('customers', 'c9'), isFalse);
        expect(await localRecord('c9'), isNull);
        expect(await queueEntry('c9'), isNull);
        expect(await snapshot('c9'), isNull);
      },
    );

    test(
      'permission denied is a permanent failure and keeps the tombstone',
      () async {
        await putSyncedCustomer('c9');
        await storage.localRecords.requestDelete(
          scope,
          entityType: _customer,
          recordId: 'c9',
        );

        gateway.deleteFailure = FirebaseException(
          plugin: 'firebase_database',
          code: 'permission-denied',
          message: 'Permission denied',
        );
        await runSync();

        final entry = (await queueEntry('c9'))!;
        expect(entry.status, QueueStatus.failed);
        expect(entry.lastErrorCategory, SyncErrorCategory.permission);
        expect((await localRecord('c9'))!.isDeleted, isTrue);
        expect(await snapshot('c9'), isNotNull);
      },
    );

    test('app restart: a new engine finishes a delete left pending', () async {
      await putSyncedCustomer('c9');
      await storage.localRecords.requestDelete(
        scope,
        entityType: _customer,
        recordId: 'c9',
      );

      // "Restart": the engine that queued it is gone; storage is reopened
      // on the same database.
      await engine.dispose();
      storage = OfflineStorage.forDatabase(db);
      engine = newEngine();
      await engine.start(scope);
      gateway.connected = true;

      await runSync();

      expect(gateway.has('customers', 'c9'), isFalse);
      expect(await localRecord('c9'), isNull);
      expect(await queueEntry('c9'), isNull);
    });
  });

  group('idempotency', () {
    test(
      'deleting twice queues one delete and does not bump the tombstone',
      () async {
        await putSyncedCustomer('c9');
        await storage.localRecords.requestDelete(
          scope,
          entityType: _customer,
          recordId: 'c9',
        );
        final first = (await localRecord('c9'))!;

        final second = await storage.localRecords.requestDelete(
          scope,
          entityType: _customer,
          recordId: 'c9',
        );

        expect(second, LocalDeleteOutcome.tombstoned);
        expect((await localRecord('c9'))!.revision, first.revision);
        expect(
          (await storage.queue.list(
            scope.workspaceId,
          )).where((e) => e.recordId == 'c9'),
          hasLength(1),
        );
      },
    );

    test('deleting again after completion sends nothing', () async {
      await putSyncedCustomer('c9');
      await storage.localRecords.requestDelete(
        scope,
        entityType: _customer,
        recordId: 'c9',
      );
      await runSync();
      gateway.deleteCalls.clear();

      final again = await storage.localRecords.requestDelete(
        scope,
        entityType: _customer,
        recordId: 'c9',
      );
      await runSync();

      expect(again, LocalDeleteOutcome.purged);
      expect(gateway.deleteCalls, isEmpty);
    });

    test('completeDelete never removes a record that is not deleted', () async {
      await saveCustomer('c1');

      await storage.localRecords.completeDelete(
        scope,
        entityType: _customer,
        recordId: 'c1',
        referenceType: ReferenceType.customer,
      );

      expect(await localRecord('c1'), isNotNull);
      expect(await queueEntry('c1'), isNotNull);
    });

    test('a remote record that is already gone still completes', () async {
      await putSyncedCustomer('c9');
      await storage.localRecords.requestDelete(
        scope,
        entityType: _customer,
        recordId: 'c9',
      );
      gateway.data['customers']!.remove('c9'); // deleted elsewhere

      await runSync();

      expect(await localRecord('c9'), isNull);
      expect(await queueEntry('c9'), isNull);
    });
  });

  group('workspace isolation', () {
    test(
      'completing a delete leaves another workspace snapshot untouched',
      () async {
        await putSyncedCustomer('c9');
        await storage.snapshots.put(
          workspaceId: 'dev|user-2',
          type: _customer,
          recordId: 'c9',
          data: {'id': 'c9', 'name': 'Other owner'},
        );

        await storage.localRecords.requestDelete(
          scope,
          entityType: _customer,
          recordId: 'c9',
        );
        await runSync();

        expect(await snapshot('c9'), isNull);
        expect(
          await storage.snapshots.get('dev|user-2', _customer, 'c9'),
          isNotNull,
        );
      },
    );
  });
}
