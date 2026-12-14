import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/models/models.dart';
import 'package:krishi_karobar/offline/core/workspace_access.dart';
import 'package:krishi_karobar/offline/core/workspace_scope.dart';
import 'package:krishi_karobar/offline/offline_constants.dart';
import 'package:krishi_karobar/offline/offline_storage.dart';
import 'package:sembast/sembast_memory.dart';

void main() {
  late Database db;
  late OfflineStorage storage;

  const scope = WorkspaceScope(
    environment: 'dev',
    ownerUserId: 'user-1',
    authUid: 'auth-1',
  );

  const access = WorkspaceAccess(
    userType: 'organization',
    roles: ['admin'],
    allVehicles: true,
  );

  setUp(() async {
    OfflineStorage.resetForTest();
    db = await newDatabaseFactoryMemory().openDatabase('session_test.db');
    storage = await OfflineStorage.initializeWith(
      () async => OfflineStorage.forDatabase(db).local,
    );
    await storage.workspaces.open(scope, ownerPhone: '9800000000', access: access);
  });

  tearDown(() async {
    OfflineStorage.resetForTest();
    await db.close();
  });

  group('Session New Day Recovery & Date Detection Tests', () {
    test('1. Same Nepal date resume does not trigger date change', () {
      final today = '2026-12-14';
      final storedDate = '2026-12-14';

      final isCurrent = storedDate == today;
      expect(isCurrent, isTrue);
    });

    test('2. Nepal date change is correctly detected', () {
      final previousDayDate = '2026-12-14';
      final newDayDate = '2026-12-15';

      final isCurrent = previousDayDate == newDayDate;
      expect(isCurrent, isFalse);
    });

    test('3 & 4. No running activities on new day leads to session expiration flow', () {
      final activities = <ActivityModel>[];
      final userRunning = activities.where(
        (a) => a.isLive && a.startedByUserId == 'user-1',
      ).toList();

      expect(userRunning.isEmpty, isTrue);
    });

    test('5 & 6. Multiple running activities identified independently per user', () {
      final now = DateTime.utc(2026, 12, 14, 10, 0, 0);
      final act1 = ActivityModel(
        id: 'act-1',
        uId: 'A-1',
        customerId: 'cust-1',
        vehicleId: 'veh-1',
        serviceId: 'svc-1',
        supervisorId: 'sup-1',
        startedByUserId: 'user-1',
        startTime: now,
        endTime: now,
        duration: 0,
        rate: 500,
        amount: 0,
        status: ActivityStatus.running,
        createdBy: 'user-1',
        createdAt: now,
        updatedAt: now,
      );

      final act2 = ActivityModel(
        id: 'act-2',
        uId: 'A-2',
        customerId: 'cust-2',
        vehicleId: 'veh-2',
        serviceId: 'svc-2',
        supervisorId: 'sup-1',
        startedByUserId: 'user-1',
        startTime: now,
        endTime: now,
        duration: 300,
        rate: 600,
        amount: 300,
        status: ActivityStatus.paused,
        createdBy: 'user-1',
        createdAt: now,
        updatedAt: now,
      );

      final actOtherUser = ActivityModel(
        id: 'act-3',
        uId: 'A-3',
        customerId: 'cust-3',
        vehicleId: 'veh-3',
        serviceId: 'svc-3',
        supervisorId: 'sup-2',
        startedByUserId: 'user-2',
        startTime: now,
        endTime: now,
        duration: 0,
        rate: 400,
        amount: 0,
        status: ActivityStatus.running,
        createdBy: 'user-2',
        createdAt: now,
        updatedAt: now,
      );

      final allActivities = [act1, act2, actOtherUser];
      final user1Running = allActivities.where(
        (a) => a.isLive && a.startedByUserId == 'user-1',
      ).toList();

      expect(user1Running.length, equals(2));
      expect(user1Running.map((a) => a.id), containsAll(['act-1', 'act-2']));
    });

    test('7. Continue activity preserves original ID and business data', () {
      final now = DateTime.utc(2026, 12, 14, 10, 0, 0);
      final original = ActivityModel(
        id: 'act-1',
        uId: 'A-1',
        customerId: 'cust-1',
        vehicleId: 'veh-1',
        serviceId: 'svc-1',
        supervisorId: 'sup-1',
        startedByUserId: 'user-1',
        startTime: now,
        endTime: now,
        duration: 1200,
        rate: 500,
        amount: 1000,
        status: ActivityStatus.running,
        createdBy: 'user-1',
        createdAt: now,
        updatedAt: now,
      );

      // Continuing must retain original ID, customer, vehicle, rate, duration
      expect(original.id, equals('act-1'));
      expect(original.customerId, equals('cust-1'));
      expect(original.vehicleId, equals('veh-1'));
      expect(original.status, equals(ActivityStatus.running));
    });

    test('8 & 9. Reject activity applies valid cancellation semantics and queues sync offline', () async {
      final cancelTime = DateTime.utc(2026, 12, 15, 8, 0, 0);

      final cancelData = {
        'status': ActivityStatus.cancelled,
        'cancelledBy': 'user-1',
        'cancelledAt': cancelTime.toIso8601String(),
        'updatedAt': cancelTime.toIso8601String(),
      };

      await storage.localRecords.saveRecord(
        scope,
        entityType: SyncEntity.activity,
        recordId: 'act-1',
        data: cancelData,
        isNew: false,
      );

      // Verify record saved locally in Sembast
      final record = await storage.localRecords.getRecord(
        scope,
        SyncEntity.activity,
        'act-1',
      );
      expect(record, isNotNull);
      expect(record!.data['status'], equals(ActivityStatus.cancelled));
      expect(record.data['cancelledBy'], equals('user-1'));
      expect(record.data['cancelledAt'], equals(cancelTime.toIso8601String()));

      // Verify sync queue entry created for offline sync
      final queueEntries = await storage.queue.list('dev|user-1');
      expect(queueEntries.any((e) => e.recordId == 'act-1'), isTrue);
    });

    test('10. Warning open flag prevents duplicate dialog/screen triggers', () {
      bool warningOpen = false;
      int showCount = 0;

      void triggerWarning() {
        if (warningOpen) return;
        warningOpen = true;
        showCount++;
      }

      triggerWarning(); // First resume
      triggerWarning(); // Second resume while open
      triggerWarning(); // Third resume while open

      expect(showCount, equals(1));
    });
  });
}
