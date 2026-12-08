import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../features/authentication/controllers/login_controllers.dart';
import '../../../models/models.dart';
import '../../../models/user_roles.dart';
import '../../../offline/offline_constants.dart';
import '../../../offline/offline_models.dart';
import '../../../offline/offline_storage.dart';
import '../../../offline/sync/unsynced_records_reader.dart';
import '../../../services/data_cache_service.dart';
import '../../../services/services.dart';
import '../../../utils/exceptions/app_exceptions.dart';
import '../../../utils/helper/helpers.dart';
import 'admin_reauth.dart';
import 'sync_status_controller.dart';

class SyncRecordsController extends GetxController {
  SyncRecordsController({
    this.kind = SyncStatusKind.online,
    Stream<List<UnsyncedRecordRow>>? source,
    String Function(String customerId)? customerName,
    String Function(String vehicleId)? vehicleName,
  }) : _source = source,
       _customerName = customerName ?? _cacheCustomerName,
       _vehicleName = vehicleName ?? _cacheVehicleName;

  final SyncStatusKind kind;
  final Stream<List<UnsyncedRecordRow>>? _source;
  final String Function(String) _customerName;
  final String Function(String) _vehicleName;

  final rows = <UnsyncedRecordRow>[].obs;
  final currentTabIndex = 0.obs;
  final selectedTypeFilter = 'All'.obs;
  final selectedIndex = RxnInt();
  final isLoading = true.obs;
  final error = RxnString();

  // Multi-Select state
  final selectedRecordKeys = <String>{}.obs;
  final selectionMode = false.obs;

  StreamSubscription<List<UnsyncedRecordRow>>? _subscription;

  static String _cacheCustomerName(String id) =>
      DataCacheService.instance.customers[id]?.name ?? '-';

  static String _cacheVehicleName(String id) =>
      DataCacheService.instance.vehicles[id]?.number ?? '-';

  @override
  void onInit() {
    super.onInit();

    final stream = _source ?? _defaultSource();
    if (stream == null) {
      isLoading.value = false;
      return;
    }

    _subscription = stream.listen(
      (list) {
        rows.assignAll(list);
        error.value = null;
        isLoading.value = false;
      },
      onError: (Object e, StackTrace stack) {
        error.value = AppException.messageOf(e);
        isLoading.value = false;
        debugPrint('SyncRecordsController read failed: $e\n$stack');
      },
    );
  }

  Stream<List<UnsyncedRecordRow>>? _defaultSource() {
    if (!OfflineStorage.isAvailable) {
      error.value =
          OfflineStorage.unavailableReason ??
          'Offline storage is not available.';
      return null;
    }
    return UnsyncedRecordsReader(OfflineStorage.instance).watch();
  }

  @override
  void onClose() {
    unawaited(_subscription?.cancel());
    super.onClose();
  }

  List<String> get sections => [
    'Pending ($pendingCount)',
    'Failed ($failedCount)',
    'Conflict ($conflictCount)',
  ];

  /// Classified Rows
  List<UnsyncedRecordRow> get pendingRows {
    return rows.where((r) {
      final isFailed = r.status == QueueStatus.failed;
      final isConflict =
          r.status == QueueStatus.conflict || r.conflictId != null;
      return !isFailed && !isConflict;
    }).toList();
  }

  List<UnsyncedRecordRow> get failedRows {
    return rows.where((r) {
      final isConflict =
          r.status == QueueStatus.conflict || r.conflictId != null;
      return r.status == QueueStatus.failed && !isConflict;
    }).toList();
  }

  List<UnsyncedRecordRow> get conflictRows {
    return rows.where((r) {
      return r.status == QueueStatus.conflict || r.conflictId != null;
    }).toList();
  }

  int get pendingCount => pendingRows.length;
  int get failedCount => failedRows.length;
  int get conflictCount => conflictRows.length;

  List<UnsyncedRecordRow> get currentTabRows {
    switch (currentTabIndex.value) {
      case 0:
        return pendingRows;
      case 1:
        return failedRows;
      case 2:
        return conflictRows;
      default:
        return pendingRows;
    }
  }

  List<UnsyncedRecordRow> get filteredCurrentRows {
    final filter = selectedTypeFilter.value;
    if (filter == 'All') return currentTabRows;

    final targetCanonical = SyncEntity.canonical(filter.toLowerCase());
    return currentTabRows.where((r) {
      final canonical = SyncEntity.canonical(r.entityType.toLowerCase());
      return canonical == targetCanonical ||
          typeLabel(r.entityType).toLowerCase() == filter.toLowerCase();
    }).toList();
  }

  List<String> get availableEntityTypes {
    final types = <String>{'All'};
    for (final r in currentTabRows) {
      types.add(typeLabel(r.entityType));
    }
    return types.toList();
  }

  // Admin authorization & selection helpers
  bool get canManageRecords {
    return Authz.can(Permissions.customerEdit) ||
        Authz.can(Permissions.customerDelete) ||
        Authz.can(Permissions.expenseEdit) ||
        Authz.can(Permissions.expenseDelete) ||
        Authz.can(Permissions.userEdit) ||
        Authz.can(Permissions.vehicleEdit);
  }

  bool isRowSelected(String key) => selectedRecordKeys.contains(key);
  bool get hasSelection => selectedRecordKeys.isNotEmpty;
  bool get isModelAllSelected =>
      filteredCurrentRows.isNotEmpty &&
      selectedRecordKeys.length == filteredCurrentRows.length;
  bool get isPartiallySelected =>
      selectedRecordKeys.isNotEmpty &&
      selectedRecordKeys.length < filteredCurrentRows.length;

  void toggleSelection(String key) {
    if (selectedRecordKeys.contains(key)) {
      selectedRecordKeys.remove(key);
    } else {
      selectedRecordKeys.add(key);
    }
    if (selectedRecordKeys.isEmpty) {
      selectionMode.value = false;
    }
  }

  void selectRow(String key) {
    if (selectionMode.value) {
      toggleSelection(key);
      return;
    }
    if (selectedRecordKeys.contains(key) && selectedRecordKeys.length == 1) {
      selectedRecordKeys.clear();
      return;
    }
    selectedRecordKeys.assignAll([key]);
  }

  void startMultiSelect(String key) {
    selectionMode.value = true;
    selectedRecordKeys.add(key);
  }

  void toggleSelectAll() {
    if (isModelAllSelected) {
      selectedRecordKeys.clear();
      selectionMode.value = false;
    } else {
      selectedRecordKeys.assignAll(filteredCurrentRows.map((r) => r.key));
      selectionMode.value = true;
    }
  }

  void clearSelection() {
    selectedRecordKeys.clear();
    selectionMode.value = false;
  }

  UnsyncedRecordRow? get selectedSingleRecord {
    if (selectedRecordKeys.length != 1) return null;
    final key = selectedRecordKeys.first;
    return filteredCurrentRows.firstWhereOrNull((r) => r.key == key);
  }

  void changeTabIndex(int index) {
    if (currentTabIndex.value != index) {
      currentTabIndex.value = index;
      selectedIndex.value = null;
      clearSelection();
    }
  }

  void setTypeFilter(String? type) {
    if (type != null && selectedTypeFilter.value != type) {
      selectedTypeFilter.value = type;
      selectedIndex.value = null;
      clearSelection();
    }
  }

  void selectIndex(int? index) {
    selectedIndex.value = index;
  }

  Future<void> triggerSync() async {
    if (OfflineStorage.isAvailable) {
      await OfflineStorage.instance.syncNow(isManual: true);
    }
  }

  Future<void> retryFailed() async {
    if (OfflineStorage.isAvailable) {
      await OfflineStorage.instance.retryFailedSync();
    }
  }

  Future<void> retryRecord(UnsyncedRecordRow row) async {
    if (!OfflineStorage.isAvailable) return;
    try {
      final info = await OfflineStorage.instance.workspaces.current();
      if (info == null) return;

      if (row.status == UnsyncedRecordRow.notQueued) {
        final record = await OfflineStorage.instance.localRecords.getRecord(
          info.scope,
          row.entityType,
          row.recordId,
        );
        await OfflineStorage.instance.queue.upsertForSave(
          workspaceId: info.workspaceId,
          entityType: row.entityType,
          recordId: row.recordId,
          isNew: record?.isNew ?? true,
        );
      } else {
        await OfflineStorage.instance.queue.resetToPending(
          info.workspaceId,
          row.entityType,
          row.recordId,
          resetAttempts: true,
        );
      }

      await OfflineStorage.instance.syncNow(isManual: true);
      successSnackBar(
        title: 'Retrying',
        message: 'Sync retried for record.',
      );
    } catch (e) {
      debugPrint('SyncRecordsController retryRecord error: $e');
      errorSnackBar(
        title: 'Retry Failed',
        message: AppException.messageOf(e),
      );
    }
  }

  Future<void> resolveConflict(
    UnsyncedRecordRow row, {
    String resolution = 'keep_local',
  }) async {
    if (!OfflineStorage.isAvailable) return;
    try {
      if (row.conflictId != null) {
        await OfflineStorage.instance.resolveConflict(
          row.conflictId!,
          resolution: resolution,
        );
      } else {
        final info = await OfflineStorage.instance.workspaces.current();
        if (info == null) return;
        await OfflineStorage.instance.queue.resetToPending(
          info.workspaceId,
          row.entityType,
          row.recordId,
          resetAttempts: true,
        );
        await OfflineStorage.instance.syncNow(isManual: true);
      }
    } catch (e) {
      debugPrint('SyncRecordsController resolveConflict error: $e');
    }
  }

  Future<void> editSelectedRecord() async {
    final row = selectedSingleRecord;
    if (row == null) return;
    if (!canManageRecords) {
      error.value = 'Permission denied to edit records.';
      errorSnackBar(
        title: 'Access Denied',
        message: 'You do not have permission to edit records.',
      );
      return;
    }

    await Get.dialog<void>(_RecordEditDialog(row: row, controller: this));
  }

  Future<void> saveEditedRecord(
    UnsyncedRecordRow row,
    Map<String, dynamic> updatedData,
  ) async {
    try {
      if (!OfflineStorage.isAvailable) return;

      final info = await OfflineStorage.instance.workspaces.current();
      if (info == null) return;

      final record = await OfflineStorage.instance.localRecords.getRecord(
        info.scope,
        row.entityType,
        row.recordId,
      );

      if (record == null) {
        throw const DataValidationException(
          code: 'not-found',
          details: 'Local record not found.',
        );
      }

      final mergedData = {
        ...record.data,
        ...updatedData,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      };

      // 1. Save updated record to Sembast local DB
      await OfflineStorage.saveLocalOrThrow(
        entityType: row.entityType,
        recordId: row.recordId,
        data: mergedData,
        isNew: record.isNew,
      );

      // 2. Update DataCacheService reactive map for instant UI refresh
      _updateDataCache(row.entityType, row.recordId, mergedData);

      // 3. Reset Queue status to pending and retry synchronization
      if (row.conflictId != null) {
        await OfflineStorage.instance.resolveConflict(
          row.conflictId!,
          resolution: 'keep_local',
        );
      } else {
        await OfflineStorage.instance.queue.resetToPending(
          info.workspaceId,
          row.entityType,
          row.recordId,
          resetAttempts: true,
        );
        await OfflineStorage.instance.syncNow(isManual: true);
      }

      clearSelection();
      successSnackBar(
        title: 'Success',
        message: 'Record updated and sync retried.',
      );
    } catch (e) {
      error.value = AppException.messageOf(e);
      errorSnackBar(title: 'Error', message: AppException.messageOf(e));
    }
  }

  void _updateDataCache(
    String entityType,
    String recordId,
    Map<String, dynamic> data,
  ) {
    final canonical = SyncEntity.canonical(entityType);
    final cache = DataCacheService.instance;
    if (canonical == SyncEntity.activity) {
      final model = ActivityModel.fromMap(data);
      cache.activities[recordId] = model;
      cache.activities.refresh();
    } else if (canonical == SyncEntity.expense) {
      final model = ExpenseModel.fromMap(data);
      cache.expenses[recordId] = model;
      cache.expenses.refresh();
    } else if (canonical == SyncEntity.payment) {
      final model = PaymentModel.fromMap(data);
      cache.payments[recordId] = model;
      cache.payments.refresh();
    } else if (canonical == SyncEntity.customer) {
      final model = CustomerModel.fromMap(data);
      cache.customers[recordId] = model;
      cache.customers.refresh();
    } else if (canonical == 'user') {
      final model = UserModel.fromMap(data);
      cache.users[recordId] = model;
      cache.users.refresh();
    } else if (canonical == 'vehicle' || canonical == 'vehicles') {
      final model = VehicleModel.fromMap(data);
      cache.vehicles[recordId] = model;
      cache.vehicles.refresh();
    } else if (canonical == SyncEntity.service) {
      final model = ServiceModel.fromMap(data);
      cache.services[recordId] = model;
      cache.services.refresh();
    } else if (canonical == SyncEntity.expenseCategory) {
      final model = ExpenseCategoryModel.fromMap(data);
      cache.expenseCategories[recordId] = model;
      cache.expenseCategories.refresh();
    }
  }

  void _removeFromDataCache(String entityType, String recordId) {
    final canonical = SyncEntity.canonical(entityType);
    final cache = DataCacheService.instance;
    if (canonical == 'activity' || canonical == 'activities') {
      cache.activities.remove(recordId);
      cache.activities.refresh();
    } else if (canonical == 'expense' || canonical == 'expenses') {
      cache.expenses.remove(recordId);
      cache.expenses.refresh();
    } else if (canonical == 'payment' || canonical == 'payments') {
      cache.payments.remove(recordId);
      cache.payments.refresh();
    } else if (canonical == 'customer' || canonical == 'customers') {
      cache.customers.remove(recordId);
      cache.customers.refresh();
    } else if (canonical == 'user' || canonical == 'users') {
      cache.users.remove(recordId);
      cache.users.refresh();
    } else if (canonical == 'vehicle' || canonical == 'vehicles') {
      cache.vehicles.remove(recordId);
      cache.vehicles.refresh();
    } else if (canonical == SyncEntity.service) {
      cache.services.remove(recordId);
      cache.services.refresh();
    } else if (canonical == SyncEntity.expenseCategory) {
      cache.expenseCategories.remove(recordId);
      cache.expenseCategories.refresh();
    }
  }

  Future<void> deleteSelectedRecords() async {
    if (selectedRecordKeys.isEmpty) return;
    if (!canManageRecords) {
      error.value = 'Permission denied to delete records.';
      errorSnackBar(
        title: 'Access Denied',
        message: 'You do not have permission to delete records.',
      );
      return;
    }

    final count = selectedRecordKeys.length;
    final user = LoginController.loginUser;
    final isAdmin =
        user.hasRole(UserRoles.admin) ||
        user.hasRole(UserRoles.superAdmin) ||
        Authz.can(Permissions.userDelete);

    if (!isAdmin) {
      final verified = await Get.dialog<bool>(
        AdminPasswordDialog(recordCount: count),
      );

      if (verified != true) {
        errorSnackBar(
          title: 'Cancelled',
          message: 'Admin verification failed or cancelled.',
        );
        return;
      }
    }

    isLoading.value = true;
    var deletedCount = 0;
    try {
      if (!OfflineStorage.isAvailable) return;

      final info = await OfflineStorage.instance.workspaces.current();
      if (info == null) return;

      for (final key in selectedRecordKeys.toList()) {
        final row = rows.firstWhereOrNull((r) => r.key == key);
        if (row == null) continue;

        if (SyncEntity.canonical(row.entityType) == SyncEntity.payment) {
          errorSnackBar(
            title: 'Payment Deletion Blocked',
            message:
                'Payment records cannot be deleted directly to preserve financial settlement history.',
          );
          continue;
        }

        if (row.status == UnsyncedRecordRow.notQueued) {
          try {
            await OfflineStorage.instance.records.delete(
              info.workspaceId,
              SyncEntity.canonical(row.entityType),
              row.recordId,
            );
            await OfflineStorage.instance.queue.remove(
              info.workspaceId,
              row.entityType,
              row.recordId,
            );
            _removeFromDataCache(row.entityType, row.recordId);
            deletedCount++;
            continue;
          } catch (e) {
            debugPrint('Orphan delete error: $e');
          }
        }

        try {
          if (row.conflictId != null) {
            await OfflineStorage.instance.conflicts.resolve(
              info.workspaceId,
              row.conflictId!,
              resolution: 'deleted',
            );
          }

          final outcome = await OfflineStorage.instance.deleteLocalOnly(
            entityType: row.entityType,
            recordId: row.recordId,
          );

          if (outcome == LocalDeleteOutcome.restoredBase) {
            final baseSnap = await OfflineStorage.instance.snapshots.get(
              info.workspaceId,
              row.entityType,
              row.recordId,
            );
            if (baseSnap != null) {
              _updateDataCache(row.entityType, row.recordId, baseSnap);
            }
          } else {
            _removeFromDataCache(row.entityType, row.recordId);
          }
        } catch (innerError) {
          debugPrint(
            'SyncRecordsController deleteLocalOnly fallback force-purge: $innerError',
          );
          try {
            await OfflineStorage.instance.queue.remove(
              info.workspaceId,
              row.entityType,
              row.recordId,
            );
            await OfflineStorage.instance.records.delete(
              info.workspaceId,
              SyncEntity.canonical(row.entityType),
              row.recordId,
            );
            _removeFromDataCache(row.entityType, row.recordId);
          } catch (purgeError) {
            debugPrint('SyncRecordsController force-purge error: $purgeError');
          }
        }
        deletedCount++;
      }

      clearSelection();
      successSnackBar(
        title: 'Success',
        message: '$deletedCount record${deletedCount > 1 ? 's' : ''} deleted successfully.',
      );
    } catch (e) {
      error.value = AppException.messageOf(e);
      errorSnackBar(title: 'Error', message: AppException.messageOf(e));
    } finally {
      isLoading.value = false;
    }
  }

  String customerName(UnsyncedRecordRow row) =>
      row.customerId.isEmpty ? '-' : _customerName(row.customerId);

  String vehicleName(UnsyncedRecordRow row) =>
      row.vehicleId.isEmpty ? '-' : _vehicleName(row.vehicleId);

  static String typeLabel(String entityType) {
    switch (SyncEntity.canonical(entityType)) {
      case SyncEntity.activity:
        return 'Activity';
      case SyncEntity.expense:
        return 'Expense';
      case SyncEntity.payment:
        return 'Payment';
      case SyncEntity.customer:
        return 'Customer';
      case SyncEntity.activityLocation:
        return 'Activity Location';
      case SyncEntity.expenseLocation:
        return 'Expense Location';
      case SyncEntity.user:
        return 'User';
      default:
        return entityType.isEmpty ? '-' : entityType;
    }
  }

  static String statusLabel(UnsyncedRecordRow row) {
    final base = _statusBase(row.status);
    return row.operation == SyncOperation.delete ? '$base (delete)' : base;
  }

  static String _statusBase(String status) {
    switch (status) {
      case QueueStatus.pending:
        return 'Pending';
      case QueueStatus.syncing:
        return 'Syncing';
      case QueueStatus.failed:
        return 'Failed';
      case QueueStatus.conflict:
        return 'Conflict';
      case QueueStatus.blocked:
        return 'Blocked';
      case UnsyncedRecordRow.notQueued:
        return 'Not queued';
      default:
        return status.isEmpty ? '-' : status;
    }
  }

  static Color statusColor(String status) {
    switch (status) {
      case QueueStatus.syncing:
        return Colors.blue.shade700;
      case QueueStatus.failed:
      case QueueStatus.conflict:
      case UnsyncedRecordRow.notQueued:
        return Colors.red.shade700;
      case QueueStatus.blocked:
        return Colors.deepOrange.shade700;
      default:
        return Colors.orange.shade800;
    }
  }
}

class _RecordEditDialog extends StatefulWidget {
  const _RecordEditDialog({required this.row, required this.controller});

  final UnsyncedRecordRow row;
  final SyncRecordsController controller;

  @override
  State<_RecordEditDialog> createState() => _RecordEditDialogState();
}

class _RecordEditDialogState extends State<_RecordEditDialog> {
  late final TextEditingController _noteController;

  @override
  void initState() {
    super.initState();
    _noteController = TextEditingController();
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        'Edit Record (${SyncRecordsController.typeLabel(widget.row.entityType)})',
      ),
      content: SizedBox(
        width: 350,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Record ID: ${widget.row.recordId}',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _noteController,
              decoration: const InputDecoration(
                labelText: 'Update Notes / Description / Data',
                border: OutlineInputBorder(),
              ),
              maxLines: 3,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Get.back(), child: const Text('Cancel')),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF1B5E20),
            foregroundColor: Colors.white,
          ),
          onPressed: () async {
            final text = _noteController.text.trim();
            if (text.isNotEmpty) {
              await widget.controller.saveEditedRecord(widget.row, {
                'note': text,
                'description': text,
              });
            }
            Get.back();
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class AdminPasswordDialog extends StatefulWidget {
  const AdminPasswordDialog({super.key, required this.recordCount});

  final int recordCount;

  @override
  State<AdminPasswordDialog> createState() => _AdminPasswordDialogState();
}

class _AdminPasswordDialogState extends State<AdminPasswordDialog> {
  final TextEditingController _passwordController = TextEditingController();
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _verifyAndConfirm() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    var verified = false;
    try {
      final user = FirebaseAuth.instance.currentUser;
      await AdminReauth.verify(
        email: user?.email,
        password: _passwordController.text,
        reauthenticate: (email, password) => user!.reauthenticateWithCredential(
          EmailAuthProvider.credential(email: email, password: password),
        ),
      );
      verified = true;
    } on AdminReauthException catch (e) {
      if (mounted) setState(() => _errorMessage = e.message);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }

    if (verified) Get.back(result: true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        'Confirm Admin Password (${widget.recordCount} Record${widget.recordCount > 1 ? 's' : ''})',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Deleting ${widget.recordCount} record${widget.recordCount > 1 ? 's' : ''} requires Admin password confirmation.',
            style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _passwordController,
            obscureText: true,
            decoration: InputDecoration(
              labelText: 'Admin Password',
              errorText: _errorMessage,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Get.back(result: false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.red.shade700,
            foregroundColor: Colors.white,
          ),
          onPressed: _isLoading ? null : _verifyAndConfirm,
          child: _isLoading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Confirm Delete'),
        ),
      ],
    );
  }
}
