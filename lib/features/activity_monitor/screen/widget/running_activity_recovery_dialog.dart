import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../../models/models.dart';
import '../../../../services/data_cache_service.dart';
import '../../../../utils/helper/nepali_date_time.dart';

class RunningActivityRecoveryDialog extends StatefulWidget {
  const RunningActivityRecoveryDialog({
    super.key,
    required this.initialActivities,
    required this.onContinue,
    required this.onReject,
    required this.onAllProcessed,
  });

  final List<ActivityModel> initialActivities;
  final Future<void> Function(ActivityModel activity) onContinue;
  final Future<bool> Function(ActivityModel activity) onReject;
  final VoidCallback onAllProcessed;

  @override
  State<RunningActivityRecoveryDialog> createState() =>
      _RunningActivityRecoveryDialogState();
}

class _RunningActivityRecoveryDialogState
    extends State<RunningActivityRecoveryDialog> {
  late final RxList<ActivityModel> _activities;
  final RxSet<String> _processingIds = <String>{}.obs;

  @override
  void initState() {
    super.initState();
    _activities = RxList<ActivityModel>.from(widget.initialActivities);
  }

  Future<void> _handleContinue(ActivityModel activity) async {
    _processingIds.add(activity.id);
    try {
      await widget.onContinue(activity);
    } finally {
      _processingIds.remove(activity.id);
    }
  }

  Future<void> _handleReject(ActivityModel activity) async {
    final confirm = await Get.dialog<bool>(
      AlertDialog(
        title: const Text('Reject Activity'),
        content: Text(
          'Are you sure you want to reject/cancel this activity (${activity.uId.isNotEmpty ? activity.uId : activity.id})?\n'
          'This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Get.back(result: true),
            child: const Text('Reject Activity'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    _processingIds.add(activity.id);
    try {
      final success = await widget.onReject(activity);
      if (success) {
        _activities.removeWhere((a) => a.id == activity.id);
        if (_activities.isEmpty) {
          widget.onAllProcessed();
        }
      } else {
        Get.snackbar(
          'Error',
          'Could not reject activity. Please try again.',
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: Colors.red,
          colorText: Colors.white,
        );
      }
    } finally {
      _processingIds.remove(activity.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cache = Get.isRegistered<DataCacheService>()
        ? DataCacheService.instance
        : null;

    return PopScope(
      canPop: false,
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 28),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'New Day Running Activities',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'A new day has started in Nepal calendar time. You have unfinished activities from the previous day.\n'
                'Please choose whether to Continue or Reject each activity:',
                style: TextStyle(fontSize: 13, color: Colors.black87),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: Obx(() {
                  if (_activities.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.all(16.0),
                      child: Center(
                        child: Text(
                          'No running activities remaining.',
                          style: TextStyle(color: Colors.grey),
                        ),
                      ),
                    );
                  }

                  return ListView.separated(
                    shrinkWrap: true,
                    itemCount: _activities.length,
                    separatorBuilder: (context, index) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final activity = _activities[index];
                      final customerName = cache?.customers[activity.customerId]?.name ?? '-';
                      final vehicleName = cache?.vehicles[activity.vehicleId]?.name ??
                          cache?.vehicles[activity.vehicleId]?.number ??
                          '-';
                      final serviceName = cache?.services[activity.serviceId]?.name ?? '-';

                      return Obx(() {
                        final isProcessing = _processingIds.contains(activity.id);

                        return Card(
                          elevation: 1,
                          margin: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(color: Colors.grey.shade300),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(12.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Header: ID and Status
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      activity.uId.isNotEmpty
                                          ? activity.uId
                                          : 'ID: ${activity.id}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: activity.status == ActivityStatus.running
                                            ? Colors.green.shade100
                                            : Colors.orange.shade100,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        activity.status.toUpperCase(),
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: activity.status == ActivityStatus.running
                                              ? Colors.green.shade800
                                              : Colors.orange.shade800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Customer: $customerName',
                                  style: const TextStyle(fontSize: 13),
                                ),
                                Text(
                                  'Vehicle: $vehicleName | Service: $serviceName',
                                  style: const TextStyle(fontSize: 13),
                                ),
                                Text(
                                  'Start: ${formatNepaliDateTimeShort(activity.startTime)}',
                                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                                ),
                                const SizedBox(height: 10),

                                // Actions Row
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: isProcessing
                                            ? null
                                            : () => _handleReject(activity),
                                        icon: const Icon(
                                          Icons.cancel_outlined,
                                          size: 16,
                                          color: Colors.red,
                                        ),
                                        label: const Text(
                                          'Reject',
                                          style: TextStyle(color: Colors.red, fontSize: 12),
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          side: const BorderSide(color: Colors.red),
                                          padding: const EdgeInsets.symmetric(vertical: 8),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: ElevatedButton.icon(
                                        onPressed: isProcessing
                                            ? null
                                            : () => _handleContinue(activity),
                                        icon: const Icon(Icons.play_arrow, size: 16),
                                        label: const Text('Continue', style: TextStyle(fontSize: 12)),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.green.shade700,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(vertical: 8),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      });
                    },
                  );
                }),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
