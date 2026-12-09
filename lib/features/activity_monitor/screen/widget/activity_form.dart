import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../models/models.dart';
import '../../../../utils/constants/enums.dart';
import '../../../../utils/helper/service_pricing.dart';
import '../../../authentication/controllers/login_controllers.dart';
import '../../controllers/monitor_controller.dart';

class ActivityForm extends StatelessWidget {
  const ActivityForm({super.key, required this.controller});

  final MonitorController controller;

  @override
  Widget build(BuildContext context) {
    final timer = controller.timerController;

    return Column(
      children: [
        // Service, Rate and (Trolly: Distance / Day Rent: Extra Time)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8), // समान padding
          child: Obx(() {
            final type = controller.activePricingType.value;
            final selectedSvc = controller.selectedService.value;
            final isTrolly = type == ServicePricingType.trolly;
            final isDayRent = type == ServicePricingType.dayRent;
            final isNonStandard =
                isTrolly || isDayRent || type != ServicePricingType.standard;

            String rateLabel = 'Rate / Hour';
            if (isTrolly) {
              rateLabel = 'Rate / Km';
            } else if (isDayRent) {
              rateLabel = 'Rate / Hour';
            } else if (selectedSvc != null && selectedSvc.unit.isNotEmpty) {
              rateLabel = 'Rate / ${selectedSvc.unit}';
            }

            String rightFieldLabel = 'Quantity';
            if (isTrolly) {
              rightFieldLabel = 'Distance';
            } else if (isDayRent) {
              rightFieldLabel = 'Extra Time';
            } else if (selectedSvc != null && selectedSvc.unit.isNotEmpty) {
              rightFieldLabel = selectedSvc.unit.capitalizeFirst ?? selectedSvc.unit;
            }

            return Row(
              children: [
                Expanded(
                  flex: 3,
                  child: _ServiceSelector(controller: controller),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: TextFormField(
                    controller: controller.rate,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(
                          RegExp(r'^\d*\.?\d{0,2}')),
                    ],
                    decoration: InputDecoration(
                      labelText: rateLabel,
                      prefixText: 'Rs. ',
                    ),
                  ),
                ),
                if (isNonStandard) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller:
                          isTrolly ? controller.distanceKm : controller.extraHours,
                      readOnly: controller.isViewOnly,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                            RegExp(r'^\d*\.?\d{0,2}')),
                      ],
                      decoration: InputDecoration(
                        labelText: rightFieldLabel,
                        hintText: isTrolly &&
                                controller.calculatedDistanceKm.value > 0
                            ? 'Auto ${controller.calculatedDistanceKm.value.toStringAsFixed(2)}'
                            : null,
                      ),
                    ),
                  ),
                ],
              ],
            );
          }),
        ),
        Obx(() {
          if (controller.activePricingType.value != ServicePricingType.trolly) {
            return const SizedBox.shrink();
          }
          final start = controller.startLocationPoint;
          final end = controller.endLocationPoint;
          return Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: _LocationField(
                    label: 'Start Location',
                    point: start,
                    onTap: () => _openLocationPicker(
                      context,
                      label: 'Start Location',
                      initialPoint: start,
                      onConfirmed: (loc) => controller.setStartLocation(loc),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _LocationField(
                    label: 'End Location',
                    point: end,
                    onTap: () => _openLocationPicker(
                      context,
                      label: 'End Location',
                      initialPoint: end,
                      onConfirmed: (loc) => controller.setEndLocation(loc),
                    ),
                  ),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: 10),

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: _DescriptionAutocomplete(controller: controller),
        ),
        const SizedBox(height: 10),

        // Start and End Time
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: timer.startTimeController,
                  readOnly: true,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Start Time',
                    contentPadding: EdgeInsets.all(8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  controller: timer.endTimeController,
                  readOnly: true,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'End Time',
                    contentPadding: EdgeInsets.all(8),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Obx(
            () => Row(
              children: [
                Expanded(
                  child: _InfoCard(
                    title: 'DURATION',
                    value: timer.duration.value,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _InfoCard(
                    title: 'AMOUNT',
                    value: 'Rs. ${timer.amount.value.toStringAsFixed(0)}',
                  ),
                ),
              ],
            ),
          ),
        ),

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Obx(() {
            final activity =
                controller.liveActivity ??
                (controller.currentActivityId.value.isNotEmpty
                    ? controller.cache.activities[controller
                          .currentActivityId
                          .value]
                    : null);
            final isStopped =
                controller.timerController.state.value == TimerState.stopped ||
                (activity != null &&
                    activity.status == ActivityStatus.completed);

            if (activity == null && !isStopped) return const SizedBox.shrink();

            final isPaused = activity?.status == ActivityStatus.paused;

            final Color bannerColor = isStopped
                ? Colors.red
                : (isPaused ? Colors.orange : Colors.green);
            final IconData bannerIcon = isStopped
                ? Icons.stop_circle
                : (isPaused ? Icons.pause_circle : Icons.play_circle);
            final String bannerText = isStopped
                ? 'STOPPED'
                : (isPaused ? 'PAUSED' : 'RUNNING');

            return Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: bannerColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: bannerColor),
                ),
                child: Row(
                  children: [
                    Icon(bannerIcon, color: bannerColor),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '$bannerText · Started by '
                        '${activity != null ? controller.startedByName(activity) : LoginController.loginUser.fullname}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ),
      ],
    );
  }
}

class _DescriptionAutocomplete extends StatefulWidget {
  const _DescriptionAutocomplete({required this.controller});

  final MonitorController controller;

  @override
  State<_DescriptionAutocomplete> createState() =>
      _DescriptionAutocompleteState();
}

class _DescriptionAutocompleteState extends State<_DescriptionAutocomplete> {
  late FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<String>(
      focusNode: _focusNode,
      textEditingController: widget.controller.description,
      optionsBuilder: (TextEditingValue textEditingValue) {
        final suggestions = widget.controller.recentDescriptions;
        final query = textEditingValue.text.trim().toLowerCase();

        if (query.isEmpty) {
          return const Iterable<String>.empty();
        }

        return suggestions.where((desc) => desc.toLowerCase().contains(query));
      },
      onSelected: (String selection) {
        widget.controller.description.text = selection;
        widget.controller.description.selection = TextSelection.collapsed(
          offset: selection.length,
        );
      },
      fieldViewBuilder:
          (context, textEditingController, focusNode, onFieldSubmitted) {
            return TextFormField(
              controller: textEditingController,
              focusNode: focusNode,
              maxLines: 1,
              decoration: InputDecoration(
                labelText: 'Description',
                hintText: 'Type or select previous description',
                suffixIcon: PopupMenuButton<String>(
                  icon: const Icon(Icons.arrow_drop_down),
                  tooltip: 'Previous Descriptions',
                  onSelected: (String value) {
                    widget.controller.description.text = value;
                    widget.controller.description.selection =
                        TextSelection.collapsed(offset: value.length);
                  },
                  itemBuilder: (BuildContext context) {
                    final suggestions = widget.controller.recentDescriptions;
                    if (suggestions.isEmpty) {
                      return const [
                        PopupMenuItem<String>(
                          enabled: false,
                          child: Text('No previous descriptions found'),
                        ),
                      ];
                    }
                    return suggestions.map((desc) {
                      return PopupMenuItem<String>(
                        value: desc,
                        child: Text(desc),
                      );
                    }).toList();
                  },
                ),
              ),
              onFieldSubmitted: (_) => onFieldSubmitted(),
            );
          },
      optionsViewBuilder: (context, onSelected, options) {
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4.0,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 200, maxWidth: 350),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (BuildContext context, int index) {
                  final String option = options.elementAt(index);
                  return ListTile(
                    dense: true,
                    title: Text(option),
                    onTap: () {
                      onSelected(option);
                    },
                  );
                },
              ),
            ),
          ),
        );
      },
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

void _openLocationPicker(
  BuildContext context, {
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
          SnackBar(content: Text('Could not open Google Maps: $e')),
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

              // Action Buttons Row: Fetch GPS & Open Google Maps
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

              // Latitude and Longitude Fields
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

              // Clear Button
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

class _ServiceSelector extends StatelessWidget {
  const _ServiceSelector({required this.controller});

  final MonitorController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(
      () {
        final currentService = controller.selectedService.value;
        final currentServiceId = (currentService != null &&
                controller.supportedServices.any((s) => s.id == currentService.id))
            ? currentService.id
            : null;

        return DropdownButtonFormField<String>(
          value: currentServiceId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Service'),
          hint: Text(
            controller.selectedVehicle.value == null
                ? 'Select vehicle first'
                : 'Select service',
          ),
          items: controller.supportedServices
              .map(
                (s) => DropdownMenuItem<String>(
                  value: s.id,
                  child: Text(s.name),
                ),
              )
              .toList(),
          onChanged:
              controller.selectedVehicle.value == null ||
                      (controller.liveActivity != null && !controller.isController)
                  ? null
                  : (serviceId) {
                      if (serviceId != null) {
                        final service = controller.supportedServices
                            .firstWhereOrNull((s) => s.id == serviceId);
                        if (service != null) {
                          controller.selectService(service);
                        }
                      }
                    },
        );
      },
    );
  }
}

class _InfoCard extends StatelessWidget {
  final String title;
  final String value;

  const _InfoCard({required this.title, required this.value});

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Theme.of(context).dividerColor),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: Column(
          children: [
            Text(title, style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 4),
            Text(
              value.isEmpty ? '-' : value,
              style: Theme.of(context).textTheme.headlineLarge,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
