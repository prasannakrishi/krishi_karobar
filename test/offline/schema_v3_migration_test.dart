import 'dart:io';

import 'package:flutter_test/flutter_test.dart' hide Finder;
import 'package:krishi_karobar/offline/core/database_backup.dart';
import 'package:krishi_karobar/offline/core/offline_schema.dart';
import 'package:krishi_karobar/offline/offline_constants.dart';
import 'package:krishi_karobar/offline/offline_exceptions.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_memory.dart';

typedef _Row = Map<String, Object?>;

final _ops = stringMapStoreFactory.store(OfflineStores.opsRecords);
final _queue = stringMapStoreFactory.store(OfflineStores.syncQueue);
final _conflicts = stringMapStoreFactory.store(OfflineStores.syncConflicts);
final _snaps = stringMapStoreFactory.store(OfflineStores.refSnapshot);
final _quarantine = stringMapStoreFactory.store(
  OfflineStores.migrationQuarantine,
);

_Row _record(String ws, String type, String id, {String name = 'n'}) => {
  'workspaceId': ws,
  'entityType': type,
  'recordId': id,
  'data': {'id': id, 'name': name},
  'isNew': true,
  'revision': 1,
  'createdAt': '2026-12-01T00:00:00.000Z',
  'updatedAt': '2026-12-01T00:00:00.000Z',
  'vehicleId': '',
  'customerId': '',
  'recordStatus': '',
  'ownerType': '',
  'deletedAt': null,
  'isDeleted': false,
};

_Row _queueEntry(
  String ws,
  String type,
  String id, {
  String operation = 'create',
  String status = 'pending',
}) => {
  'queueId': '$type|$id',
  'workspaceId': ws,
  'entityType': type,
  'recordId': id,
  'operation': operation,
  'status': status,
  'attemptCount': 0,
  'createdAt': '2026-12-01T00:00:00.000Z',
  'uidClaimed': false,
};

_Row _conflict(
  String ws,
  String id,
  String type,
  String recordId, {
  String status = 'open',
}) => {
  'conflictId': id,
  'workspaceId': ws,
  'entityType': type,
  'recordId': recordId,
  'conflictType': 'id_conflict',
  'status': status,
  'detectedAt': '2026-12-01T00:00:00.000Z',
};

_Row _snapshot(String ws, String type, String id) => {
  'workspaceId': ws,
  'type': type,
  'recordId': id,
  'data': {'id': id},
  'loadedAt': '2026-12-01T00:00:00.000Z',
};

void main() {
  late DatabaseFactory factory;
  var counter = 0;
  late String name;

  setUp(() {
    factory = newDatabaseFactoryMemory();
    name = 'v3_${counter++}.db';
  });

  tearDown(() {
    OfflineSchema.beforeCommitHook = null;
    OfflineSchema.lastReport = null;
  });

  /// Creates a database as the v2 app left it.
  Future<void> seedV2(Future<void> Function(Database db) fill) async {
    final db = await factory.openDatabase(name, version: 2);
    await fill(db);
    await db.close();
  }

  Future<Database> openV3({int version = OfflineSchema.version}) {
    return factory.openDatabase(
      name,
      version: version,
      onVersionChanged: (db, oldVersion, newVersion) =>
          OfflineSchema.migrate(db, oldVersion, newVersion, environment: 'dev'),
    );
  }

  Future<Map<String, int>> counts(Database db) async => {
    'ops': await _ops.count(db),
    'queue': await _queue.count(db),
    'conflicts': await _conflicts.count(db),
    'snaps': await _snaps.count(db),
    'quarantine': await _quarantine.count(db),
  };

  group('re-keying', () {
    test(
      'records, queue, conflicts and snapshots move under their workspace',
      () async {
        await seedV2((db) async {
          await _ops
              .record('customer|c1')
              .put(db, _record('dev|user-a', 'customer', 'c1'));
          await _queue
              .record('customer|c1')
              .put(db, _queueEntry('dev|user-a', 'customer', 'c1'));
          await _ops
              .record('activity|a1')
              .put(db, _record('dev|user-b', 'activity', 'a1'));
          await _queue
              .record('activity|a1')
              .put(
                db,
                _queueEntry(
                  'dev|user-b',
                  'activity',
                  'a1',
                  operation: 'delete',
                  status: 'failed',
                ),
              );
          await _conflicts
              .record('k1')
              .put(db, _conflict('dev|user-a', 'k1', 'customer', 'c1'));
          await _conflicts
              .record('k2')
              .put(
                db,
                _conflict(
                  'dev|user-a',
                  'k2',
                  'customer',
                  'c9',
                  status: 'resolved',
                ),
              );
          await _snaps
              .record('vehicle|v1')
              .put(db, _snapshot('dev|user-a', 'vehicle', 'v1'));
        });

        final db = await openV3();
        addTearDown(db.close);

        expect(
          await _ops.findKeys(db),
          unorderedEquals(['dev|user-a|customer|c1', 'dev|user-b|activity|a1']),
        );
        expect(
          await _queue.findKeys(db),
          unorderedEquals(['dev|user-a|customer|c1', 'dev|user-b|activity|a1']),
        );
        expect(
          await _conflicts.findKeys(db),
          unorderedEquals(['dev|user-a|k1', 'dev|user-a|k2']),
        );
        expect(await _snaps.findKeys(db), ['dev|user-a|vehicle|v1']);
        expect(await _quarantine.count(db), 0);

        final entry = (await _queue.record('dev|user-b|activity|a1').get(db))!;
        expect(entry['queueId'], 'dev|user-b|activity|a1');
        expect(entry['operation'], 'delete');
        expect(entry['status'], 'failed');

        // Conflict ids stay the bare id the UI uses.
        expect(
          (await _conflicts.record('dev|user-a|k1').get(db))!['conflictId'],
          'k1',
        );
        // A resolved conflict is still kept.
        expect(
          (await _conflicts.record('dev|user-a|k2').get(db))!['status'],
          'resolved',
        );
      },
    );

    test('business data, tombstones and revisions are unchanged', () async {
      final tomb = _record('dev|user-a', 'customer', 'c2')
        ..['isDeleted'] = true
        ..['deletedAt'] = '2026-12-02T00:00:00.000Z'
        ..['revision'] = 7;
      await seedV2((db) async {
        await _ops.record('customer|c2').put(db, tomb);
        await _queue
            .record('customer|c2')
            .put(
              db,
              _queueEntry('dev|user-a', 'customer', 'c2', operation: 'delete'),
            );
      });

      final db = await openV3();
      addTearDown(db.close);

      final moved = (await _ops.record('dev|user-a|customer|c2').get(db))!;
      expect(moved['isDeleted'], isTrue);
      expect(moved['deletedAt'], '2026-12-02T00:00:00.000Z');
      expect(moved['revision'], 7);
      expect(moved['data'], {'id': 'c2', 'name': 'n'});
    });

    test('row counts are preserved', () async {
      await seedV2((db) async {
        for (var i = 0; i < 25; i++) {
          await _ops
              .record('customer|c$i')
              .put(db, _record('dev|user-a', 'customer', 'c$i'));
          await _queue
              .record('customer|c$i')
              .put(db, _queueEntry('dev|user-a', 'customer', 'c$i'));
          await _snaps
              .record('customer|s$i')
              .put(db, _snapshot('dev|user-a', 'customer', 's$i'));
        }
      });

      final db = await openV3();
      addTearDown(db.close);

      expect(await counts(db), {
        'ops': 25,
        'queue': 25,
        'conflicts': 0,
        'snaps': 25,
        'quarantine': 0,
      });
      expect(OfflineSchema.lastReport!.quarantinedCount, 0);
      expect(OfflineSchema.lastReport!.moved[OfflineStores.opsRecords], 25);
    });

    test('running the migration twice changes nothing', () async {
      await seedV2((db) async {
        await _ops
            .record('customer|c1')
            .put(db, _record('dev|user-a', 'customer', 'c1'));
        await _queue
            .record('customer|c1')
            .put(db, _queueEntry('dev|user-a', 'customer', 'c1'));
        await _conflicts
            .record('k1')
            .put(db, _conflict('dev|user-a', 'k1', 'customer', 'c1'));
        await _snaps
            .record('customer|s1')
            .put(db, _snapshot('dev|user-a', 'customer', 's1'));
        await _ops
            .record('customer|bad')
            .put(db, _record('dev|user-a|veh', 'customer', 'bad'));
      });

      final db = await openV3();
      addTearDown(db.close);

      final first = await counts(db);
      final firstKeys = await _ops.findKeys(db);

      await OfflineSchema.migrate(db, 2, 3, environment: 'dev');

      expect(await counts(db), first);
      expect(await _ops.findKeys(db), firstKeys);
      expect(await _quarantine.count(db), 1);
    });
  });

  group('ambiguous rows', () {
    test(
      'a malformed workspace id is quarantined whole, never re-homed',
      () async {
        final legacy = _record('dev|user-a|veh-1', 'activity', 'a1');
        await seedV2((db) async {
          await _ops.record('activity|a1').put(db, legacy);
          await _queue
              .record('activity|a1')
              .put(db, _queueEntry('dev|user-a|veh-1', 'activity', 'a1'));
          await _ops
              .record('customer|ok')
              .put(db, _record('dev|user-a', 'customer', 'ok'));
        });

        final db = await openV3();
        addTearDown(db.close);

        // The healthy row migrated; the ambiguous one left the live stores.
        expect(await _ops.findKeys(db), ['dev|user-a|customer|ok']);
        expect(await _queue.count(db), 0);

        final held = await _quarantine.find(db);
        expect(held, hasLength(2));
        final record = held.firstWhere(
          (h) => h.value['sourceStore'] == OfflineStores.opsRecords,
        );
        expect(record.value['reason'], 'malformed-workspace');
        expect(record.value['sourceKey'], 'activity|a1');
        // The complete original row is recoverable.
        expect(record.value['value'], legacy);

        final report = OfflineSchema.lastReport!;
        expect(report.quarantinedCount, 2);
        expect(report.moved[OfflineStores.opsRecords], 1);
      },
    );

    test('blank and missing workspace ids are quarantined', () async {
      await seedV2((db) async {
        await _ops.record('customer|c1').put(db, _record('', 'customer', 'c1'));
        await _ops
            .record('customer|c2')
            .put(db, _record('dev', 'customer', 'c2'));
        await _ops
            .record('customer|c3')
            .put(
              db,
              _record('dev|user-a', 'customer', 'c3')..remove('workspaceId'),
            );
      });

      final db = await openV3();
      addTearDown(db.close);

      expect(await _ops.count(db), 0);
      expect(await _quarantine.count(db), 3);
    });

    test(
      'a record and queue entry that disagree are both quarantined',
      () async {
        await seedV2((db) async {
          await _ops
              .record('customer|c1')
              .put(db, _record('dev|user-a', 'customer', 'c1'));
          await _queue
              .record('customer|c1')
              .put(db, _queueEntry('dev|user-b', 'customer', 'c1'));
        });

        final db = await openV3();
        addTearDown(db.close);

        expect(await _ops.count(db), 0);
        expect(await _queue.count(db), 0);
        expect(await _quarantine.count(db), 2);
      },
    );

    test('a key that does not match the row is quarantined', () async {
      await seedV2((db) async {
        await _ops
            .record('customer|other')
            .put(db, _record('dev|user-a', 'customer', 'c1'));
      });

      final db = await openV3();
      addTearDown(db.close);

      expect(await _ops.count(db), 0);
      expect(
        (await _quarantine.find(db)).single.value['reason'],
        'key-mismatch',
      );
    });

    test(
      'a conflict with a malformed workspace is quarantined, not dropped',
      () async {
        final bad = _conflict('', 'k1', 'customer', 'c1');
        await seedV2((db) async {
          await _conflicts.record('k1').put(db, bad);
        });

        final db = await openV3();
        addTearDown(db.close);

        expect(await _conflicts.count(db), 0);
        expect((await _quarantine.find(db)).single.value['value'], bad);
      },
    );

    test(
      'a quarantined row survives a workspace cleanup of its owner',
      () async {
        await seedV2((db) async {
          await _ops
              .record('customer|c1')
              .put(db, _record('dev|user-a|veh', 'customer', 'c1'));
        });

        final db = await openV3();
        addTearDown(db.close);

        await _ops.delete(
          db,
          finder: Finder(filter: Filter.equals('workspaceId', 'dev|user-a')),
        );
        await _queue.delete(
          db,
          finder: Finder(filter: Filter.equals('workspaceId', 'dev|user-a')),
        );

        expect(await _quarantine.count(db), 1);
      },
    );
  });

  group('rollback and downgrade', () {
    test(
      'a failure before commit leaves the v2 database exactly as it was',
      () async {
        await seedV2((db) async {
          await _ops
              .record('customer|c1')
              .put(db, _record('dev|user-a', 'customer', 'c1'));
          await _queue
              .record('customer|c1')
              .put(db, _queueEntry('dev|user-a', 'customer', 'c1'));
          await _ops
              .record('customer|bad')
              .put(db, _record('dev|user-a|veh', 'customer', 'bad'));
        });

        OfflineSchema.beforeCommitHook = () => throw StateError('disk full');

        await expectLater(
          openV3(),
          throwsA(
            isA<OfflineStorageException>().having(
              (e) => e.code,
              'code',
              'offline-migration-failed',
            ),
          ),
        );

        OfflineSchema.beforeCommitHook = null;

        // Nothing moved, nothing quarantined, nothing lost.
        final db = await factory.openDatabase(name, version: 2);
        addTearDown(db.close);
        expect(
          await _ops.findKeys(db),
          unorderedEquals(['customer|c1', 'customer|bad']),
        );
        expect(await _queue.findKeys(db), ['customer|c1']);
        expect(await _quarantine.count(db), 0);
      },
    );

    test('a failed migration can be retried and then succeeds', () async {
      await seedV2((db) async {
        await _ops
            .record('customer|c1')
            .put(db, _record('dev|user-a', 'customer', 'c1'));
      });

      OfflineSchema.beforeCommitHook = () => throw StateError('boom');
      await expectLater(openV3(), throwsA(isA<OfflineStorageException>()));

      OfflineSchema.beforeCommitHook = null;
      final db = await openV3();
      addTearDown(db.close);
      expect(await _ops.findKeys(db), ['dev|user-a|customer|c1']);
    });

    test(
      'a database newer than the app is refused and left untouched',
      () async {
        final db = await factory.openDatabase(name, version: 4);
        await _ops
            .record('dev|user-a|customer|c1')
            .put(db, _record('dev|user-a', 'customer', 'c1'));
        await db.close();

        // Opening fails, whether Sembast or the schema guard refuses first.
        await expectLater(openV3(), throwsA(anything));

        final again = await factory.openDatabase(name, version: 4);
        addTearDown(again.close);

        // The schema guard itself, called directly, names the reason.
        await expectLater(
          OfflineSchema.migrate(again, 4, 3, environment: 'dev'),
          throwsA(
            isA<OfflineStorageException>().having(
              (e) => e.code,
              'code',
              'offline-downgrade-refused',
            ),
          ),
        );
        expect(await _ops.findKeys(again), ['dev|user-a|customer|c1']);
        expect(await _quarantine.count(again), 0);
      },
    );

    test('a brand-new database is not migrated', () async {
      final db = await openV3();
      addTearDown(db.close);
      expect(OfflineSchema.lastReport, isNull);
      expect(
        await counts(db).then((c) => c.values.every((v) => v == 0)),
        isTrue,
      );
    });
  });

  group('file backup and restore', () {
    late Directory dir;
    late String dbPath;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('kk_backup_test');
      dbPath = '${dir.path}/kk_offline_dev.db';
    });

    tearDown(() async {
      await dir.delete(recursive: true);
    });

    test('no database file means no backup', () async {
      expect(
        await DatabaseBackup.createBeforeMigration(dbPath, toVersion: 3),
        isNull,
      );
    });

    test('the backup is an exact copy and is not overwritten later', () async {
      await File(dbPath).writeAsString('version-2-content');

      final backup = await DatabaseBackup.createBeforeMigration(
        dbPath,
        toVersion: 3,
      );
      expect(await backup!.readAsString(), 'version-2-content');
      expect(backup.path, endsWith('.pre-v3.bak'));

      // The database changes (a half-finished upgrade, say); a second run
      // must keep the earliest state.
      await File(dbPath).writeAsString('changed');
      await DatabaseBackup.createBeforeMigration(dbPath, toVersion: 3);
      expect(await backup.readAsString(), 'version-2-content');
    });

    test(
      'restore brings back the old file and keeps what it replaced',
      () async {
        await File(dbPath).writeAsString('version-2-content');
        await DatabaseBackup.createBeforeMigration(dbPath, toVersion: 3);
        await File(dbPath).writeAsString('upgraded-v3-content');

        await DatabaseBackup.restore(dbPath, toVersion: 3);

        expect(await File(dbPath).readAsString(), 'version-2-content');

        final names = [for (final f in dir.listSync()) f.uri.pathSegments.last];
        expect(names.where((n) => n.contains('.replaced-')), hasLength(1));
        expect(names.any((n) => n.endsWith('.pre-v3.bak')), isTrue);

        final replaced = dir.listSync().whereType<File>().firstWhere(
          (f) => f.path.contains('.replaced-'),
        );
        expect(await replaced.readAsString(), 'upgraded-v3-content');
      },
    );

    test('restore without a backup fails and changes nothing', () async {
      await File(dbPath).writeAsString('current');
      await expectLater(
        DatabaseBackup.restore(dbPath, toVersion: 3),
        throwsA(isA<FileSystemException>()),
      );
      expect(await File(dbPath).readAsString(), 'current');
    });
  });
}
