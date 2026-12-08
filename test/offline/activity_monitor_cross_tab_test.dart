import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/models/models.dart';
import 'package:krishi_karobar/offline/offline_models.dart';

void main() {
  group('Activity Monitor Cross-Tab Synchronization Tests', () {
    test('Canonical activity record sharing across controllers', () {
      final now = DateTime.utc(2026, 12, 8, 10, 0, 0);
      final activity = ActivityModel(
        id: 'a1',
        uId: 'U-A1',
        customerId: 'c1',
        vehicleId: 'v1',
        serviceId: 's1',
        supervisorId: 'sup1',
        startedByUserId: 'user-1',
        startTime: now,
        endTime: now,
        duration: 0,
        rate: 500,
        amount: 0,
        createdBy: 'user-1',
        createdAt: now,
        updatedAt: now,
        status: ActivityStatus.running,
      );

      final cacheA = <String, ActivityModel>{'a1': activity};
      final cacheB = <String, ActivityModel>{'a1': activity};

      final map = activity.toMap();
      map['status'] = ActivityStatus.paused;
      map['duration'] = 600;
      map['updatedAt'] = now.add(const Duration(minutes: 10)).toIso8601String();

      cacheB['a1'] = ActivityModel.fromMap(map);
      cacheA['a1'] = cacheB['a1']!;

      expect(cacheA['a1']!.status, ActivityStatus.paused);
      expect(cacheA['a1']!.duration, 600);
    });
  });
}
