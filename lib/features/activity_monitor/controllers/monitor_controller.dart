import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:uuid/uuid.dart';

import '../../../features/controllers.dart';
import '../../../models/models.dart';
import '../../../services/services.dart';
import '../../../offline/offline_storage.dart';
import '../../../offline/offline_constants.dart';
import '../../../utils/constants/enums.dart';
import '../../../utils/exceptions/app_exceptions.dart';
import '../../../utils/helper/service_pricing.dart';

class MonitorController extends GetxController {
  static MonitorController get instance => Get.find();

  final firebaseService = FirebaseService();
  final sequenceService = Get.find<SequenceService>();
  final cache = DataCacheService.instance;
  final storage = GetStorage();
  late final TimerController timerController = Get.put(TimerController());

  final vehicleNumber = TextEditingController();
  final vehicleName = TextEditingController();
  final vehicleType = TextEditingController();
  final vehicleOwner = TextEditingController();
  final driver = TextEditingController();
  final supervisor = TextEditingController();

  final customerName = TextEditingController();
  final customerAddress = TextEditingController();
  final customerPhone = TextEditingController();

  final description = TextEditingController();
  final rate = TextEditingController(text: '0');
  final serviceType = TextEditingController();

  // Trolly / Day Rent pricing. [activePricingType] and [_activeMinimumAmount]
  // come from the selected service, or from the activity's own snapshot once
  // an activity is bound, so later service edits never change its amount.
  final distanceKm = TextEditingController();
  final extraHours = TextEditingController();
  final activePricingType = ServicePricingType.standard.obs;
  final calculatedDistanceKm = 0.0.obs;
  final capturedStartLocation = Rxn<ActivityLocationModel>();
  final capturedEndLocation = Rxn<ActivityLocationModel>();
  int _activeMinimumAmount = 0;

  final vehicleCollapsed = true.obs;
  final customerCollapsed = false.obs;
  final isLoading = false.obs;

  final selectedCustomer = Rxn<CustomerModel>();
  // Drives the collapsed "CUSTOMER INFO" summary line. Obx can only track
  // Rx reads made synchronously in its own callback - it can't see
  // TextEditingController changes directly, so this is kept in sync via
  // listeners (see onInit) instead of being computed inline in the UI.
  final customerSummary = ''.obs;
  final selectedVehicle = Rxn<VehicleModel>();
  late final selectedService = Rxn<ServiceModel>();
  final selectedDriver = Rxn<UserModel>();
  final currentActivityId = ''.obs;
  bool get isOnline => liveActivity != null;
  ActivityLocationModel? _capturedStopLocation;
  final _finalizingActivityIds = <String>{};

  bool get isFinalizingActivity => _finalizingActivityIds.isNotEmpty;
  final driverWarning = false.obs;
  bool _isSavingActivity = false;
  bool _saveConfirmationPending = false;
  bool _isFinalizingActivity = false;

  final filteredCustomers = <CustomerModel>[].obs;
  final filteredVehicles = <VehicleModel>[].obs;
  final filteredServices = <ServiceModel>[].obs;
  final supportedServices = <ServiceModel>[].obs;

  final vehicleSearch = TextEditingController();
  final serviceSearch = TextEditingController();

  final showCustomerSuggestions = false.obs;
  final showVehicleSuggestions = false.obs;
  final showServiceSuggestions = false.obs;

  List<CustomerModel> get customers => cache.customers.values.toList();

  List<VehicleModel> get vehicles =>
      cache.vehicles.values.where((vehicle) => vehicle.isActive).toList();

  List<ServiceModel> get services =>
      cache.services.values.where((service) => service.isActive).toList();

  bool get isLoginUserDriver =>
      LoginController.loginUser.hasRole(UserRoles.driver);

  List<UserModel> get driversForVehicle {
    final vehicle = selectedVehicle.value;
    if (vehicle == null) return const [];

    return cache.users.values.where((user) {
      if (!user.hasRole(UserRoles.driver)) return false;
      if (user.hasAllVehicleAccess) return true;
      return user.assignedVehicleIds.contains(vehicle.id);
    }).toList();
  }

  //bool get isCustomerEmpty => customerName.text.trim().isEmpty && phone.text.trim().isEmpty;
  bool get isCustomerEmpty =>
      customerName.text.trim().isEmpty && customerAddress.text.trim().isEmpty;

  ActivityModel? get liveActivity => _liveActivity.value;
  final _liveActivity = Rxn<ActivityModel>();

  bool isActivityStaleLive(ActivityModel activity) {
    if (!activity.isLive) return false;
    final now = DateTime.now().toUtc();
    final lastActive = activity.updatedAt.isAfter(activity.createdAt)
        ? activity.updatedAt
        : (activity.startTime.isAfter(activity.createdAt)
              ? activity.startTime
              : activity.createdAt);

    // 1. Zombie / abandoned activity timeout (> 12 hours old or from a previous day)
    if (now.difference(lastActive.toUtc()) > const Duration(hours: 12)) {
      return true;
    }

    // 2. 2-minute presence timeout for remote clients observing another user's activity
    final currentUserId = LoginController.loginUser.id;
    if (currentUserId.isNotEmpty &&
        activity.createdBy != currentUserId &&
        activity.startedByUserId != currentUserId) {
      if (now.difference(lastActive.toUtc()) > const Duration(minutes: 2)) {
        return true; // Stale remote activity (> 2 minutes without update/heartbeat)
      }
    }
    return false;
  }

  void _updateLiveActivity() {
    final vehicle = selectedVehicle.value;
    if (vehicle == null) {
      _liveActivity.value = null;
      return;
    }

    final matches = cache.activities.values
        .where(
          (a) =>
              a.vehicleId == vehicle.id &&
              a.isLive &&
              !isActivityStaleLive(a) &&
              !_finalizingActivityIds.contains(a.id),
        )
        .toList();

    _liveActivity.value = matches.isEmpty ? null : matches.first;
  }

  bool get isController {
    final activity = liveActivity;
    if (activity == null) return true; // nothing running yet - free to start
    return Authz.canControlActivity(activity);
  }

  bool get isViewOnly => liveActivity != null && !isController;

  String startedByName(ActivityModel activity) =>
      _userName(activity.startedByUserId).isEmpty
      ? '-'
      : _userName(activity.startedByUserId);

  List<String> get recentDescriptions {
    final uniqueDescriptions = <String>{};

    for (final activity in cache.activities.values) {
      final desc = activity.description?.trim();
      if (desc != null && desc.isNotEmpty) {
        uniqueDescriptions.add(desc);
      }
    }

    final list = uniqueDescriptions.toList();
    list.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  final Map<String, Timer> _syncTimers = {};

  void _debouncedSync(String key, Map<String, dynamic> data) {
    final id = currentActivityId.value;
    if (id.isEmpty || !isController) return;

    _syncTimers[key]?.cancel();
    _syncTimers[key] = Timer(const Duration(milliseconds: 600), () {
      _syncActivityFields(data);
    });
  }

  Future<void> _syncActivityFields(Map<String, dynamic> data) async {
    final id = currentActivityId.value;
    if (id.isEmpty || !isController) return;

    data['updatedAt'] = DateTime.now().toUtc().toIso8601String();
    _background('activities', id, data);
  }

  void _background(String path, String id, Map<String, dynamic> data) {
    firebaseService.updateRecord(path, id, data).catchError((Object error) {
      debugPrint(
        'MonitorController background sync [$path/$id]: '
        '${AppException.from(error)}',
      );
      return false;
    });
  }

  @override
  void onInit() {
    super.onInit();
    loadDefaultVehicle();

    rate.addListener(() {
      _recomputeFixedPlusQuantityAmount();
      _debouncedSync('rate', {'rate': _rate});
    });
    distanceKm.addListener(() {
      _recomputeFixedPlusQuantityAmount();
      _debouncedSync('distanceKm', {
        'distanceKm': ServicePricing.parseNonNegative(distanceKm.text),
      });
    });
    extraHours.addListener(() {
      _recomputeFixedPlusQuantityAmount();
      _debouncedSync('extraHours', {
        'extraHours': ServicePricing.parseNonNegative(extraHours.text),
      });
    });
    ever(selectedService, (ServiceModel? service) {
      if (currentActivityId.value.isEmpty) _applyServicePricing(service);
    });
    ever(cache.activities, (_) {
      if (activePricingType.value == ServicePricingType.trolly) {
        _recomputeFixedPlusQuantityAmount();
      }
    });
    description.addListener(
      () => _debouncedSync('description', {
        'description': description.text.trim().isEmpty
            ? null
            : description.text.trim(),
      }),
    );
    customerName.addListener(onCustomerChanged);
    customerPhone.addListener(onCustomerChanged);

    customerName.addListener(_updateCustomerSummary);
    customerPhone.addListener(_updateCustomerSummary);
    ever(selectedCustomer, (_) => _updateCustomerSummary());
    _updateCustomerSummary();

    ever(cache.activities, (_) => _onActivitiesCacheChanged());
    ever(cache.vehicles, (_) => _onSelectedVehicleCacheChanged());
    ever(cache.services, (_) => _updateSupportedServices());
    ever(selectedVehicle, (_) => _updateSupportedServices());
    ever(cache.activities, (_) => _updateLiveActivity());
    ever(selectedVehicle, (_) => _updateLiveActivity());
    ever(currentActivityId, (_) => _updateLiveActivity());
    _updateLiveActivity();
  }

  static bool isServiceSupportedByVehicle(ServiceModel service, VehicleModel vehicle) {
    if (vehicle.supportServiceIds.contains(service.id)) return true;
    final sType = service.vehicleType.trim().toLowerCase();
    if (sType == 'all' || sType.isEmpty) return true;
    final vType = vehicle.vehicleType.trim().toLowerCase();
    return vType.isNotEmpty && sType == vType;
  }

  void _updateSupportedServices() {
    final vehicle = selectedVehicle.value;
    if (vehicle == null) {
      supportedServices.clear();
      return;
    }

    final seenIds = <String>{};
    final supported = <ServiceModel>[];

    final activeService = selectedService.value;
    if (activeService != null && activeService.id.isNotEmpty) {
      seenIds.add(activeService.id);
      supported.add(activeService);
    }

    for (final s in services) {
      if (s.id.isNotEmpty &&
          !seenIds.contains(s.id) &&
          MonitorController.isServiceSupportedByVehicle(s, vehicle)) {
        seenIds.add(s.id);
        supported.add(s);
      }
    }

    supportedServices.assignAll(supported);
  }

  void _onSelectedVehicleCacheChanged() {
    final selected = selectedVehicle.value;
    if (selected == null || liveActivity != null) return;

    final latest = cache.vehicles[selected.id];
    if (latest == null) return;

    final driverChanged = latest.driverId != selected.driverId;
    final serviceChanged = latest.serviceId != selected.serviceId;
    if (!driverChanged && !serviceChanged) return;

    selectedVehicle.value = latest;

    final savedDriver = latest.driverId == null
        ? null
        : cache.users[latest.driverId];
    selectedDriver.value = savedDriver;
    driver.text = savedDriver?.fullname ?? '';

    final savedService = latest.serviceId == null
        ? null
        : cache.services[latest.serviceId];
    selectedService.value = savedService;
    serviceType.text = savedService?.name ?? '';
    serviceSearch.text = savedService?.name ?? '';
    rate.text = savedService?.rate.toStringAsFixed(0) ?? '0';
  }

  void _onActivitiesCacheChanged() {
    final vehicle = selectedVehicle.value;
    if (vehicle == null) return;

    final matches = cache.activities.values
        .where(
          (a) =>
              a.vehicleId == vehicle.id &&
              a.isLive &&
              !isActivityStaleLive(a) &&
              !_finalizingActivityIds.contains(a.id),
        )
        .toList();
    final live = matches.isEmpty ? null : matches.first;

    if (live == null) {
      if (currentActivityId.value.isEmpty) {
        return;
      }

      final cachedCurrent = cache.activities[currentActivityId.value];

      // Do NOT clear currentActivityId or wipe form while user is reviewing stopped activity or confirming dialog
      if (cachedCurrent != null &&
          !cachedCurrent.isLive &&
          !_isFinalizingActivity &&
          !_saveConfirmationPending &&
          timerController.state.value == TimerState.stopped) {
        return;
      }

      if (cachedCurrent != null &&
          !cachedCurrent.isLive &&
          !_isFinalizingActivity) {
        currentActivityId.value = '';
        timerController.reset();
        resetForm();
      }

      return;
    }

    final boundActivity = cache.activities[currentActivityId.value];
    final needsBind =
        currentActivityId.value != live.id ||
        !isController ||
        boundActivity == null ||
        boundActivity.status != live.status ||
        boundActivity.duration != live.duration ||
        boundActivity.customerId != selectedCustomer.value?.id ||
        boundActivity.serviceId != selectedService.value?.id ||
        boundActivity.rate != _rate ||
        boundActivity.description != description.text;

    if (needsBind) {
      _bindToLiveActivity(live);
    }
  }

  String _userName(String? userId) {
    if (userId == null || userId.isEmpty) return '';
    return cache.users[userId]?.fullname ?? '';
  }

  void loadDefaultVehicle() {
    final user = LoginController.loginUser;

    final assignedIds = user.assignedVehicleIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList();

    if (assignedIds.isEmpty && !user.hasAllVehicleAccess) {
      clearVehicle();
      return;
    }

    VehicleModel? targetVehicle;

    // 1. Check recentVehicleIds from user profile first
    final recentId = user.recentVehicleIds?.trim();
    if (recentId != null && recentId.isNotEmpty) {
      final cached = cache.vehicles[recentId];
      final hasAccess =
          user.hasAllVehicleAccess ||
          user.id == cached?.ownerId ||
          assignedIds.contains(recentId);

      if (cached != null && hasAccess && cached.isActive) {
        targetVehicle = cached;
      }
    }

    // 2. Check local storage if not in profile
    if (targetVehicle == null) {
      final savedData = storage.read('default_vehicle_${user.id}');
      if (savedData != null) {
        try {
          final stored = VehicleModel.fromMap(
            Map<String, dynamic>.from(savedData),
          );
          final cached = cache.vehicles[stored.id] ?? stored;
          final hasAccess =
              user.hasAllVehicleAccess ||
              user.id == cached.ownerId ||
              assignedIds.contains(cached.id);
          if (cached.id.isNotEmpty && hasAccess && cached.isActive) {
            targetVehicle = cached;
          }
        } catch (_) {}
      }
    }

    // 3. Fallback: First assigned vehicle
    if (targetVehicle == null) {
      final matchingVehicles = cache.vehicles.values.where(
        (v) => v.isActive && assignedIds.contains(v.id),
      );
      targetVehicle = matchingVehicles.isEmpty ? null : matchingVehicles.first;
    }

    if (targetVehicle == null) {
      clearVehicle();
      return;
    }

    selectVehicle(targetVehicle);

    storage.write('default_vehicle_${user.id}', targetVehicle.toMap());
  }

  void resetForm() {
    customerName.clear();
    customerAddress.clear();
    customerPhone.clear();
    //description.clear();

    selectedCustomer.value = null;
    //selectedDriver.value = null;
    //driver.clear();
    driverWarning.value = false;
    filteredCustomers.clear();
    customerCollapsed.value = false;
    currentActivityId.value = '';
    _liveActivity.value = null;
    capturedStartLocation.value = null;
    capturedEndLocation.value = null;

    final currentVehicle = selectedVehicle.value;
    if (currentVehicle != null) {
      _updateSupportedServices();

      final serviceId = currentVehicle.serviceId;
      if (serviceId != null && serviceId.isNotEmpty) {
        final s = cache.services[serviceId];
        if (s != null) {
          selectedService.value = s;
          serviceType.text = s.name;
          serviceSearch.text = s.name;
          rate.text = s.rate.toStringAsFixed(0);
        }
      }
    } else {
      loadDefaultVehicle();
    }
  }

  void clearVehicle() {
    selectedVehicle.value = null;
    selectedService.value = null;
    selectedDriver.value = null;
    driverWarning.value = false;

    vehicleNumber.clear();
    vehicleName.clear();
    vehicleOwner.clear();
    driver.clear();
    //supervisor.clear();

    serviceType.clear();
    rate.text = '0';

    customerName.clear();
    customerPhone.clear();
    customerAddress.clear();
    selectedCustomer.value = null;

    filteredVehicles.clear();
    filteredServices.clear();
  }

  void onSearchCustomer(String query) {
    final value = query.trim().toLowerCase();

    if (value.length < 2) {
      filteredCustomers.clear();
      showCustomerSuggestions.value = false;
      return;
    }

    filteredCustomers.assignAll(
      customers.where(
        (customer) =>
            customer.name.toLowerCase().contains(value) ||
            customer.phone!.contains(value),
      ),
    );
    showCustomerSuggestions.value = filteredCustomers.isNotEmpty;
  }

  void onSearchVehicle(String query) {
    final value = query.trim().toLowerCase();
    showVehicleSuggestions.value = true;
    if (value.isEmpty) {
      filteredVehicles.assignAll(vehicles);
      return;
    }
    filteredVehicles.assignAll(
      vehicles.where(
        (vehicle) =>
            vehicle.number.toLowerCase().contains(value) ||
            vehicle.name.toLowerCase().contains(value),
      ),
    );
  }

  void onSearchService(String query) {
    final vehicle = selectedVehicle.value;
    if (vehicle == null) {
      filteredServices.clear();
      showServiceSuggestions.value = false;
      return;
    }
    final value = query.trim().toLowerCase();
    showServiceSuggestions.value = true;
    final matchingServices = services.where(
      (service) => MonitorController.isServiceSupportedByVehicle(service, vehicle),
    );
    if (value.isEmpty) {
      filteredServices.assignAll(matchingServices);
      return;
    }
    filteredServices.assignAll(
      matchingServices.where(
        (service) =>
            service.name.toLowerCase().contains(value) ||
            service.description.toLowerCase().contains(value),
      ),
    );
  }

  void openVehicleSearch() {
    vehicleSearch.text = '';
    onSearchVehicle('');
  }

  void openServiceSearch() {
    serviceSearch.text = '';
    onSearchService('');
  }

  void closeCustomerSuggestions() {
    showCustomerSuggestions.value = false;
    filteredCustomers.clear();
  }

  void closeVehicleSuggestions() {
    showVehicleSuggestions.value = false;
    filteredVehicles.clear();
  }

  void closeServiceSuggestions() {
    showServiceSuggestions.value = false;
    filteredServices.clear();
  }

  void selectCustomer(CustomerModel customer) {
    selectedCustomer.value = customer;
    customerName.text = customer.name;
    customerAddress.text = customer.address;
    customerPhone.text = customer.phone!;
    closeCustomerSuggestions();
    customerCollapsed.value = true;

    _syncCustomer();
  }

  void selectVehicle(VehicleModel vehicle) {
    final resolvedVehicle = cache.vehicles[vehicle.id] ?? vehicle;
    selectedVehicle.value = resolvedVehicle;

    vehicleNumber.text = resolvedVehicle.number;
    vehicleName.text = resolvedVehicle.name;
    vehicleType.text = resolvedVehicle.vehicleType;
    vehicleOwner.text = _userName(resolvedVehicle.ownerId);

    final savedDriver = resolvedVehicle.driverId == null
        ? null
        : cache.users[resolvedVehicle.driverId];
    selectedDriver.value = savedDriver;
    driver.text = savedDriver?.fullname ?? '';

    final savedService = resolvedVehicle.serviceId == null
        ? null
        : cache.services[resolvedVehicle.serviceId];
    selectedService.value = savedService;
    serviceType.text = savedService?.name ?? '';
    serviceSearch.text = savedService?.name ?? '';
    rate.text = savedService?.rate.toStringAsFixed(0) ?? '0';

    // Populate supported services for this vehicle.
    _updateSupportedServices();

    closeVehicleSuggestions();
    closeServiceSuggestions();
    vehicleCollapsed.value = true;

    final liveMatches = cache.activities.values
        .where(
          (a) =>
              a.vehicleId == resolvedVehicle.id &&
              a.isLive &&
              !isActivityStaleLive(a),
        )
        .toList();
    final live = liveMatches.isEmpty ? null : liveMatches.first;

    if (live != null) {
      _bindToLiveActivity(live);
      return;
    }

    currentActivityId.value = '';
    driverWarning.value = false;
    supervisor.clear();
    description.clear();

    customerName.clear();
    customerPhone.clear();
    customerAddress.clear();
    selectedCustomer.value = null;
  }

  void loadActivity(ActivityModel activity) {
    final vehicle = cache.vehicles[activity.vehicleId];
    if (vehicle != null) {
      selectVehicle(vehicle);
    }
    _bindToLiveActivity(activity);
  }

  void _bindToLiveActivity(ActivityModel activity) {
    currentActivityId.value = activity.id;

    driver.text = _userName(activity.driverId);
    selectedDriver.value = cache.users[activity.driverId];
    supervisor.text = _userName(activity.supervisorId);

    final service = cache.services[activity.serviceId];
    selectedService.value = service;
    serviceType.text = service?.name ?? '';
    serviceSearch.text = service?.name ?? '';
    rate.text = activity.rate.toStringAsFixed(0);

    description.text = activity.description ?? '';

    final customer = cache.customers[activity.customerId];
    if (customer != null) {
      selectedCustomer.value = customer;
      customerName.text = customer.name;
      customerPhone.text = customer.phone!;
    }

    timerController.rehydrate(
      startTime: activity.startTime,
      accumulated: Duration(seconds: activity.duration),
      runningSince: activity.status == ActivityStatus.running
          ? (activity.resumeTime ?? activity.startTime)
          : null,
    );
    activePricingType.value = ServicePricingType.normalize(activity.pricingType);
    _activeMinimumAmount = activity.minimumAmount;
    final distanceText = activity.distanceKm == null
        ? ''
        : _formatQuantity(activity.distanceKm!);
    if (distanceKm.text != distanceText) distanceKm.text = distanceText;
    final extraText =
        activity.extraHours == null ? '' : _formatQuantity(activity.extraHours!);
    if (extraHours.text != extraText) extraHours.text = extraText;
    _recomputeAmount();
  }

  static String _formatQuantity(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toString();

  void _applyServicePricing(ServiceModel? service) {
    activePricingType.value =
        ServicePricingType.normalize(service?.pricingType);
    _activeMinimumAmount = service?.minimumAmount ?? 0;
    _recomputeFixedPlusQuantityAmount();
  }

  bool get _usesFixedPlusQuantity =>
      ServicePricingType.isFixedPlusQuantity(activePricingType.value);

  ActivityLocationModel? get startLocationPoint {
    final id = currentActivityId.value;
    return capturedStartLocation.value ??
        (liveActivity ?? (id.isEmpty ? null : cache.activities[id]))
            ?.startLocation;
  }

  ActivityLocationModel? get endLocationPoint {
    final id = currentActivityId.value;
    return capturedEndLocation.value ??
        (id.isEmpty ? null : cache.activities[id]?.stopLocation);
  }

  ActivityLocationModel? get _startLocationPoint => startLocationPoint;
  ActivityLocationModel? get _endLocationPoint => endLocationPoint;

  void setStartLocation(ActivityLocationModel? location) {
    capturedStartLocation.value = location;
    final id = currentActivityId.value;
    if (id.isNotEmpty) {
      final act = cache.activities[id];
      if (act != null) {
        act.startLocation = location;
        cache.activities.refresh();
      }
    }
    _recomputeFixedPlusQuantityAmount();
  }

  void setEndLocation(ActivityLocationModel? location) {
    _capturedStopLocation = location;
    capturedEndLocation.value = location;
    final id = currentActivityId.value;
    if (id.isNotEmpty) {
      final act = cache.activities[id];
      if (act != null) {
        act.stopLocation = location;
        cache.activities.refresh();
      }
    }
    _recomputeFixedPlusQuantityAmount();
  }

  /// Distance used for Trolly pricing: a valid manual value wins, otherwise
  /// the distance between the captured start and end locations.
  double get _pricingDistanceKm {
    final start = _startLocationPoint;
    final end = _endLocationPoint;
    return ServicePricing.resolveDistanceKm(
      manualKm: ServicePricing.parseNonNegative(distanceKm.text),
      startLat: start?.latitude,
      startLng: start?.longitude,
      endLat: end?.latitude,
      endLng: end?.longitude,
    );
  }

  double get _pricingExtraHours =>
      ServicePricing.parseNonNegative(extraHours.text) ?? 0;

  /// Recomputes the Trolly / Day Rent amount only; a no-op for standard
  /// services so their timer-based amount is untouched.
  void _recomputeFixedPlusQuantityAmount() {
    if (!_usesFixedPlusQuantity) return;
    if (timerController.state.value == TimerState.initial) return;

    final isTrolly = activePricingType.value == ServicePricingType.trolly;
    if (isTrolly) {
      final start = _startLocationPoint;
      final end = _endLocationPoint;
      calculatedDistanceKm.value = (start == null || end == null)
          ? 0
          : ServicePricing.haversineKm(
              start.latitude, start.longitude, end.latitude, end.longitude);
    }

    timerController.amount.value = ServicePricing.fixedPlusQuantityAmount(
      minimumAmount: _activeMinimumAmount,
      rate: _rate,
      quantity: isTrolly ? _pricingDistanceKm : _pricingExtraHours,
    ).toDouble();
  }

  /// Single entry point for amount calculation. Standard services keep the
  /// existing time-based calculation.
  void _recomputeAmount() {
    if (_usesFixedPlusQuantity) {
      _recomputeFixedPlusQuantityAmount();
    } else {
      timerController.computeAmount(_rate);
    }
  }

  void selectService(ServiceModel service) {
    if (liveActivity != null && !isController) return;
    if (!_canUpdateVehicleAssignment) {
      showMessage(
        'Not allowed',
        'You do not have permission to update vehicle service.',
      );
      return;
    }

    selectedService.value = service;
    serviceType.text = service.name;
    serviceSearch.text = service.name;
    rate.text = service.rate.toStringAsFixed(0);

    closeServiceSuggestions();
    _applyServicePricing(service);
    _recomputeAmount();

    final vehicle = selectedVehicle.value;
    if (vehicle != null) {
      vehicle.serviceId = service.id;
      storage.write('default_vehicle', vehicle.toMap());
      cache.vehicles[vehicle.id]?.serviceId = service.id;
      _background('vehicles', vehicle.id, {'serviceId': service.id});
    }

    _syncNow({
      'serviceId': service.id,
      'rate': service.rate,
      'pricingType': activePricingType.value,
      'minimumAmount': _activeMinimumAmount,
    });
  }

  void selectDriver(UserModel user) {
    if (liveActivity != null && !isController) return;
    if (!_canUpdateVehicleAssignment) {
      showMessage(
        'Not allowed',
        'You do not have permission to update vehicle driver.',
      );
      return;
    }

    selectedDriver.value = user;
    driver.text = user.fullname;
    driverWarning.value = false;

    final vehicle = selectedVehicle.value;
    if (vehicle != null && vehicle.driverId != user.id) {
      vehicle.driverId = user.id;
      cache.vehicles[vehicle.id] = vehicle;
      storage.write('default_vehicle', vehicle.toMap());
      _background('vehicles', vehicle.id, {'driverId': user.id});
    }

    _syncNow({'driverId': user.id});
  }

  bool get _canUpdateVehicleAssignment =>
      Authz.can(Permissions.vehicleEdit) ||
      Authz.can(Permissions.activityEdit) ||
      Authz.can(Permissions.activityStart);

  /// Same as [_debouncedSync] but fires immediately - used for discrete
  /// picks (service/driver/customer) rather than free-text typing.
  void _syncNow(Map<String, dynamic> data) {
    final id = currentActivityId.value;
    if (id.isEmpty || !isController) return;

    for (final timer in _syncTimers.values) {
      timer.cancel();
    }
    _syncActivityFields(data);
  }

  /// Enforces: sync the customer onto the live activity ONLY when there's
  /// a resolved customer id AND the name field is actually populated;
  /// otherwise the activity's customerId is cleared back to null.
  void _syncCustomer() {
    final customer = selectedCustomer.value;
    final hasValidCustomer =
        customer != null &&
        customer.id.isNotEmpty &&
        customerName.text.trim().isNotEmpty;

    _debouncedSync('customer', {
      'customerId': hasValidCustomer ? customer.id : null,
    });
  }

  void onCustomerChanged() {
    final selected = selectedCustomer.value;
    // Only invalidate the match if the text actually diverged from the
    // selected customer's name/phone - guards against this firing when we
    // set customerName.text/phone.text programmatically (e.g.
    // selectCustomer, _bindToLiveActivity) right after also setting
    // selectedCustomer.value, which would otherwise immediately null it
    // back out. Phone is checked too since saveCustomer() dedupes
    // customers by phone, not name - editing just the phone after picking
    // an existing customer must also be treated as a different customer.
    if (selected != null &&
        (customerName.text.trim() != selected.name.trim() ||
            customerPhone.text.trim() != selected.phone!.trim())) {
      selectedCustomer.value = null;
    }
    _syncCustomer();
  }

  /// Recomputes the collapsed "CUSTOMER INFO" summary line. Falls back to
  /// whatever is currently typed when no customer is selected yet, so the
  /// summary reflects a brand-new customer's details live, not just an
  /// existing one picked from suggestions.
  void _updateCustomerSummary() {
    final selected = selectedCustomer.value;
    final name = selected?.name ?? customerName.text;
    final subtitle = selected?.uId ?? customerPhone.text;

    customerSummary.value = '$subtitle \n${name.padRight(20)}';
  }

  void startActivity() {
    if (!_requirePermission(Permissions.activityStart)) return;

    final vehicle = selectedVehicle.value;

    if (vehicle == null) {
      showMessage('Warning', 'Please select a vehicle first.');
      vehicleCollapsed.value = false;
      return;
    }

    if (!Authz.canViewVehicle(vehicle)) {
      showMessage('Not allowed', "You don't have access to this record.");
      return;
    }

    if (liveActivity != null) {
      showMessage(
        'Vehicle in use',
        '${startedByName(liveActivity!)} has already started an activity '
            'on this vehicle.',
      );
      return;
    }

    if (selectedService.value == null) {
      showMessage('Warning', 'Please select a service first.');
      return;
    }

    if (selectedDriver.value == null) {
      driverWarning.value = true;
      showMessage(
        'Driver required',
        'Please select a driver before starting the activity.',
      );
      /*return;
    }

    if (selectedCustomer.value == null && (customerName.text.trim().isEmpty || address.text.trim().isEmpty)) {
      customerCollapsed.value = false;
      showMessage('Customer Required', 'Please enter Customer Name and Address.');*/
      return;
    }

    _confirmDialog(
      title: 'Start Activity?',
      message:
          'Please confirm the activity details before starting:\n\n'
          'Vehicle: ${vehicleNumber.text}\n'
          'Driver: ${selectedDriver.value?.fullname ?? '-'}\n'
          'Supervisor: ${LoginController.loginUser.fullname}\n'
          'Service: ${selectedService.value?.name ?? '-'}',
      confirmLabel: 'Start',
    ).then((confirmed) {
      if (confirmed != true) {
        return;
      }
      _startConfirmed();
    });
  }

  Future<void> _startConfirmed() async {
    debugPrint(
      '[ACTIVITY_START_REQUESTED] Starting activity confirmation flow.',
    );

    if (_isSavingActivity ||
        currentActivityId.value.isNotEmpty ||
        liveActivity != null) {
      debugPrint(
        '[ACTIVITY_START_REQUESTED] Blocked: activity already running or saving.',
      );
      return;
    }

    final vehicle = selectedVehicle.value;
    final service = selectedService.value;
    if (vehicle == null || service == null) {
      debugPrint(
        '[ACTIVITY_START_REQUESTED] Blocked: vehicle or service is null.',
      );
      return;
    }

    _isSavingActivity = true;
    debugPrint(
      '[ACTIVITY_VALIDATION_SUCCESS] Vehicle=${vehicle.number} Service=${service.name}',
    );

    // Resolve (or create) the customer BEFORE the activity is built
    final customerIdsBeforeSave = cache.customers.keys.toSet();
    CustomerModel? customer;

    try {
      if (!isCustomerEmpty) {
        customer = await saveCustomer();
      }
    } catch (error) {
      _isSavingActivity = false;
      debugPrint('MonitorController.startActivity (customer): $error');
      showMessage('Error', AppException.messageOf(error));
      return;
    }

    final customerIsNewlyCreated =
        customer != null && !customerIdsBeforeSave.contains(customer.id);

    final id = const Uuid().v4();
    final String activityUId;

    try {
      activityUId = await sequenceService.generateActivityUid(
        serviceType: service.name,
        vehicleUId: vehicle.uId,
      );
      debugPrint('[ACTIVITY_UID_GENERATED] id=$id activityUId=$activityUId');
    } catch (error) {
      _isSavingActivity = false;
      if (customerIsNewlyCreated) {
        await _rollbackNewCustomer(customer);
      }
      debugPrint('MonitorController.startActivity (sequence): $error');
      showMessage('Error', AppException.messageOf(error));
      return;
    }

    final now = DateTime.now();

    final activity = ActivityModel(
      id: id,
      uId: activityUId,
      customerId: customer?.id ?? '',
      vehicleId: vehicle.id,
      serviceId: service.id,
      driverId: selectedDriver.value?.id,
      supervisorId: LoginController.loginUser.id,
      startedByUserId: LoginController.loginUser.id,
      monitorBy: LoginController.loginUser.id,
      startTime: now,
      endTime: now,
      duration: 0,
      rate: _rate,
      amount: 0,
      pricingType: activePricingType.value,
      minimumAmount: _activeMinimumAmount,
      distanceKm: ServicePricing.parseNonNegative(distanceKm.text),
      extraHours: ServicePricing.parseNonNegative(extraHours.text),
      status: ActivityStatus.running,
      createdBy: LoginController.loginUser.id,
      createdAt: now,
      updatedAt: now,
    );

    // Save directly into local Sembast offline database. A failed save aborts
    // the start: nothing is cached, no timer runs, no activity is shown.
    debugPrint(
      '[ACTIVITY_LOCAL_SAVE_STARTED] id=$id workspace=${LoginController.loginUser.id}',
    );
    try {
      OfflineStorage.requireAvailable();
      final scope = OfflineStorage.currentScope(vehicleId: vehicle.id);
      await OfflineStorage.instance.localRecords.saveRecord(
        scope,
        entityType: 'activities',
        recordId: id,
        data: activity.toMap(),
        isNew: true,
      );
      debugPrint('[ACTIVITY_LOCAL_SAVE_SUCCESS] id=$id saved to Sembast.');
      debugPrint(
        '[ACTIVITY_SYNC_QUEUE_INSERTED] id=$id enqueued in sync queue.',
      );
    } catch (e) {
      debugPrint('[ACTIVITY_LOCAL_SAVE_FAILED] id=$id error: $e');
      _isSavingActivity = false;
      if (customerIsNewlyCreated) {
        await _rollbackNewCustomer(customer);
      }
      showMessage('Error', AppException.messageOf(e));
      return;
    }

    // Immediately put in DataCacheService cache so liveActivity is non-null instantly
    cache.activities[id] = activity;
    cache.activities.refresh();
    _updateLiveActivity();

    // Only now that the activity is confirmed persisted do we commit local
    // state and start the visible timer immediately.
    currentActivityId.value = id;
    _isSavingActivity = false;
    debugPrint('[ACTIVITY_MONITOR_STATE_UPDATED] id=$id active activity set.');

    _captureStartLocationInBackground(id);
    await _markVehicleActive();

    timerController.start();
    if (_usesFixedPlusQuantity) _recomputeFixedPlusQuantityAmount();
    debugPrint('[ACTIVITY_TIMER_STARTED] id=$id timer started running.');
    supervisor.text = LoginController.loginUser.fullname;
    timerController.start();

    // Capture GPS Start Location asynchronously while activity is running.
    // The activity start / timer calculation is NOT blocked or stopped.
    _captureStartLocationInBackground(id);

    await AuditService.instance.log(
      action: 'activity_started',
      performedBy: LoginController.loginUser.id,
      targetRecordId: id,
      newValue: {'status': ActivityStatus.running, 'vehicleId': vehicle.id},
    );

    await _markVehicleActive();
  }

  void _captureStartLocationInBackground(String activityId) {
    LocationService.instance
        .captureStartLocationWithRetry()
        .then((startLoc) {
          if (startLoc != null) {
            LocationService.instance.saveStartLocation(activityId, startLoc);
            final activity = cache.activities[activityId];
            if (activity != null) {
              activity.startLocation = startLoc;
              cache.activities[activityId] = activity;
              cache.activities.refresh();
            }
          }
        })
        .catchError((error) {
          debugPrint(
            'MonitorController background start location notice: $error',
          );
        });
  }

  Future<void> _markVehicleActive() async {
    final vehicle = selectedVehicle.value;
    final driverUser = selectedDriver.value;
    if (vehicle == null) return;

    // driverId is now the vehicle's persistent default driver assignment.
    // supervisorId remains the volatile current-activity assignment.
    vehicle.driverId = driverUser?.id ?? vehicle.driverId;
    vehicle.supervisorId = LoginController.loginUser.id;

    final updates = <String, dynamic>{
      'supervisorId': LoginController.loginUser.id,
    };
    if (driverUser != null) {
      updates['driverId'] = driverUser.id;
      storage.write('default_vehicle', vehicle.toMap());
    }

    try {
      await firebaseService.updateRecord('vehicles', vehicle.id, updates);
    } catch (error) {
      debugPrint(
        'MonitorController._markVehicleActive: ${AppException.from(error)}',
      );
    }
  }

  /// Clears only the volatile activity assignment. The vehicle's persistent
  /// driverId and serviceId must survive after an activity ends.
  Future<void> _clearVehicleActive() async {
    final vehicle = selectedVehicle.value;
    if (vehicle == null || vehicle.supervisorId == null) return;

    vehicle.supervisorId = null;

    try {
      await firebaseService.updateRecord('vehicles', vehicle.id, {
        'supervisorId': null,
      });
    } catch (error) {
      debugPrint(
        'MonitorController._clearVehicleActive: ${AppException.from(error)}',
      );
    }
  }

  /// Simple Yes/No confirmation dialog. Returns true only if the user
  /// explicitly confirms - used before starting, saving, or resetting an
  /// activity so a mis-touch never silently starts/saves/wipes an activity.
  Future<bool?> _confirmDialog({
    required String title,
    required String message,
    String confirmLabel = 'Confirm',
  }) {
    return Get.dialog<bool>(
      AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Get.back(result: true),
            child: Text(confirmLabel),
          ),
        ],
      ),
      barrierDismissible: false,
    );
  }

  /// True if this device may act on the running/paused activity, showing a
  /// consistent "no permission" message otherwise (defense in depth - the
  /// UI should already hide these actions from a non-controller).
  /// Privilege guard for the activity operations. Record-level ownership is
  /// checked separately by [_requireControl].
  bool _requirePermission(String permission) {
    try {
      Authz.requirePermission(permission);
      return true;
    } on AppException catch (e) {
      showMessage('Not allowed', e.message);
      return false;
    }
  }

  bool _requireControl() {
    final activity = liveActivity;
    if (activity == null) return true; // no live activity - normal flow
    if (Authz.canControlActivity(activity)) return true;

    showMessage(
      'Not allowed',
      "You don't have permission to perform this action. Only "
          '${startedByName(activity)} can control this activity.',
    );
    return false;
  }

  /// Confirms with the user before discarding/cancelling the current
  /// activity. If nothing has been persisted yet (Start was never pressed)
  /// this just clears the local form; otherwise it cancels the live
  /// activity record so every viewer sees it end.
  Future<void> confirmReset() async {
    debugPrint('[ACTIVITY_RESET_REQUESTED] id=${currentActivityId.value}');
    final hasLiveRecord = currentActivityId.value.isNotEmpty;

    if (hasLiveRecord) {
      final activity = cache.activities[currentActivityId.value];
      if (activity != null) {
        if (!Authz.canControlActivity(activity) &&
            !Authz.can(Permissions.activityCancel)) {
          showMessage(
            'Not allowed',
            'You do not have permission to cancel this activity.',
          );
          return;
        }
      }
    } else {
      if (!Authz.can(Permissions.activityCancel) &&
          !Authz.can(Permissions.activityStart) &&
          !Authz.can(Permissions.activityEdit)) {
        showMessage(
          'Not allowed',
          'You do not have permission to reset activity.',
        );
        return;
      }
    }

    if (!_requireControl()) return;

    _saveConfirmationPending = true;
    final confirmed = await _confirmDialog(
      title: hasLiveRecord ? 'Cancel Activity?' : 'Reset Activity?',
      message: hasLiveRecord
          ? 'This will cancel the running activity for every viewer. Continue?'
          : 'This will discard the current activity data. Continue?',
      confirmLabel: hasLiveRecord ? 'Cancel Activity' : 'Reset',
    );
    _saveConfirmationPending = false;

    if (confirmed != true) {
      debugPrint('[ACTIVITY_RESET_CANCEL]');
      return;
    }

    debugPrint('[ACTIVITY_RESET_CONFIRM]');
    debugPrint('[ACTIVITY_RESET_EXECUTION_STARTED]');

    _isFinalizingActivity = hasLiveRecord;
    final id = hasLiveRecord ? currentActivityId.value : null;
    var resetAborted = false;

    try {
      if (id != null && id.isNotEmpty) {
        _finalizingActivityIds.add(id);

        final cancelData = {
          'status': ActivityStatus.cancelled,
          'cancelledBy': LoginController.loginUser.id,
          'cancelledAt': DateTime.now().toUtc().toIso8601String(),
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        };

        debugPrint('[ACTIVITY_RESET_LOCAL_WRITE_STARTED]');
        try {
          OfflineStorage.requireAvailable();
          final scope = OfflineStorage.currentScope(
            vehicleId: selectedVehicle.value?.id ?? '',
          );
          await OfflineStorage.instance.localRecords.saveRecord(
            scope,
            entityType: SyncEntity.activity,
            recordId: id,
            data: cancelData,
            isNew: false,
          );
          debugPrint('[ACTIVITY_RESET_LOCAL_WRITE_SUCCESS]');
          debugPrint('[ACTIVITY_RESET_QUEUE_CREATED]');
        } catch (e) {
          debugPrint('[ACTIVITY_RESET_LOCAL_WRITE_FAILED] error=$e');
          debugPrint('MonitorController confirmReset local save failed: $e');
          resetAborted = true;
          showMessage(
            'Error',
            'The activity was not cancelled. ${AppException.messageOf(e)}',
          );
          return;
        }

        if (cache.activities.containsKey(id)) {
          cache.activities[id]!.status = ActivityStatus.cancelled;
          cache.activities.refresh();
        }

        await AuditService.instance.log(
          action: 'activity_cancelled',
          performedBy: LoginController.loginUser.id,
          targetRecordId: id,
          oldValue: {'status': ActivityStatus.running},
          newValue: {'status': ActivityStatus.cancelled},
        );
      }
      debugPrint('[ACTIVITY_RESET_COMPLETED]');
      showMessage(
        'Reset Complete',
        hasLiveRecord
            ? 'Activity has been cancelled.'
            : 'Activity form has been reset.',
      );
    } catch (e) {
      debugPrint('[ACTIVITY_RESET_FAILED] error=$e');
    } finally {
      if (id != null && id.isNotEmpty) {
        _finalizingActivityIds.remove(id);
      }
      if (!resetAborted) {
        currentActivityId.value = '';
        timerController.reset();
        resetForm();
      }
      _isFinalizingActivity = false;
      _updateLiveActivity();

      if (!resetAborted) {
        for (final timer in _syncTimers.values) {
          timer.cancel();
        }
        _syncTimers.clear();
      }
    }
  }

  void pauseActivity() {
    if (!_requireControl()) return;

    timerController.pause();
    _recomputeAmount();

    final id = currentActivityId.value;
    if (id.isEmpty) return;

    _background('activities', id, {
      'status': ActivityStatus.paused,
      'pauseTime': DateTime.now().toUtc().toIso8601String(),
      'duration': timerController.durationSeconds,
      'amount': timerController.amount.value,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    });

    AuditService.instance.log(
      action: 'activity_paused',
      performedBy: LoginController.loginUser.id,
      targetRecordId: id,
      oldValue: {'status': ActivityStatus.running},
      newValue: {'status': ActivityStatus.paused},
    );
  }

  void resumeActivity() {
    if (!_requireControl()) return;

    timerController.resume();

    final id = currentActivityId.value;
    if (id.isEmpty) return;

    _background('activities', id, {
      'status': ActivityStatus.running,
      'resumeTime': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    });

    AuditService.instance.log(
      action: 'activity_resumed',
      performedBy: LoginController.loginUser.id,
      targetRecordId: id,
      oldValue: {'status': ActivityStatus.paused},
      newValue: {'status': ActivityStatus.running},
    );
  }

  void stopActivity() {
    debugPrint('[ACTIVITY_STOP_REQUESTED] id=${currentActivityId.value}');
    if (!_requireControl()) return;

    timerController.stop();
    _recomputeAmount();

    // Track Stop Location IMMEDIATELY when Stop button is pressed
    _setCapturedStopLocation(null);
    LocationService.instance
        .captureCurrentLocation()
        .then((stopLoc) {
          _setCapturedStopLocation(stopLoc);
          if (timerController.state.value == TimerState.stopped) {
            _recomputeFixedPlusQuantityAmount();
          }
        })
        .catchError((error) {
          debugPrint('MonitorController stop location capture error: $error');
        });
  }

  void _setCapturedStopLocation(ActivityLocationModel? location) {
    _capturedStopLocation = location;
    capturedEndLocation.value = location;
  }

  Future<void> saveActivity() async {
    if (_isSavingActivity || _saveConfirmationPending) return;
    _isSavingActivity = true;
    debugPrint('[ACTIVITY_FINALIZATION_STARTED] id=${currentActivityId.value}');

    var customer = selectedCustomer.value;

    try {
      if (selectedVehicle.value == null) {
        showMessage('Warning', 'Please select a vehicle.');
        return;
      }

      if (selectedService.value == null) {
        showMessage('Warning', 'Please select a service.');
        return;
      }

      if (selectedDriver.value == null) {
        driverWarning.value = true;
        showMessage('Driver required', 'Please select a driver before saving.');
        return;
      }

      if (selectedCustomer.value == null &&
          (customerName.text.trim().isEmpty ||
              customerAddress.text.trim().isEmpty)) {
        customerCollapsed.value = false;
        showMessage(
          'Customer Required',
          'Please enter Customer Name and Address.',
        );
        return;
      }

      if (customer == null && !isCustomerEmpty) {
        try {
          customer = await saveCustomer();
        } catch (error, stack) {
          debugPrint('MonitorController saveCustomer error: $error\n$stack');
          showMessage('Error', AppException.messageOf(error));
          return;
        }
      }

      if (timerController.state.value != TimerState.stopped) {
        showMessage('Warning', 'Please stop the activity before saving.');
        return;
      }

      if (!_requirePermission(Permissions.activityComplete)) return;
      if (!_requireControl()) return;

      String? activityId = currentActivityId.value.isEmpty
          ? null
          : currentActivityId.value;

      // 1. Use the currently bound live activity first.
      if (activityId == null || activityId.isEmpty) {
        final live = liveActivity;

        if (live != null && ActivityStatus.liveStates.contains(live.status)) {
          activityId = live.id;
        }
      }

      // 2. Check DataCacheService directly for the selected vehicle.
      if (activityId == null || activityId.isEmpty) {
        final vehicle = selectedVehicle.value;

        if (vehicle != null) {
          final cachedLive = cache.activities.values
              .where(
                (activity) =>
                    activity.vehicleId == vehicle.id &&
                    ActivityStatus.liveStates.contains(activity.status),
              )
              .toList();

          if (cachedLive.isNotEmpty) {
            activityId = cachedLive.first.id;
          }
        }
      }

      // 3. Final fallback: read the active activity directly from Firebase.
      if (activityId == null || activityId.isEmpty) {
        final vehicle = selectedVehicle.value;

        if (vehicle != null) {
          final cachedLive = cache.activities.values
              .where(
                (activity) =>
                    activity.vehicleId == vehicle.id &&
                    ActivityStatus.liveStates.contains(activity.status),
              )
              .toList();

          if (cachedLive.isNotEmpty) {
            activityId = cachedLive.first.id;
          }
        }
      }

      if (activityId == null || activityId.isEmpty) {
        showMessage('Error', 'No active activity to save. Please start again.');
        return;
      }

      _saveConfirmationPending = true;

      final confirmed = await _confirmDialog(
        title: 'Save Activity?',
        message:
            'Please confirm before saving:\n\n'
            'Vehicle: ${vehicleNumber.text}\n'
            'Driver: ${selectedDriver.value?.fullname ?? '-'}\n'
            'Supervisor: ${LoginController.loginUser.fullname}\n'
            'Customer: ${customerSummary.string}\n'
            'Service: ${serviceType.text}\n'
            'Amount: ${timerController.amount.value.toStringAsFixed(0)}',
        confirmLabel: 'Save',
      );

      _saveConfirmationPending = false;

      if (confirmed != true) return;

      // Capture memory snapshot for background save task
      final targetActivityId = activityId;
      _finalizingActivityIds.add(targetActivityId);

      int finalDuration = timerController.durationSeconds;
      if (finalDuration <= 0 && timerController.startTime != null) {
        finalDuration = DateTime.now()
            .difference(timerController.startTime!)
            .inSeconds;
      }
      if (finalDuration <= 0) {
        finalDuration = 60;
      }

      final finalRate = _rate;
      final finalPricingType = activePricingType.value;
      final finalMinimumAmount = _activeMinimumAmount;
      final finalDistanceKm = finalPricingType == ServicePricingType.trolly
          ? _pricingDistanceKm
          : null;
      final finalExtraHours = finalPricingType == ServicePricingType.dayRent
          ? _pricingExtraHours
          : null;
      _recomputeAmount();
      int finalAmount = timerController.amount.value.toInt();
      if (!_usesFixedPlusQuantity && finalAmount <= 0 && finalRate > 0) {
        final billableMinutes = (finalDuration / 60.0).ceil();
        final ratePerMinute = finalRate / 60;
        final rawAmount = billableMinutes * ratePerMinute;
        finalAmount = ((rawAmount / 10).round() * 10.0).toInt();
      }

      // Undo of the optimistic "completed" cache change below, used only when
      // the local save of the finalized activity fails.
      void Function()? rollbackCache;

      if (cache.activities.containsKey(targetActivityId)) {
        final act = cache.activities[targetActivityId]!;
        final priorStatus = act.status;
        final priorEndTime = act.endTime;
        final priorDuration = act.duration;
        final priorAmount = act.amount;
        final priorDueAmount = act.dueAmount;
        rollbackCache = () {
          act.status = priorStatus;
          act.endTime = priorEndTime;
          act.duration = priorDuration;
          act.amount = priorAmount;
          act.dueAmount = priorDueAmount;
          cache.activities.refresh();
          _updateLiveActivity();
        };
        act.status = ActivityStatus.completed;
        act.endTime = DateTime.now();
        act.duration = finalDuration;
        act.amount = finalAmount;
        act.dueAmount = act.amount - act.paidAmount;
        cache.activities.refresh();
      }

      final finalDriverId = selectedDriver.value?.id;
      final finalDescription = description.text.trim().isEmpty
          ? null
          : description.text.trim();
      final preCapturedStopLoc = _capturedStopLocation;

      // Capture customer details in memory before resetForm clears text controllers
      final customerToSave = customer;
      final typedCustomerName = customerName.text.trim();
      final typedCustomerPhone = customerPhone.text.trim();
      final typedCustomerAddress = customerAddress.text.trim();

      // Clean form and reset local timer IMMEDIATELY so new activity can start right away
      _isFinalizingActivity = true;
      currentActivityId.value = '';
      _setCapturedStopLocation(null);
      timerController.reset();
      distanceKm.clear();
      extraHours.clear();
      resetForm();
      _isFinalizingActivity = false;

      for (final timer in _syncTimers.values) {
        timer.cancel();
      }
      _syncTimers.clear();

      showMessage(
        'Success',
        'Activity is saving in background. Ready for new activity.',
      );

      // Execute background save task asynchronously
      _saveActivityInBackground(
        activityId: targetActivityId,
        customer: customerToSave,
        typedName: typedCustomerName,
        typedPhone: typedCustomerPhone,
        typedAddress: typedCustomerAddress,
        driverId: finalDriverId,
        duration: finalDuration,
        rate: finalRate,
        amount: finalAmount,
        pricingType: finalPricingType,
        minimumAmount: finalMinimumAmount,
        distanceKm: finalDistanceKm,
        extraHours: finalExtraHours,
        description: finalDescription,
        preCapturedStopLoc: preCapturedStopLoc,
        rollbackCache: rollbackCache,
      );
    } finally {
      _isSavingActivity = false;
    }
  }

  void _saveActivityInBackground({
    required String activityId,
    CustomerModel? customer,
    required String typedName,
    required String typedPhone,
    required String typedAddress,
    String? driverId,
    required int duration,
    required int rate,
    required int amount,
    String pricingType = ServicePricingType.standard,
    int minimumAmount = 0,
    double? distanceKm,
    double? extraHours,
    String? description,
    ActivityLocationModel? preCapturedStopLoc,
    void Function()? rollbackCache,
  }) async {
    try {
      final existingAct = cache.activities[activityId];
      final String uId = existingAct?.uId ?? '';
      final String vehicleId =
          existingAct?.vehicleId ?? selectedVehicle.value?.id ?? '';
      final String serviceId =
          existingAct?.serviceId ?? selectedService.value?.id ?? '';
      final String startTimeStr =
          existingAct?.startTime.toUtc().toIso8601String() ??
          DateTime.now().toUtc().toIso8601String();
      final String createdAtStr =
          existingAct?.createdAt.toUtc().toIso8601String() ??
          DateTime.now().toUtc().toIso8601String();
      final String? latestStatus = existingAct?.status;

      String customerId = '';
      if (customer != null) {
        customerId = customer.id;
      } else {
        try {
          final newCustomer = await _saveNewCustomerFromDetails(
            name: typedName,
            phone: typedPhone,
            address: typedAddress,
          );
          customerId = newCustomer.id;
        } catch (e) {
          debugPrint('MonitorController background customer save error: $e');
          if (OfflineStorage.isLocalSaveFailure(e)) {
            // The typed customer could not be stored: saving the activity
            // without its customer would silently lose that link.
            rollbackCache?.call();
            showMessage(
              'Activity not saved',
              'The customer could not be saved. ${AppException.messageOf(e)} '
                  'The activity is still running.',
            );
            return;
          }
        }
      }

      // Ensure stop location is available
      ActivityLocationModel? stopLoc = preCapturedStopLoc;
      if (stopLoc == null) {
        try {
          stopLoc = await LocationService.instance.captureCurrentLocation();
        } catch (_) {}
      }

      final now = DateTime.now();

      final updatedData = {
        'id': activityId,
        'uId': uId,
        'customerId': customerId,
        'vehicleId': vehicleId,
        'serviceId': serviceId,
        'driverId': driverId,
        'supervisorId':
            existingAct?.supervisorId ?? LoginController.loginUser.id,
        'startedByUserId':
            existingAct?.startedByUserId ?? LoginController.loginUser.id,
        'startTime': startTimeStr,
        'endTime': now.toUtc().toIso8601String(),
        'duration': duration,
        'rate': rate,
        'amount': amount,
        'paidAmount': existingAct?.paidAmount ?? 0,
        'dueAmount': amount - (existingAct?.paidAmount ?? 0),
        'description': description,
        'status': ActivityStatus.completed,
        'createdBy': existingAct?.createdBy ?? LoginController.loginUser.id,
        'createdAt': createdAtStr,
        'updatedAt': now.toUtc().toIso8601String(),
        if (ServicePricingType.isFixedPlusQuantity(pricingType)) ...{
          'pricingType': pricingType,
          'minimumAmount': minimumAmount,
          if (distanceKm != null) 'distanceKm': distanceKm,
          if (extraHours != null) 'extraHours': extraHours,
        },
      };

      // 1. FIRST: Save Activity to Local Database (Sembast). A failure aborts
      // the finalization: the optimistic cache change is undone and the user
      // is told, instead of showing a completed activity that was not stored.
      try {
        OfflineStorage.requireAvailable();
        final scope = OfflineStorage.currentScope(vehicleId: vehicleId);
        await OfflineStorage.instance.localRecords.saveRecord(
          scope,
          entityType: SyncEntity.activity,
          recordId: activityId,
          data: updatedData,
          isNew: false,
        );
        debugPrint(
          '[ACTIVITY_LOCAL_UPDATE_SUCCESS] id=$activityId uId=$uId successfully saved to Sembast.',
        );
        debugPrint(
          '[ACTIVITY_QUEUE_UPDATED] id=$activityId uId=$uId sync queue updated.',
        );
      } catch (e) {
        debugPrint('[ACTIVITY_FINALIZATION_FAILED] id=$activityId error=$e');
        rollbackCache?.call();
        showMessage(
          'Activity not saved',
          '${AppException.messageOf(e)} The activity is still running.',
        );
        return;
      }

      // 2. SECOND: Update Local In-Memory Cache for instant UI update
      try {
        final completedActivity = ActivityModel.fromMap(updatedData);
        cache.activities[activityId] = completedActivity;
        cache.activities.refresh();
      } catch (e) {
        debugPrint('MonitorController cache activity update notice: $e');
      }

      if (Get.isRegistered<ActivityController>()) {
        Get.find<ActivityController>().applyLocalFilters();
      }

      if (stopLoc != null) {
        await LocationService.instance.saveStopLocation(activityId, stopLoc);
      }

      await AuditService.instance.log(
        action: 'activity_completed',
        performedBy: LoginController.loginUser.id,
        targetRecordId: activityId,
        oldValue: {'status': latestStatus},
        newValue: {'status': ActivityStatus.completed},
      );

      await _clearVehicleActive();
      debugPrint(
        '[ACTIVITY_FINALIZATION_SUCCESS] id=$activityId uId=$uId background finalization completed.',
      );
      debugPrint('MonitorController background save completed: $activityId');
    } catch (error) {
      debugPrint('[ACTIVITY_FINALIZATION_FAILED] id=$activityId error=$error');
      debugPrint('MonitorController _saveActivityInBackground error: $error');
    } finally {
      _finalizingActivityIds.remove(activityId);
    }
  }

  Future<CustomerModel> _saveNewCustomerFromDetails({
    required String name,
    required String phone,
    required String address,
  }) async {
    final customerNameStr = name.trim();
    if (customerNameStr.isEmpty ||
        customerNameStr.toLowerCase() == 'customer') {
      throw const DataValidationException(
        code: 'customer-name-required',
        details: 'Please enter a valid customer name.',
      );
    }

    final customerPhone = phone.trim();

    final normalizedPhone = _normalizePhone(customerPhone);
    if (normalizedPhone.isNotEmpty) {
      final existing = cache.getRecordByValue<CustomerModel>('customers', (
        customer,
      ) {
        final p = _normalizePhone(customer.phone ?? '');
        return p.isNotEmpty && p == normalizedPhone;
      });
      if (existing != null) return existing;
    }

    final normalizedName = customerNameStr.toLowerCase();
    if (normalizedName.isNotEmpty && normalizedName != 'customer') {
      final existingByName = cache.getRecordByValue<CustomerModel>(
        'customers',
        (customer) => customer.name.trim().toLowerCase() == normalizedName,
      );
      if (existingByName != null) return existingByName;
    }

    final now = DateTime.now();
    final uId = await sequenceService.generateSequence('C');

    final customer = CustomerModel(
      id: const Uuid().v4(),
      uId: uId,
      name: customerNameStr,
      phone: customerPhone,
      address: address.trim(),
      createdAt: now,
      createdBy: LoginController.loginUser.id,
      updatedAt: now,
      updatedBy: LoginController.loginUser.id,
    );

    // 1. FIRST: Save Customer to Local Database (Sembast). A failure aborts:
    // the customer is neither cached nor linked to the activity.
    try {
      OfflineStorage.requireAvailable();
      final scope = OfflineStorage.currentScope(
        vehicleId: selectedVehicle.value?.id ?? '',
      );
      await OfflineStorage.instance.localRecords.saveRecord(
        scope,
        entityType: SyncEntity.customer,
        recordId: customer.id,
        data: customer.toMap(),
        isNew: true,
      );
    } catch (e) {
      debugPrint('MonitorController local customer save failed: $e');
      throw OfflineStorage.asSaveFailure(e);
    }

    // 2. SECOND: Update Local In-Memory Cache for instant UI availability
    cache.customers[customer.id] = customer;
    cache.customers.refresh();

    return customer;
  }

  static String _normalizePhone(String phone) {
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.startsWith('977') && digits.length > 10) {
      return digits.substring(3);
    }
    return digits;
  }

  Future<CustomerModel> saveCustomer() async {
    final selected = selectedCustomer.value;
    if (selected != null) return selected;

    final customerPhone = this.customerPhone.text.trim();
    final normalizedPhone = _normalizePhone(customerPhone);

    if (normalizedPhone.isNotEmpty) {
      final existing = cache.getRecordByValue<CustomerModel>('customers', (
        customer,
      ) {
        final p = _normalizePhone(customer.phone ?? '');
        return p.isNotEmpty && p == normalizedPhone;
      });
      if (existing != null) {
        selectedCustomer.value = existing;
        return existing;
      }
    }

    final now = DateTime.now();
    final uId = await sequenceService.generateSequence('C');

    final duplicate = cache.getRecordByValue<CustomerModel>(
      'customers',
      (customer) => customer.uId == uId,
    );

    if (duplicate != null) {
      throw StateError(
        'Customer sequence ID "$uId" already exists.\n'
        'Name: ${duplicate.name}\n'
        'Phone: ${duplicate.phone}',
      );
    }

    final customerNameStr = customerName.text.trim();
    if (customerNameStr.isEmpty ||
        customerNameStr.toLowerCase() == 'customer') {
      throw const DataValidationException(
        code: 'customer-name-required',
        details: 'Please enter a valid customer name.',
      );
    }

    final customer = CustomerModel(
      id: const Uuid().v4(),
      uId: uId,
      name: customerNameStr,
      phone: customerPhone,
      address: customerAddress.text.trim(),
      createdAt: now,
      createdBy: LoginController.loginUser.id,
      updatedAt: now,
      updatedBy: LoginController.loginUser.id,
    );

    // A failed local save aborts: the caller shows the error, and the
    // customer is neither written to Firebase nor cached.
    try {
      OfflineStorage.requireAvailable();
      final scope = OfflineStorage.currentScope(
        vehicleId: selectedVehicle.value?.id ?? '',
      );
      await OfflineStorage.instance.localRecords.saveRecord(
        scope,
        entityType: SyncEntity.customer,
        recordId: customer.id,
        data: customer.toMap(),
        isNew: true,
      );
    } catch (e) {
      debugPrint('MonitorController local customer save failed: $e');
      throw OfflineStorage.asSaveFailure(e);
    }

    try {
      await firebaseService.saveRecord(
        'customers',
        customer.id,
        customer.toMap(),
      );
    } catch (e) {
      debugPrint('MonitorController firebase customer save notice: $e');
    }

    cache.customers[customer.id] = customer;
    cache.customers.refresh();

    selectedCustomer.value = customer;
    return customer;
  }

  Future<void> _rollbackNewCustomer(CustomerModel customer) async {
    try {
      await firebaseService.deleteRecord('customers', customer.id);
    } catch (error) {
      debugPrint(
        'MonitorController._rollbackNewCustomer(${customer.id}): $error',
      );
    }

    if (selectedCustomer.value?.id == customer.id) {
      selectedCustomer.value = null;
    }
  }

  int get _rate {
    final parsed = int.tryParse(rate.text.trim());
    if (parsed != null && parsed > 0) return parsed;
    final serviceRate = selectedService.value?.rate;
    if (serviceRate != null && serviceRate > 0) return serviceRate.toInt();
    return 0;
  }

  void showMessage(String title, String message) {
    Get.snackbar(title, message);
  }

  @override
  void onClose() {
    for (final timer in _syncTimers.values) {
      timer.cancel();
    }

    vehicleSearch.dispose();
    serviceSearch.dispose();

    vehicleNumber.dispose();
    vehicleName.dispose();
    vehicleOwner.dispose();
    driver.dispose();
    supervisor.dispose();

    customerName.dispose();
    customerAddress.dispose();
    customerPhone.dispose();

    description.dispose();
    rate.dispose();
    distanceKm.dispose();
    extraHours.dispose();
    serviceType.dispose();

    if (Get.isRegistered<TimerController>()) {
      Get.delete<TimerController>();
    }

    super.onClose();
  }
}
