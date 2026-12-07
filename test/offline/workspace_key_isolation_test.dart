import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/offline/data/local_record_dao.dart';
import 'package:krishi_karobar/offline/data/reference_snapshot_dao.dart';
import 'package:krishi_karobar/offline/data/sync_conflict_dao.dart';
import 'package:krishi_karobar/offline/data/sync_queue_dao.dart';
import 'package:krishi_karobar/offline/offline_constants.dart';
import 'package:krishi_karobar/offline/offline_exceptions.dart';
import 'package:krishi_karobar/offline/offline_models.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_memory.dart';

const _a = 'dev|user-a';
const _b = 'dev|user-b';

LocalRecord _record(String workspace, String id, {String name = 'x'}) {
  final now = DateTime.utc(2026, 12, 1);
  return LocalRecord(
    workspaceId: workspace,
    entityType: SyncEntity.customer,
    recordId: id,
    data: {'id': id, 'name': name},
    isNew: true,
    revision: 1,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  late Database db;
  late LocalRecordDao records;
  late SyncQueueDao queue;
  late SyncConflictDao conflicts;
  late ReferenceSnapshotDao snapshots;

  setUp(() async {
    db = await newDatabaseFactoryMemory().openDatabase('isolation.db');
    records = LocalRecordDao(db);
    queue = SyncQueueDao(db);
    conflicts = SyncConflictDao(db);
    snapshots = ReferenceSnapshotDao(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('the same record id in two workspaces is two rows', () async {
    await records.put(_record(_a, 'c1', name: 'from A'));
    await records.put(_record(_b, 'c1', name: 'from B'));

    expect(
      (await records.get(_a, SyncEntity.customer, 'c1'))!.data['name'],
      'from A',
    );
    expect(
      (await records.get(_b, SyncEntity.customer, 'c1'))!.data['name'],
      'from B',
    );
    expect(await records.count(_a), 1);
    expect(await records.count(_b), 1);
  });

  test('deleting in one workspace never touches the other', () async {
    await records.put(_record(_a, 'c1'));
    await records.put(_record(_b, 'c1'));

    await records.delete(_a, SyncEntity.customer, 'c1');

    expect(await records.get(_a, SyncEntity.customer, 'c1'), isNull);
    expect(await records.get(_b, SyncEntity.customer, 'c1'), isNotNull);
  });

  test('list and deleteWorkspace stay inside their workspace', () async {
    await records.put(_record(_a, 'c1'));
    await records.put(_record(_b, 'c1'));
    await records.put(_record(_b, 'c2'));

    expect((await records.list(_a)).map((r) => r.recordId), ['c1']);
    expect(await records.deleteWorkspace(_b), 2);
    expect(await records.count(_a), 1);
  });

  test('queue entries with one record id do not collide', () async {
    await queue.upsertForSave(
      workspaceId: _a,
      entityType: SyncEntity.customer,
      recordId: 'c1',
      isNew: true,
    );
    await queue.upsertForSave(
      workspaceId: _b,
      entityType: SyncEntity.customer,
      recordId: 'c1',
      isNew: false,
    );

    expect(
      (await queue.get(_a, SyncEntity.customer, 'c1'))!.operation,
      SyncOperation.create,
    );
    expect(
      (await queue.get(_b, SyncEntity.customer, 'c1'))!.operation,
      SyncOperation.update,
    );

    await queue.remove(_a, SyncEntity.customer, 'c1');
    expect(await queue.get(_a, SyncEntity.customer, 'c1'), isNull);
    expect(await queue.get(_b, SyncEntity.customer, 'c1'), isNotNull);
  });

  test('a queue entry id carries its workspace', () async {
    final entry = await queue.upsertForSave(
      workspaceId: _a,
      entityType: SyncEntity.customer,
      recordId: 'c1',
      isNew: true,
    );
    expect(entry.queueId, 'dev|user-a|customer|c1');
  });

  test(
    'reference snapshots of two workspaces do not overwrite each other',
    () async {
      await snapshots.put(
        workspaceId: _a,
        type: 'customers',
        recordId: 'c1',
        data: {'id': 'c1', 'name': 'A'},
      );
      await snapshots.put(
        workspaceId: _b,
        type: 'customers',
        recordId: 'c1',
        data: {'id': 'c1', 'name': 'B'},
      );

      expect((await snapshots.get(_a, 'customer', 'c1'))!['name'], 'A');
      expect((await snapshots.get(_b, 'customer', 'c1'))!['name'], 'B');

      await snapshots.delete(_a, 'customer', 'c1');
      expect(await snapshots.get(_a, 'customer', 'c1'), isNull);
      expect(await snapshots.get(_b, 'customer', 'c1'), isNotNull);
    },
  );

  test('a snapshot write with a malformed workspace id is refused', () async {
    for (final bad in ['', 'dev', 'dev|u|v', 'dev| ']) {
      await expectLater(
        snapshots.put(
          workspaceId: bad,
          type: 'customers',
          recordId: 'c1',
          data: {'id': 'c1'},
        ),
        throwsA(isA<OfflineScopeException>()),
        reason: 'workspace "$bad"',
      );
    }
    expect(await snapshots.count(_a), 0);
  });

  test(
    'conflicts are keyed per workspace and resolve only in their own',
    () async {
      final ca = await conflicts.open(
        workspaceId: _a,
        entityType: SyncEntity.customer,
        recordId: 'c1',
        conflictType: ConflictType.idConflict,
      );
      final cb = await conflicts.open(
        workspaceId: _b,
        entityType: SyncEntity.customer,
        recordId: 'c1',
        conflictType: ConflictType.idConflict,
      );

      expect(await conflicts.countOpen(_a), 1);
      expect(await conflicts.countOpen(_b), 1);

      // B cannot resolve or read A's conflict by its bare id.
      expect(await conflicts.get(_b, ca.conflictId), isNull);
      await conflicts.resolve(
        _b,
        ca.conflictId,
        resolution: ConflictResolution.keepLocal,
      );
      expect(await conflicts.countOpen(_a), 1);

      await conflicts.resolve(
        _a,
        ca.conflictId,
        resolution: ConflictResolution.keepLocal,
      );
      expect(await conflicts.countOpen(_a), 0);
      expect(await conflicts.countOpen(_b), 1);
      expect(await conflicts.get(_b, cb.conflictId), isNotNull);
    },
  );

  test('raw store keys are workspace scoped', () async {
    await records.put(_record(_a, 'c1'));
    final store = stringMapStoreFactory.store(OfflineStores.opsRecords);
    final keys = await store.findKeys(db);
    expect(keys, ['dev|user-a|customer|c1']);
  });
}
