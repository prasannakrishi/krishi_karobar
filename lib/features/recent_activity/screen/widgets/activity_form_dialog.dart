import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:uuid/uuid.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../models/models.dart';
import '../../../../services/services.dart';
import '../../../../offline/offline_storage.dart';
import '../../../../offline/offline_constants.dart';
import '../../../../common/widgets/customer_search_field.dart';
import '../../../../common/widgets/description_autocomplete.dart';
import 'package:krishi_karobar/utils/exceptions/app_exceptions.dart';
import 'package:krishi_karobar/utils/theme/widget_themes/custom_decoration.dart';
import 'package:krishi_karobar/utils/validators/validation.dart';
import 'package:krishi_karobar/utils/helper/nepali_date_time.dart';
import '../../../authentication/controllers/login_controllers.dart';
import '../../../activity_monitor/controllers/monitor_controller.dart';
import '../../controllers/activity_controller.dart';

class ActivityFormDialog extends StatefulWidget {
  const ActivityFormDialog({super.key});

  @override
  State<ActivityFormDialog> createState() => _ActivityFormDialogState();
}

class _ActivityFormDialogState extends State<ActivityFormDialog> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController customerNameController;
  late TextEditingController customerAddressController;
  late TextEditingController customerPhoneController;

  CustomerModel? selectedCustomer;
  String? selectedVehicleId;
  String? selectedServiceId;

  late TextEditingController durationMinutesController;
  late TextEditingController rateController;
  late TextEditingController amountController;
  late TextEditingController paidAmountController;
  late TextEditingController discountController;
  late TextEditingController descriptionController;
  late TextEditingController createdAtController;

  ActivityLocationModel? startLocation;
  ActivityLocationModel? endLocation;

  DateTime selectedCreatedAt = DateTime.now();
  bool showNewCustomerFields = false;
  bool isLoading = false;

  @override
  void initState() {
    super.initState();
    customerNameController = TextEditingController();
    customerAddressController = TextEditingController();
    customerPhoneController = TextEditingController();

    durationMinutesController = TextEditingController(text: '');
    rateController = TextEditingController(text: '');
    amountController = TextEditingController(text: '');
    paidAmountController = TextEditingController(text: '');
    discountController = TextEditingController(text: '');
    descriptionController = TextEditingController();
    createdAtController = TextEditingController(
      text: formatNepaliDateTime(selectedCreatedAt),
    );

    _loadDefaultVehicleAndService();
  }

  @override
  void dispose() {
    customerNameController.dispose();
    customerAddressController.dispose();
    customerPhoneController.dispose();
    durationMinutesController.dispose();
    rateController.dispose();
    amountController.dispose();
    paidAmountController.dispose();
    discountController.dispose();
    descriptionController.dispose();
    createdAtController.dispose();
    super.dispose();
  }

  Future<void> _pickCreatedAt() async {
    final date = await pickNepaliDate(
      context: context,
      initialDate: selectedCreatedAt,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (date == null) return;

    if (!mounted) return;

    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(selectedCreatedAt),
    );
    if (time == null) return;

    setState(() {
      selectedCreatedAt = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
      createdAtController.text = formatNepaliDateTime(selectedCreatedAt);
    });
  }

  List<VehicleModel> get availableVehicles {
    final user = LoginController.loginUser;
    final assignedIds = user.assignedVehicleIds.map((id) => id.trim()).where((id) => id.isNotEmpty).toList();
    if (user.hasRole(UserRoles.admin) || user.hasRole(UserRoles.superAdmin) || user.hasRole(UserRoles.manager) || assignedIds.isEmpty) {
      return cache.vehicles.values.where((v) => v.isActive).toList();
    }
    return cache.vehicles.values.where((v) => v.isActive && assignedIds.contains(v.id)).toList();
  }

  List<ServiceModel> get supportedServices {
    if (selectedVehicleId == null) return [];
    final vehicle = cache.vehicles[selectedVehicleId];
    if (vehicle == null) return [];
    return cache.services.values
        .where((s) => MonitorController.isServiceSupportedByVehicle(s, vehicle))
        .toList();
  }

  void _loadDefaultVehicleAndService() {
    final vehicles = availableVehicles;
    if (vehicles.isNotEmpty) {
      final defaultVehicle = vehicles.first;
      selectedVehicleId = defaultVehicle.id;

      final supported = supportedServices;
      if (defaultVehicle.serviceId != null && defaultVehicle.serviceId!.isNotEmpty) {
        final s = cache.services[defaultVehicle.serviceId];
        if (s != null && supported.any((item) => item.id == s.id)) {
          selectedServiceId = s.id;
          rateController.text = s.rate.toString();
          _recalculateAmount();
        } else if (supported.isNotEmpty) {
          selectedServiceId = supported.first.id;
          rateController.text = supported.first.rate.toString();
          _recalculateAmount();
        }
      } else if (supported.isNotEmpty) {
        selectedServiceId = supported.first.id;
        rateController.text = supported.first.rate.toString();
        _recalculateAmount();
      }
    }
  }

  void _recalculateAmount() {
    final minutes = int.tryParse(durationMinutesController.text.trim()) ?? 0;
    final rate = int.tryParse(rateController.text.trim()) ?? 0;
    final calculated = ((minutes / 60.0) * rate).round();
    amountController.text = calculated.toString();
  }

  Future<CustomerModel> _resolveCustomer() async {
    if (selectedCustomer != null) return selectedCustomer!;

    final name = customerNameController.text.trim();
    final phone = customerPhoneController.text.trim();
    final address = customerAddressController.text.trim();

    if (name.isEmpty) {
      throw StateError('Please enter customer name.');
    }

    final cache = DataCacheService.instance;
    final firebaseService = FirebaseService();
    final sequenceService = Get.find<SequenceService>();

    final existing = phone.isEmpty
        ? null
        : cache.getRecordByValue<CustomerModel>(
            'customers',
            (c) => c.phone!.trim() == phone,
          );

    if (existing != null) {
      selectedCustomer = existing;
      return existing;
    }

    final createdTime = selectedCreatedAt;
    final currentTime = DateTime.now();
    final uId = await sequenceService.generateSequence('C');

    final customer = CustomerModel(
      id: const Uuid().v4(),
      uId: uId,
      name: name,
      phone: phone,
      address: address,
      createdAt: createdTime,
      createdBy: LoginController.loginUser.id,
      updatedAt: currentTime,
      updatedBy: LoginController.loginUser.id,
    );

    await firebaseService.saveRecord('customers', customer.id, customer.toMap());

    try {
      OfflineStorage.requireAvailable();
      await OfflineStorage.instance.localRecords.saveRecord(
        OfflineStorage.currentScope(vehicleId: selectedVehicleId ?? ''),
        entityType: 'customers',
        recordId: customer.id,
        data: customer.toMap(),
        isNew: true,
      );
    } catch (e) {
      debugPrint('ActivityFormDialog local customer save failed: $e');
      throw OfflineStorage.asSaveFailure(e);
    }

    cache.customers[customer.id] = customer;
    cache.customers.refresh();

    selectedCustomer = customer;
    return customer;
  }

  Future<void> _submit() async {
    if (isLoading) return;

    if (!_formKey.currentState!.validate()) return;

    if (customerNameController.text.trim().isEmpty || selectedVehicleId == null || selectedServiceId == null) {
      Get.snackbar('Error', 'Please enter Customer Name and select Vehicle and Service.', snackPosition: SnackPosition.BOTTOM);
      return;
    }

    final minutes = int.tryParse(durationMinutesController.text.trim()) ?? 0;
    final durationSeconds = minutes * 60;
    final rate = int.tryParse(rateController.text.trim()) ?? 0;
    final amount = int.tryParse(amountController.text.trim()) ?? 0;
    final paidAmount = int.tryParse(paidAmountController.text.trim()) ?? 0;
    final discount = int.tryParse(discountController.text.trim()) ?? 0;
    final description = descriptionController.text.trim();

    if ((paidAmount + discount) > amount) {
      Get.snackbar('Error', 'Paid amount + discount cannot exceed total amount.', snackPosition: SnackPosition.BOTTOM);
      return;
    }

    setState(() {
      isLoading = true;
    });

    final dueAmount = amount - paidAmount - discount;
    final status = (paidAmount + discount) >= amount ? 'paid' : ((paidAmount + discount) > 0 ? 'partial' : 'due');

    final sequenceService = Get.find<SequenceService>();
    final user = LoginController.loginUser;

    try {
      Authz.requirePermission(Permissions.activityCreate);

      final customer = await _resolveCustomer();

      final createdTime = selectedCreatedAt;
      final currentTime = DateTime.now();
      final id = const Uuid().v4();
      final uId = await sequenceService.generateActivityUid(
        serviceType: cache.services[selectedServiceId]?.name ?? 'Activity',
        vehicleUId: cache.vehicles[selectedVehicleId]?.uId ?? 'V',
      );

      ActivityLocationModel? startLoc = startLocation;
      if (startLoc == null) {
        try {
          startLoc = await LocationService.instance.captureCurrentLocation();
        } catch (e) {
          debugPrint('Manual activity location capture notice: $e');
        }
      }

      final activity = ActivityModel(
        id: id,
        uId: uId,
        customerId: customer.id,
        vehicleId: selectedVehicleId!,
        serviceId: selectedServiceId!,
        supervisorId: user.id,
        startedByUserId: user.id,
        startTime: createdTime.subtract(Duration(minutes: minutes)),
        endTime: createdTime,
        duration: durationSeconds,
        rate: rate,
        amount: amount,
        paidAmount: paidAmount,
        discountAmount: discount,
        dueAmount: dueAmount > 0 ? dueAmount : 0,
        receivedBy: paidAmount > 0 ? user.id : null,
        description: description.isEmpty ? null : description,
        status: status,
        startLocation: startLoc,
        stopLocation: endLocation,
        createdBy: user.id,
        createdAt: createdTime,
        updatedAt: currentTime,
      );

      final updates = <String, dynamic>{
        'activities/$id': activity.toMap(),
      };

      String? paymentId;
      PaymentModel? payment;

      if (paidAmount > 0 || discount > 0) {
        paymentId = const Uuid().v4();
        final paymentUid = await SequenceService.instance.generateSequence('P');
        payment = PaymentModel(
          id: paymentId,
          uId: paymentUid,
          customerId: customer.id,
          amount: paidAmount,
          discount: discount,
          paymentMethod: 'cash',
          receivedBy: user.id,
          paidAt: currentTime,
          allocations: [
            PaymentAllocationModel(
              activityId: id,
              previousDue: amount,
              paidAmount: paidAmount,
              discount: discount,
              remainingDue: dueAmount > 0 ? dueAmount : 0,
            ),
          ],
          description: description.isEmpty ? null : description,
          createdAt: currentTime,
        );
        updates['payments/$paymentId'] = payment.toMap();
      }

      try {
        OfflineStorage.requireAvailable();
        final scope = OfflineStorage.currentScope(vehicleId: selectedVehicleId!);
        await OfflineStorage.instance.localRecords.saveRecord(
          scope,
          entityType: SyncEntity.activity,
          recordId: id,
          data: activity.toMap(),
          isNew: true,
        );
        if (payment != null && paymentId != null) {
          await OfflineStorage.instance.localRecords.saveRecord(
            scope,
            entityType: SyncEntity.payment,
            recordId: paymentId,
            data: payment.toMap(),
            isNew: true,
          );
        }
      } catch (e) {
        debugPrint('ActivityFormDialog local save failed: $e');
        throw OfflineStorage.asSaveFailure(e);
      }

      await FirebaseService().updateRecords(updates);

      cache.activities[id] = activity;
      cache.activities.refresh();
      if (payment != null && paymentId != null) {
        cache.payments[paymentId] = payment;
        cache.payments.refresh();
      }

      await AuditService.instance.log(
        action: 'activity_created_manually',
        performedBy: user.id,
        targetRecordId: id,
        newValue: activity.toMap(),
      );

      Get.back();
      Get.snackbar('Success', 'Activity added successfully.', snackPosition: SnackPosition.BOTTOM, backgroundColor: Colors.green, colorText: Colors.white);
    } catch (e) {
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
      Get.snackbar('Error', AppException.messageOf(e), snackPosition: SnackPosition.BOTTOM);
    }
  }

  DataCacheService get cache => DataCacheService.instance;

  List<String> get recentDescriptions {
    final set = <String>{};
    for (final a in cache.activities.values) {
      final d = a.description?.trim();
      if (d != null && d.isNotEmpty) set.add(d);
    }
    for (final s in cache.services.values) {
      final d = s.description.trim();
      if (d.isNotEmpty) set.add(d);
    }
    final list = set.toList();
    list.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  void _openLocationPicker({
    required String label,
    required ActivityLocationModel? initialPoint,
    required ValueChanged<ActivityLocationModel?> onConfirmed,
  }) {
    showDialog(
      context: context,
      builder: (ctx) => _GoogleMapLocationPickerDialog(
        label: label,
        initialPoint: initialPoint,
        onConfirmed: onConfirmed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vehicles = availableVehicles;
    final supported = supportedServices;

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 24),
      titlePadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      title: const Text('Add Activity Manually', textAlign: TextAlign.center),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      content: SingleChildScrollView(
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Customer Name with + icon button
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: CustomerSearchField(
                        nameController: customerNameController,
                        phoneController: customerPhoneController,
                        addressController: customerAddressController,
                        isCustomDecoration: true,
                        onCustomerSelected: (customer) {
                          setState(() {
                            selectedCustomer = customer;
                            showNewCustomerFields = true;
                          });
                        },
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: showNewCustomerFields ? 'Hide Customer Details' : 'Add New Customer (Address & Phone)',
                      icon: Icon(
                        showNewCustomerFields ? Icons.remove_circle_outline : Icons.add_circle_outline,
                        color: Colors.green,
                        size: 28,
                      ),
                      onPressed: () {
                        setState(() {
                          showNewCustomerFields = !showNewCustomerFields;
                        });
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                if (showNewCustomerFields) ...[
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: customerAddressController,
                          textCapitalization: TextCapitalization.words,
                          decoration: CustomDecoration.uInputDecoration(labelText: 'Address'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: customerPhoneController,
                          keyboardType: TextInputType.phone,
                          validator: UValidator.validatePhoneNumber,
                          decoration: CustomDecoration.uInputDecoration(labelText: 'Phone Number'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],

                // Vehicle & Service Dropdowns
                Row(
                  children: [
                    Expanded(
                      child: vehicles.length > 1
                          ? DropdownButtonFormField<String>(
                              initialValue: selectedVehicleId,
                              isExpanded: true,
                              decoration: CustomDecoration.uInputDecoration(labelText: 'Vehicle'),
                              items: vehicles.map((v) => DropdownMenuItem(value: v.id, child: Text(v.number))).toList(),
                              onChanged: (val) {
                                setState(() {
                                  selectedVehicleId = val;
                                  if (val != null) {
                                    final v = cache.vehicles[val];
                                    final sup = supportedServices;
                                    if (v != null && v.serviceId != null && sup.any((item) => item.id == v.serviceId)) {
                                      selectedServiceId = v.serviceId;
                                      final s = cache.services[v.serviceId];
                                      if (s != null) {
                                        rateController.text = s.rate.toString();
                                        _recalculateAmount();
                                      }
                                    } else if (sup.isNotEmpty) {
                                      selectedServiceId = sup.first.id;
                                      rateController.text = sup.first.rate.toString();
                                      _recalculateAmount();
                                    } else {
                                      selectedServiceId = null;
                                    }
                                  }
                                });
                              },
                              validator: (v) => v == null ? 'Required' : null,
                            )
                          : CustomDecoration.uTextField(
                              'Vehicle',
                              vehicles.isNotEmpty ? vehicles.first.number : 'No Vehicle Assigned',
                            ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: supported.length > 1
                          ? DropdownButtonFormField<String>(
                              initialValue: supported.any((s) => s.id == selectedServiceId) ? selectedServiceId : null,
                              isExpanded: true,
                              decoration: CustomDecoration.uInputDecoration(labelText: 'Service'),
                              items: supported.map((s) => DropdownMenuItem(value: s.id, child: Text(s.name))).toList(),
                              onChanged: (val) {
                                setState(() {
                                  selectedServiceId = val;
                                  if (val != null) {
                                    final s = cache.services[val];
                                    if (s != null) {
                                      rateController.text = s.rate.toString();
                                      _recalculateAmount();
                                    }
                                  }
                                });
                              },
                              validator: (v) => v == null ? 'Required' : null,
                            )
                          : CustomDecoration.uTextField(
                              'Service',
                              supported.isNotEmpty ? supported.first.name : '-',
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Duration & Rate
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: durationMinutesController,
                        keyboardType: TextInputType.number,
                        decoration: CustomDecoration.uInputDecoration(labelText: 'Duration (Min)'),
                        onChanged: (_) => _recalculateAmount(),
                        validator: (v) => v == null || int.tryParse(v) == null ? 'Invalid' : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextFormField(
                        controller: rateController,
                        keyboardType: TextInputType.number,
                        decoration: CustomDecoration.uInputDecoration(labelText: 'Rate (रु/Hr)', prefixText: 'रु '),
                        onChanged: (_) => _recalculateAmount(),
                        validator: (v) => v == null || int.tryParse(v) == null ? 'Invalid' : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Start & End Location Pickers
                Row(
                  children: [
                    Expanded(
                      child: _LocationField(
                        label: 'Start Location',
                        point: startLocation,
                        onTap: () => _openLocationPicker(
                          label: 'Start Location',
                          initialPoint: startLocation,
                          onConfirmed: (loc) => setState(() => startLocation = loc),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _LocationField(
                        label: 'End Location',
                        point: endLocation,
                        onTap: () => _openLocationPicker(
                          label: 'End Location',
                          initialPoint: endLocation,
                          onConfirmed: (loc) => setState(() => endLocation = loc),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Amount, Paid Amount & Discount
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: amountController,
                        readOnly: true,
                        decoration: CustomDecoration.uInputDecoration(labelText: 'Total Amount (रु)', prefixText: 'रु '),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextFormField(
                        controller: paidAmountController,
                        keyboardType: TextInputType.number,
                        decoration: CustomDecoration.uInputDecoration(labelText: 'Paid (रु)', prefixText: 'रु '),
                        validator: (v) => v != null && v.isNotEmpty && int.tryParse(v) == null ? 'Invalid' : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: discountController,
                        keyboardType: TextInputType.number,
                        decoration: CustomDecoration.uInputDecoration(labelText: 'Discount (रु)', prefixText: 'रु '),
                        validator: (v) => v != null && v.isNotEmpty && int.tryParse(v) == null ? 'Invalid' : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextFormField(
                        controller: createdAtController,
                        readOnly: true,
                        onTap: _pickCreatedAt,
                        decoration: CustomDecoration.uInputDecoration(labelText: 'Date & Time'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                DescriptionAutocomplete(
                  controller: descriptionController,
                  recentDescriptions: recentDescriptions,
                ),
                const SizedBox(height: 20),

                SizedBox(
                  width: double.maxFinite,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1B5E20),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: isLoading ? null : _submit,
                    child: isLoading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Text('Save Activity', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LocationField extends StatelessWidget {
  const _LocationField({
    required this.label,
    required this.point,
    required this.onTap,
  });

  final String label;
  final ActivityLocationModel? point;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = point;
    final text = p == null
        ? 'Select on Map'
        : '${p.latitude.toStringAsFixed(4)}, ${p.longitude.toStringAsFixed(4)}';

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: const Icon(Icons.map, color: Colors.green),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
        child: Text(
          text,
          style: TextStyle(
            color: p == null ? Colors.grey[600] : Colors.black87,
            fontWeight: p == null ? FontWeight.normal : FontWeight.bold,
          ),
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

class _GoogleMapLocationPickerDialog extends StatefulWidget {
  const _GoogleMapLocationPickerDialog({
    required this.label,
    required this.initialPoint,
    required this.onConfirmed,
  });

  final String label;
  final ActivityLocationModel? initialPoint;
  final ValueChanged<ActivityLocationModel?> onConfirmed;

  @override
  State<_GoogleMapLocationPickerDialog> createState() =>
      __GoogleMapLocationPickerDialogState();
}

class __GoogleMapLocationPickerDialogState
    extends State<_GoogleMapLocationPickerDialog> {
  late TextEditingController _latController;
  late TextEditingController _lngController;
  bool _isFetchingGps = false;
  double _accuracy = 10.0;

  @override
  void initState() {
    super.initState();
    _latController = TextEditingController(
      text: widget.initialPoint != null
          ? widget.initialPoint!.latitude.toStringAsFixed(6)
          : '',
    );
    _lngController = TextEditingController(
      text: widget.initialPoint != null
          ? widget.initialPoint!.longitude.toStringAsFixed(6)
          : '',
    );
    _accuracy = widget.initialPoint?.accuracy ?? 10.0;
  }

  @override
  void dispose() {
    _latController.dispose();
    _lngController.dispose();
    super.dispose();
  }

  Future<void> _fetchCurrentGps() async {
    setState(() => _isFetchingGps = true);
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Please enable GPS Location services')),
          );
        }
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Location permissions denied')),
            );
          }
          return;
        }
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );

      if (mounted) {
        setState(() {
          _latController.text = position.latitude.toStringAsFixed(6);
          _lngController.text = position.longitude.toStringAsFixed(6);
          _accuracy = position.accuracy;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not get GPS location: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isFetchingGps = false);
    }
  }

  Future<void> _launchGoogleMaps() async {
    final latStr = _latController.text.trim();
    final lngStr = _lngController.text.trim();
    final query = (latStr.isNotEmpty && lngStr.isNotEmpty)
        ? '$latStr,$lngStr'
        : 'Nepal';
    final url = Uri.parse('https://www.google.com/maps/search/?api=1&query=$query');
    try {
      final launched = await launchUrl(url, mode: LaunchMode.externalApplication);
      if (!launched) {
        await launchUrl(url, mode: LaunchMode.platformDefault);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error launching Google Maps: $e')),
        );
      }
    }
  }

  void _submit() {
    final lat = double.tryParse(_latController.text.trim());
    final lng = double.tryParse(_lngController.text.trim());

    if (lat == null || lng == null) {
      widget.onConfirmed(null);
    } else {
      widget.onConfirmed(
        ActivityLocationModel(
          latitude: lat,
          longitude: lng,
          accuracy: _accuracy,
          capturedAt: DateTime.now(),
        ),
      );
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.map, color: Colors.green),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.label,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Pick or adjust location coordinates using GPS or Google Maps:',
                style: TextStyle(fontSize: 13, color: Colors.black54),
              ),
              const SizedBox(height: 12),

              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _isFetchingGps ? null : _fetchCurrentGps,
                      icon: _isFetchingGps
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.my_location, size: 18),
                      label: const Text('Get GPS'),
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _launchGoogleMaps,
                      icon: const Icon(Icons.open_in_new, size: 18),
                      label: const Text('Google Maps'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _latController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Latitude',
                        hintText: '27.7172',
                        border: OutlineInputBorder(),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _lngController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Longitude',
                        hintText: '85.3240',
                        border: OutlineInputBorder(),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () {
                    setState(() {
                      _latController.clear();
                      _lngController.clear();
                    });
                  },
                  icon: const Icon(Icons.clear, size: 16, color: Colors.red),
                  label: const Text(
                    'Clear Location',
                    style: TextStyle(color: Colors.red, fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.green,
            foregroundColor: Colors.white,
          ),
          child: const Text('Confirm Location'),
        ),
      ],
    );
  }
}
