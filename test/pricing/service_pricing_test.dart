import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/models/activity_model.dart';
import 'package:krishi_karobar/models/service_model.dart';
import 'package:krishi_karobar/utils/helper/service_pricing.dart';

ActivityModel _activity({
  String pricingType = ServicePricingType.standard,
  int minimumAmount = 0,
  double? distanceKm,
  double? extraHours,
}) {
  final now = DateTime.utc(2026, 12, 8);
  return ActivityModel(
    id: 'a1',
    uId: 'A1',
    customerId: 'c1',
    vehicleId: 'v1',
    serviceId: 's1',
    supervisorId: 'u1',
    startTime: now,
    endTime: now,
    duration: 0,
    rate: 50,
    amount: 0,
    pricingType: pricingType,
    minimumAmount: minimumAmount,
    distanceKm: distanceKm,
    extraHours: extraHours,
    createdBy: 'u1',
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('ServiceModel', () {
    test('legacy record without pricing fields stays standard', () {
      final s = ServiceModel.fromMap({
        'id': 's1',
        'uId': 'S1',
        'name': 'Rotavator',
        'rate': 1200,
        'unit': 'hour',
      });
      expect(s.pricingType, ServicePricingType.standard);
      expect(s.minimumAmount, 0);
      expect(s.usesMinimumPricing, isFalse);
    });

    test('unknown pricingType and negative minimum are sanitized', () {
      final s = ServiceModel.fromMap({
        'id': 's1',
        'name': 'X',
        'rate': 10,
        'pricingType': 'bogus',
        'minimumAmount': -5,
      });
      expect(s.pricingType, ServicePricingType.standard);
      expect(s.minimumAmount, 0);
    });

    test('round trips Trolly and Day Rent configuration', () {
      for (final type in [ServicePricingType.trolly, ServicePricingType.dayRent]) {
        final original = ServiceModel.fromMap({
          'id': 's1',
          'name': 'Svc',
          'rate': 50,
          'unit': type == ServicePricingType.trolly ? 'km' : 'hour',
          'pricingType': type,
          'minimumAmount': 500,
        });
        final copy = ServiceModel.fromMap(original.toMap());
        expect(copy.pricingType, type);
        expect(copy.minimumAmount, 500);
        expect(copy.rate, 50);
        expect(copy.usesMinimumPricing, isTrue);
      }
    });
  });

  group('amount calculation', () {
    test('Trolly: 500 + 20 km * 50 = 1500', () {
      expect(
        ServicePricing.fixedPlusQuantityAmount(
            minimumAmount: 500, rate: 50, quantity: 20),
        1500,
      );
    });

    test('Day Rent: 500 + 5 h * 300 = 2000', () {
      expect(
        ServicePricing.fixedPlusQuantityAmount(
            minimumAmount: 500, rate: 300, quantity: 5),
        2000,
      );
    });

    test('zero, negative and invalid quantity charge only the minimum', () {
      for (final q in [0.0, -3.0, double.nan, double.infinity]) {
        expect(
          ServicePricing.fixedPlusQuantityAmount(
              minimumAmount: 500, rate: 50, quantity: q),
          500,
        );
      }
    });

    test('fractional quantity rounds to whole rupees', () {
      expect(
        ServicePricing.fixedPlusQuantityAmount(
            minimumAmount: 500, rate: 50, quantity: 2.5),
        625,
      );
    });

    test('parseNonNegative rejects empty, invalid and negative text', () {
      expect(ServicePricing.parseNonNegative(''), isNull);
      expect(ServicePricing.parseNonNegative(null), isNull);
      expect(ServicePricing.parseNonNegative('abc'), isNull);
      expect(ServicePricing.parseNonNegative('-1'), isNull);
      expect(ServicePricing.parseNonNegative('0'), 0);
      expect(ServicePricing.parseNonNegative(' 12.5 '), 12.5);
    });
  });

  group('distance', () {
    test('manual distance wins over locations', () {
      expect(
        ServicePricing.resolveDistanceKm(
          manualKm: 7,
          startLat: 27.7,
          startLng: 85.3,
          endLat: 28.7,
          endLng: 85.3,
        ),
        7,
      );
    });

    test('falls back to start/end distance when manual is empty or zero', () {
      for (final manual in [null, 0.0]) {
        final km = ServicePricing.resolveDistanceKm(
          manualKm: manual,
          startLat: 27.0,
          startLng: 85.0,
          endLat: 28.0,
          endLng: 85.0,
        );
        expect(km, closeTo(111.2, 0.5)); // 1 degree of latitude
      }
    });

    test('no manual value and missing location gives zero', () {
      expect(
        ServicePricing.resolveDistanceKm(manualKm: null, startLat: 1, startLng: 1),
        0,
      );
    });

    test('same point is zero km', () {
      expect(ServicePricing.haversineKm(27.7, 85.3, 27.7, 85.3), 0);
    });
  });

  group('ActivityModel pricing snapshot', () {
    test('standard activity payload has no pricing keys', () {
      final map = _activity().toMap();
      expect(map.containsKey('pricingType'), isFalse);
      expect(map.containsKey('minimumAmount'), isFalse);
      expect(map.containsKey('distanceKm'), isFalse);
      expect(map.containsKey('extraHours'), isFalse);
    });

    test('legacy activity map reads as standard', () {
      final a = ActivityModel.fromMap(_activity().toMap());
      expect(a.pricingType, ServicePricingType.standard);
      expect(a.minimumAmount, 0);
      expect(a.distanceKm, isNull);
    });

    test('Trolly snapshot round trips', () {
      final a = ActivityModel.fromMap(_activity(
        pricingType: ServicePricingType.trolly,
        minimumAmount: 500,
        distanceKm: 20,
      ).toMap());
      expect(a.pricingType, ServicePricingType.trolly);
      expect(a.minimumAmount, 500);
      expect(a.distanceKm, 20);
      expect(a.extraHours, isNull);
    });

    test('later service edits do not change a saved activity snapshot', () {
      final service = ServiceModel.fromMap({
        'id': 's1',
        'name': 'Trolly',
        'rate': 50,
        'pricingType': ServicePricingType.trolly,
        'minimumAmount': 500,
      });
      final activity = _activity(
        pricingType: service.pricingType,
        minimumAmount: service.minimumAmount,
      );
      service.minimumAmount = 900;
      service.rate = 80;
      expect(activity.minimumAmount, 500);
      expect(activity.rate, 50);
    });
  });

  group('offline projection compatibility', () {
    test('pending patch over cached Trolly activity keeps its snapshot', () {
      final cached = _activity(
        pricingType: ServicePricingType.trolly,
        minimumAmount: 500,
        distanceKm: 20,
      ).toMap();
      final patch = {'status': 'paused', 'duration': 90};
      final merged = ActivityModel.fromMap({...cached, ...patch});
      expect(merged.status, 'paused');
      expect(merged.pricingType, ServicePricingType.trolly);
      expect(merged.minimumAmount, 500);
      expect(merged.distanceKm, 20);
    });

    test('pending service edit over cached service keeps other fields', () {
      final cached = ServiceModel.fromMap({
        'id': 's1',
        'name': 'Day Rent',
        'rate': 300,
        'unit': 'hour',
        'pricingType': ServicePricingType.dayRent,
        'minimumAmount': 500,
      }).toMap();
      final merged = ServiceModel.fromMap({...cached, 'rate': 350});
      expect(merged.rate, 350);
      expect(merged.pricingType, ServicePricingType.dayRent);
      expect(merged.minimumAmount, 500);
    });
  });
}
