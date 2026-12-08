import 'dart:math' as math;

import '../../models/service_model.dart';

/// Pricing modes a service can use. `standard` is the existing time-based
/// rate-per-hour billing and stays the default for every existing service.
class ServicePricingType {
  ServicePricingType._();

  static const standard = 'standard';
  static const trolly = 'trolly';
  static const dayRent = 'dayRent';

  static const List<String> all = [standard, trolly, dayRent];

  static String normalize(String? value) {
    final v = value?.trim();
    return all.contains(v) ? v! : standard;
  }

  static bool isFixedPlusQuantity(String type) =>
      type == trolly || type == dayRent;

  static String label(String type) {
    switch (type) {
      case trolly:
        return 'Trolly';
      case dayRent:
        return 'Day Rent';
      default:
        return 'Standard';
    }
  }

  /// Service form unit that matches the pricing mode.
  static String? unitFor(String type) {
    switch (type) {
      case trolly:
        return 'km';
      case dayRent:
        return 'hour';
      default:
        return null;
    }
  }
}

class ServicePricing {
  ServicePricing._();

  /// Parses a user-entered non-negative number. Empty, invalid, negative or
  /// non-finite input yields null.
  static double? parseNonNegative(String? text) {
    final value = double.tryParse((text ?? '').trim());
    if (value == null || value.isNaN || value.isInfinite || value < 0) {
      return null;
    }
    return value;
  }

  /// Great-circle distance in kilometres between two coordinates.
  static double haversineKm(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const earthRadiusKm = 6371.0088;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(lat2 - lat1);
    final dLon = rad(lon2 - lon1);
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(lat1)) *
            math.cos(rad(lat2)) *
            math.pow(math.sin(dLon / 2), 2);
    return earthRadiusKm * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  /// Manual distance wins when it is a valid number above zero; otherwise
  /// the distance between the captured start and end points is used.
  static double resolveDistanceKm({
    required double? manualKm,
    double? startLat,
    double? startLng,
    double? endLat,
    double? endLng,
  }) {
    if (manualKm != null && manualKm > 0) return manualKm;
    if (startLat == null ||
        startLng == null ||
        endLat == null ||
        endLng == null) {
      return 0;
    }
    return haversineKm(startLat, startLng, endLat, endLng);
  }

  /// minimumAmount + quantity * rate, rounded to whole rupees (app amounts
  /// are integers). Invalid or negative inputs count as zero.
  static int fixedPlusQuantityAmount({
    required int minimumAmount,
    required int rate,
    required double quantity,
  }) {
    final min = minimumAmount < 0 ? 0 : minimumAmount;
    final r = rate < 0 ? 0 : rate;
    final q = (quantity.isNaN || quantity.isInfinite || quantity < 0)
        ? 0.0
        : quantity;
    return (min + q * r).round();
  }

  /// Calculates total activity amount based on pricing mode and inputs.
  static int calculateTotal({
    ServiceModel? service,
    required int rate,
    required int durationSeconds,
    double? manualDistanceKm,
    double? extraHours,
    int? minimumAmount,
    int? ratePerKm,
    int? ratePerHour,
  }) {
    final type = ServicePricingType.normalize(service?.pricingType);

    if (type == ServicePricingType.trolly) {
      final min = minimumAmount ?? service?.minimumAmount ?? 0;
      final perKm = ratePerKm ?? service?.ratePerKm ?? rate;
      final distance = manualDistanceKm ?? 0.0;
      return fixedPlusQuantityAmount(
        minimumAmount: min,
        rate: perKm,
        quantity: distance,
      );
    } else if (type == ServicePricingType.dayRent) {
      final min = minimumAmount ?? service?.minimumAmount ?? 0;
      final perHour = ratePerHour ?? service?.ratePerHour ?? rate;
      final extra = extraHours ?? 0.0;
      return fixedPlusQuantityAmount(
        minimumAmount: min,
        rate: perHour,
        quantity: extra,
      );
    } else {
      return ((durationSeconds / 3600.0) * rate).round();
    }
  }
}
