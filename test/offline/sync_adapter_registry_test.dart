import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/offline/offline_constants.dart';
import 'package:krishi_karobar/offline/offline_models.dart';
import 'package:krishi_karobar/offline/sync/adapters/vehicle_sync_adapter.dart';
import 'package:krishi_karobar/offline/sync/sync_adapter_registry.dart';

LocalRecord _record(String type, String id, Map<String, Object?> data) {
  final now = DateTime.utc(2026, 12, 1);
  return LocalRecord(
    workspaceId: 'dev|user-1',
    entityType: type,
    recordId: id,
    data: data,
    isNew: true,
    revision: 1,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  final registry = SyncAdapterRegistry.standard();

  group('registration', () {
    test('every synchronizable record type has exactly one adapter', () {
      for (final type in [
        SyncEntity.customer,
        SyncEntity.activity,
        SyncEntity.activityLocation,
        SyncEntity.expense,
        SyncEntity.expenseLocation,
        SyncEntity.payment,
        SyncEntity.user,
        SyncEntity.vehicle,
        SyncEntity.service,
        SyncEntity.expenseCategory,
      ]) {
        expect(registry.adapterFor(type).entityType, type, reason: type);
      }
    });

    test('adapters keep the existing Firebase paths', () {
      expect(registry.adapterFor(SyncEntity.user).remotePath, 'users');
      expect(registry.adapterFor(SyncEntity.vehicle).remotePath, 'vehicles');
      expect(registry.adapterFor(SyncEntity.service).remotePath, 'services');
      expect(
        registry.adapterFor(SyncEntity.expenseCategory).remotePath,
        'expensecategories',
      );
    });

    test('the authUsers identity mapping is never an adapter path', () {
      final paths = [
        SyncEntity.user,
        SyncEntity.vehicle,
        SyncEntity.service,
        SyncEntity.expenseCategory,
        SyncEntity.customer,
        SyncEntity.activity,
        SyncEntity.expense,
        SyncEntity.payment,
      ].map((t) => registry.adapterFor(t).remotePath);

      expect(paths, isNot(contains('authUsers')));
    });

    test('collection spellings canonicalize to a registered adapter', () {
      // The engine canonicalizes the queue entry's type before the lookup.
      String adapterTypeFor(String spelling) =>
          registry.adapterFor(SyncEntity.canonical(spelling)).entityType;

      expect(adapterTypeFor('users'), SyncEntity.user);
      expect(adapterTypeFor('vehicles'), SyncEntity.vehicle);
      expect(adapterTypeFor('services'), SyncEntity.service);
      expect(adapterTypeFor('expensecategories'), SyncEntity.expenseCategory);
    });

    test('an unregistered type is refused instead of silently ignored', () {
      expect(() => registry.adapterFor('organization'), throwsStateError);
      expect(registry.tryAdapterFor('organization'), isNull);
    });

    test('reference data syncs before the records that use it', () {
      int rank(String t) => registry.adapterFor(t).dependencyRank;

      expect(rank(SyncEntity.user), lessThan(rank(SyncEntity.customer)));
      expect(rank(SyncEntity.vehicle), lessThan(rank(SyncEntity.customer)));
      expect(rank(SyncEntity.service), lessThan(rank(SyncEntity.customer)));
      expect(
        rank(SyncEntity.expenseCategory),
        lessThan(rank(SyncEntity.customer)),
      );
      expect(rank(SyncEntity.customer), lessThan(rank(SyncEntity.activity)));
    });
  });

  group('VehicleSyncAdapter keeps live monitor fields out of sync', () {
    const adapter = VehicleSyncAdapter();
    final record = _record(SyncEntity.vehicle, 'v1', {
      'id': 'v1',
      'name': 'Tractor 1',
      'driverId': 'stale-driver',
      'supervisorId': 'stale-supervisor',
    });

    test('create payload omits driverId and supervisorId', () {
      final payload = adapter.buildCreatePayload(record);

      expect(payload['name'], 'Tractor 1');
      expect(payload.containsKey('driverId'), isFalse);
      expect(payload.containsKey('supervisorId'), isFalse);
    });

    test('update patch omits driverId and supervisorId', () {
      final patch = adapter.buildUpdatePatch(record);

      expect(patch.containsKey('driverId'), isFalse);
      expect(patch.containsKey('supervisorId'), isFalse);
    });
  });
}
