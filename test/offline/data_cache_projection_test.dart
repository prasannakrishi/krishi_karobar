import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/models/models.dart';
import 'package:krishi_karobar/models/user_types.dart';
import 'package:krishi_karobar/offline/core/workspace_access.dart';
import 'package:krishi_karobar/offline/core/workspace_scope.dart';
import 'package:krishi_karobar/offline/offline_constants.dart';
import 'package:krishi_karobar/offline/offline_exceptions.dart';
import 'package:krishi_karobar/offline/offline_models.dart';
import 'package:krishi_karobar/offline/offline_storage.dart';
import 'package:krishi_karobar/services/data_cache_service.dart';
import 'package:krishi_karobar/services/firebase_service.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_memory.dart';

/// No network: every Firebase call throws, so listeners never attach and the
/// cache can only be built from the local Sembast store plus the remote
/// events the test injects through the `debug*` seams.
class _OfflineFirebase extends Fake implements FirebaseService {}

const _access = WorkspaceAccess(
  userType: UserTypes.organization,
  roles: ['admin'],
  allVehicles: true,
);

UserModel _user(
  String id, {
  String userType = UserTypes.organization,
  List<String> roles = const ['admin'],
}) =>
    UserModel(
      id: id,
      uId: 'U-$id',
      nId: 'n-$id',
      fullname: 'User $id',
      phone: '98000$id',
      userType: userType,
      roles: roles,
      createdAt: DateTime.utc(2026, 12, 1),
    );

WorkspaceScope _scope(String owner) => WorkspaceScope(
      environment: 'dev',
      ownerUserId: owner,
      authUid: 'auth-$owner',
    );

Map<String, Object?> _customer(
  String id, {
  String name = 'Ram',
  String updatedAt = '2026-12-01T00:00:00.000Z',
}) =>
    {
      'id': id,
      'uId': 'C-$id',
      'name': name,
      'address': 'Kathmandu',
      'createdAt': '2026-12-01T00:00:00.000Z',
      'createdBy': 'creator-1',
      'updatedAt': updatedAt,
    };

Map<String, Object?> _activity(String id, {String vehicleId = 'veh-1'}) => {
      'id': id,
      'uId': 'A-$id',
      'customerId': 'c1',
      'vehicleId': vehicleId,
      'serviceId': 'svc-1',
      'supervisorId': 'sup-1',
      'createdBy': 'creator-1',
      // An unpaid balance keeps the activity inside the cache's record
      // scope (today / has due / live), whatever today's date is.
      'amount': 500,
      'paidAmount': 0,
      'createdAt': '2026-12-01T00:00:00.000Z',
      'updatedAt': '2026-12-01T00:00:00.000Z',
    };

Map<String, Object?> _expense(String id) => {
      'id': id,
      'uId': 'E-$id',
      'createdAt': '2026-12-01T00:00:00.000Z',
    };

Map<String, Object?> _payment(String id) => {
      'id': id,
      'uId': 'P-$id',
      'customerId': 'c1',
      'amount': 100,
      'receivedBy': 'u1',
    };

void main() {
  late Database db;
  late OfflineStorage storage;
  late DataCacheService cache;
  late String authUid;

  Future<void> open(String owner) => storage.workspaces.open(
        _scope(owner),
        ownerPhone: '98000$owner',
        access: _access,
      );

  Future<void> save(
    String owner,
    String type,
    Map<String, Object?> data, {
    bool isNew = true,
  }) {
    return storage.localRecords.saveRecord(
      _scope(owner),
      entityType: type,
      recordId: data['id']! as String,
      data: data,
      isNew: isNew,
    );
  }

  /// A record that already synced: only a server snapshot, no local copy.
  Future<void> putSynced(
    String id, {
    String type = 'customers',
    Map<String, Object?>? data,
  }) {
    return storage.putReferenceSnapshot(
      workspaceId: 'dev|u1',
      type: type,
      recordId: id,
      data: data ?? _customer(id),
    );
  }

  Future<void> remoteCustomer(Map<String, Object?> data) {
    return cache.debugApplyRemote<CustomerModel>(
      path: 'customers',
      data: data,
      fromMap: CustomerModel.fromMap,
    );
  }

  /// The snapshot write after a remote event is not awaited by the cache.
  Future<void> eventually(Future<bool> Function() condition) async {
    for (var i = 0; i < 100; i++) {
      if (await condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('condition not met in time');
  }

  setUp(() async {
    OfflineStorage.resetForTest();
    db = await newDatabaseFactoryMemory().openDatabase('projection.db');
    storage = await OfflineStorage.initializeWith(
      () async => OfflineStorage.forDatabase(db).local,
    );
    authUid = 'auth-u1';
    cache = DataCacheService(
      firebaseService: _OfflineFirebase(),
      authUidProvider: () => authUid,
    );
    await open('u1');
  });

  tearDown(() async {
    await cache.clearCache();
    OfflineStorage.resetForTest();
    await db.close();
  });

  group('repository', () {
    test('reads and writes are scoped to the workspace', () async {
      await save('u1', 'customers', _customer('c1', name: 'From u1'));

      final own = await storage.localRecords.listRecords(_scope('u1'));
      expect(own.map((r) => r.recordId), ['c1']);
    });

    test('a scope of another owner is refused for reads and writes', () async {
      await expectLater(
        storage.localRecords.listRecords(_scope('u2')),
        throwsA(isA<OfflineScopeException>()),
      );
      await expectLater(
        storage.localRecords.getRecord(_scope('u2'), 'customers', 'c1'),
        throwsA(isA<OfflineScopeException>()),
      );
      await expectLater(
        save('u2', 'customers', _customer('c1')),
        throwsA(isA<OfflineScopeException>()),
      );
    });

    test('unopened-workspace reads still refuse another owner', () async {
      await expectLater(
        storage.localRecords.listRecords(
          _scope('u2'),
          allowUnopenedWorkspace: true,
        ),
        throwsA(isA<OfflineScopeException>()),
      );
      await expectLater(
        storage.localRecords.getRecord(
          _scope('u2'),
          'customers',
          'c1',
          allowUnopenedWorkspace: true,
        ),
        throwsA(isA<OfflineScopeException>()),
      );
    });

    test('the same record id in two workspaces stays separate', () async {
      await save('u1', 'customers', _customer('c1', name: 'From u1'));
      final now = DateTime.utc(2026, 12, 1);
      await storage.records.put(LocalRecord(
        workspaceId: 'dev|u2',
        entityType: SyncEntity.customer,
        recordId: 'c1',
        data: _customer('c1', name: 'From u2'),
        isNew: true,
        revision: 1,
        createdAt: now,
        updatedAt: now,
      ));

      final u1 = await storage.records.get('dev|u1', 'customer', 'c1');
      final u2 = await storage.records.get('dev|u2', 'customer', 'c1');
      expect(u1!.data['name'], 'From u1');
      expect(u2!.data['name'], 'From u2');

      // The repository only ever serves the open workspace.
      final served = await storage.localRecords.listRecords(_scope('u1'));
      expect(served.map((r) => r.data['name']), ['From u1']);
    });

    test('customers are organization wide, not vehicle scoped', () async {
      await save('u1', 'customers', _customer('c1'));

      final all = await storage.localRecords.listRecords(
        _scope('u1'),
        entityType: 'customers',
      );
      expect(all.single.vehicleId, '');
      expect(all.single.data['createdBy'], 'creator-1');
    });

    test('an activity keeps its vehicle association', () async {
      await save('u1', 'activities', _activity('a1', vehicleId: 'veh-9'));

      final rows = await storage.localRecords.listRecords(
        _scope('u1'),
        entityType: 'activities',
        vehicleId: 'veh-9',
      );
      expect(rows.single.vehicleId, 'veh-9');
    });

    test('a tombstone is preserved and listed', () async {
      await putSynced('c1');
      final outcome = await storage.localRecords.requestDelete(
        _scope('u1'),
        entityType: 'customers',
        recordId: 'c1',
      );

      expect(outcome, LocalDeleteOutcome.tombstoned);
      final tombs = await storage.localRecords.tombstones(_scope('u1'));
      expect(tombs.single.recordId, 'c1');
    });

    test('a tombstoned record can not be edited or revived', () async {
      await putSynced('c1');
      await storage.localRecords.requestDelete(
        _scope('u1'),
        entityType: 'customers',
        recordId: 'c1',
      );

      await expectLater(
        save('u1', 'customers', _customer('c1', name: 'Revived'), isNew: false),
        throwsA(isA<OfflineDataException>()),
      );
      final tombs = await storage.localRecords.tombstones(_scope('u1'));
      expect(tombs.single.isDeleted, isTrue);
    });

    test('a pending local update is kept as the stored record', () async {
      await save('u1', 'customers', _customer('c1', name: 'First'));
      await save(
        'u1',
        'customers',
        _customer(
          'c1',
          name: 'Edited',
          updatedAt: '2026-12-02T00:00:00.000Z',
        ),
        isNew: false,
      );

      final row = await storage.localRecords
          .getRecord(_scope('u1'), 'customers', 'c1');
      expect(row!.data['name'], 'Edited');
      expect(row.isNew, isTrue, reason: 'a create stays a create');
    });
  });

  group('projection from local data', () {
    test('an empty database projects nothing and does not fail', () async {
      await cache.initializeForUser(_user('u1'));

      expect(cache.customers, isEmpty);
      expect(cache.activities, isEmpty);
      expect(cache.expenses, isEmpty);
    });

    test('projects pending Sembast records without any network', () async {
      await save('u1', 'customers', _customer('c1'));
      await save('u1', 'activities', _activity('a1'));

      await cache.initializeForUser(_user('u1'));

      expect(cache.customers['c1']!.name, 'Ram');
      expect(cache.activities['a1']!.vehicleId, 'veh-1');
    });

    test('rebuilds after a local write and a local update', () async {
      await cache.initializeForUser(_user('u1'));
      expect(cache.customers, isEmpty);

      await save('u1', 'customers', _customer('c1'));
      await cache.refreshLocalProjection();
      expect(cache.customers['c1']!.name, 'Ram');

      await save(
        'u1',
        'customers',
        _customer(
          'c1',
          name: 'Shyam',
          updatedAt: '2026-12-02T00:00:00.000Z',
        ),
        isNew: false,
      );
      await cache.refreshLocalProjection();

      expect(cache.customers['c1']!.name, 'Shyam');
      expect(cache.customers.length, 1);
    });

    test('a pending local record wins over a reference snapshot', () async {
      await putSynced('c1', data: _customer('c1', name: 'Old server copy'));
      await save('u1', 'customers', _customer('c1', name: 'Local edit'));

      await cache.initializeForUser(_user('u1'));

      expect(cache.customers['c1']!.name, 'Local edit');
      expect(cache.customers.length, 1, reason: 'no duplicate for one id');
    });

    test('a reference snapshot projects when nothing is pending', () async {
      await putSynced('c2', data: _customer('c2', name: 'Server copy'));

      await cache.initializeForUser(_user('u1'));

      expect(cache.customers['c2']!.name, 'Server copy');
    });

    test('a tombstoned record is not projected from its snapshot', () async {
      await putSynced('c1');
      await storage.localRecords.requestDelete(
        _scope('u1'),
        entityType: 'customers',
        recordId: 'c1',
      );

      await cache.initializeForUser(_user('u1'));

      expect(cache.customers.containsKey('c1'), isFalse);
    });

    test('a delete after the cache is built removes the record', () async {
      await putSynced('c1');
      await cache.initializeForUser(_user('u1'));
      expect(cache.customers.containsKey('c1'), isTrue);

      await storage.localRecords.requestDelete(
        _scope('u1'),
        entityType: 'customers',
        recordId: 'c1',
      );
      await cache.refreshLocalProjection();

      expect(cache.customers.containsKey('c1'), isFalse);
    });

    test('a partial user patch does not blank the projected user', () async {
      await putSynced('u1', type: 'users', data: _user('u1').toMap());
      await storage.localRecords.saveRecord(
        _scope('u1'),
        entityType: 'users',
        recordId: 'u1',
        data: {
          'recentVehicleIds': 'veh-1',
          'updatedAt': '2026-12-03T00:00:00.000Z',
        },
        isNew: false,
      );

      await cache.initializeForUser(_user('u1'));

      expect(cache.users['u1']!.fullname, 'User u1');
      expect(cache.users['u1']!.recentVehicleIds, 'veh-1');
    });
  });

  group('Authz gating of projected snapshots', () {
    test('payments and activities load for an organization admin', () async {
      await putSynced('p1', type: 'payments', data: _payment('p1'));
      await putSynced('a1', type: 'activities', data: _activity('a1'));

      await cache.initializeForUser(_user('u1'));

      expect(cache.payments.containsKey('p1'), isTrue);
      expect(cache.activities.containsKey('a1'), isTrue);
    });

    test('the same snapshots are not projected for an external user', () async {
      await putSynced('p1', type: 'payments', data: _payment('p1'));
      await putSynced('a1', type: 'activities', data: _activity('a1'));

      // Same owner id (same snapshot namespace), a role that may not read
      // payments and has no vehicle assigned.
      await cache.initializeForUser(
        _user('u1', userType: UserTypes.external, roles: ['vehicle_owner']),
      );

      expect(cache.payments, isEmpty);
      expect(cache.activities, isEmpty);
    });
  });

  group('remote events', () {
    test('a remote record is projected and its snapshot saved', () async {
      await cache.initializeForUser(_user('u1'));

      await remoteCustomer(_customer('c9', name: 'Remote'));

      expect(cache.customers['c9']!.name, 'Remote');
      await eventually(
        () async =>
            await storage.snapshots.get('dev|u1', 'customers', 'c9') != null,
      );
    });

    test('a remote event never replaces a pending local edit', () async {
      await save('u1', 'customers', _customer('c1', name: 'Local edit'));
      await cache.initializeForUser(_user('u1'));

      await remoteCustomer(_customer('c1', name: 'Older server copy'));

      expect(cache.customers['c1']!.name, 'Local edit');
    });

    test('a remote event never restores a tombstoned record', () async {
      await putSynced('c1');
      await storage.localRecords.requestDelete(
        _scope('u1'),
        entityType: 'customers',
        recordId: 'c1',
      );
      await cache.initializeForUser(_user('u1'));

      await remoteCustomer(_customer('c1'));

      expect(cache.customers.containsKey('c1'), isFalse);
    });

    test('events for one record apply in the order they arrived', () async {
      await cache.initializeForUser(_user('u1'));

      final first = remoteCustomer(_customer('c1', name: 'A'));
      final second = remoteCustomer(
        _customer('c1', name: 'B', updatedAt: '2026-12-02T00:00:00.000Z'),
      );
      await Future.wait([first, second]);

      expect(cache.customers['c1']!.name, 'B');
      expect(cache.customers.length, 1);
    });

    test('added then removed ends removed; removed then added ends present',
        () async {
      await cache.initializeForUser(_user('u1'));

      final added = remoteCustomer(_customer('c1'));
      final removed = cache.debugRemoveRemote<CustomerModel>(
        path: 'customers',
        id: 'c1',
      );
      await Future.wait([added, removed]);
      expect(cache.customers.containsKey('c1'), isFalse);

      final removedAgain = cache.debugRemoveRemote<CustomerModel>(
        path: 'customers',
        id: 'c2',
      );
      final addedAgain = remoteCustomer(_customer('c2'));
      await Future.wait([removedAgain, addedAgain]);
      expect(cache.customers.containsKey('c2'), isTrue);
    });

    test('a remote delete removes the record and its snapshot', () async {
      await putSynced('c1');
      await cache.initializeForUser(_user('u1'));
      expect(cache.customers.containsKey('c1'), isTrue);

      await cache.debugRemoveRemote<CustomerModel>(
        path: 'customers',
        id: 'c1',
      );

      expect(cache.customers.containsKey('c1'), isFalse);
      expect(await storage.snapshots.get('dev|u1', 'customers', 'c1'), isNull);
    });

    test('a remote delete keeps a record with a pending local edit', () async {
      await save('u1', 'customers', _customer('c1', name: 'Local edit'));
      await cache.initializeForUser(_user('u1'));

      await cache.debugRemoveRemote<CustomerModel>(
        path: 'customers',
        id: 'c1',
      );

      expect(cache.customers['c1']!.name, 'Local edit');
      expect(
        await storage.localRecords.getRecord(_scope('u1'), 'customers', 'c1'),
        isNotNull,
      );
    });
  });

  group('session invalidation and workspace switching', () {
    test('an event queued before logout is dropped after it', () async {
      await cache.initializeForUser(_user('u1'));

      // The gate holds the queue so the event runs only after the logout.
      final gate = Completer<void>();
      final held = cache.debugEnqueueEvent(() => gate.future);
      final event = remoteCustomer(_customer('c1'));

      await cache.clearCache();
      gate.complete();
      await held;
      await event;

      expect(cache.customers, isEmpty);
    });

    test('an event queued before logout is dropped after a relogin', () async {
      await cache.initializeForUser(_user('u1'));

      final gate = Completer<void>();
      final held = cache.debugEnqueueEvent(() => gate.future);
      final event = remoteCustomer(_customer('c1'));

      await cache.clearCache();
      await cache.initializeForUser(_user('u1'));
      gate.complete();
      await held;
      await event;

      expect(cache.customers.containsKey('c1'), isFalse);
    });

    test('logout empties every observable collection', () async {
      await save('u1', 'customers', _customer('c1'));
      await save('u1', 'activities', _activity('a1'));
      await save('u1', 'expenses', _expense('e1'));
      await putSynced('p1', type: 'payments', data: _payment('p1'));
      await putSynced('u1', type: 'users', data: _user('u1').toMap());
      await putSynced(
        'cat1',
        type: 'expensecategories',
        data: {'id': 'cat1', 'name': 'Fuel'},
      );
      await cache.initializeForUser(_user('u1'));

      // Every collection is filled first, so the checks below can not pass
      // just because nothing was ever projected.
      expect(cache.customers, isNotEmpty);
      expect(cache.activities, isNotEmpty);
      expect(cache.expenses, isNotEmpty);
      expect(cache.payments, isNotEmpty);
      expect(cache.users, isNotEmpty);
      expect(cache.expenseCategories, isNotEmpty);

      await cache.clearCache();

      expect(cache.customers, isEmpty);
      expect(cache.activities, isEmpty);
      expect(cache.expenses, isEmpty);
      expect(cache.payments, isEmpty);
      expect(cache.users, isEmpty);
      expect(cache.vehicles, isEmpty);
      expect(cache.services, isEmpty);
      expect(cache.expenseCategories, isEmpty);
      expect(cache.currentUser, isNull);
    });

    test('another owner never sees the first owner local records', () async {
      await save('u1', 'customers', _customer('c1', name: 'u1 customer'));
      await cache.initializeForUser(_user('u1'));
      expect(cache.customers.containsKey('c1'), isTrue);
      await cache.clearCache();

      // u2 has a snapshot of their own. Workspace u1 is still the open one,
      // so the repository refuses u2's scope and u1's pending rows stay out.
      await storage.snapshots.put(
        workspaceId: 'dev|u2',
        type: 'customers',
        recordId: 'c2',
        data: _customer('c2', name: 'u2 customer'),
      );
      authUid = 'auth-u2';
      await cache.initializeForUser(_user('u2'));

      expect(cache.customers.containsKey('c1'), isFalse);
      expect(cache.customers['c2']!.name, 'u2 customer');
    });
  });
}
