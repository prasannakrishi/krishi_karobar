import 'dart:async';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

import '../models/models.dart';
import '../offline/offline_constants.dart';
import '../offline/offline_models.dart';
import '../offline/offline_storage.dart';
import '../offline/core/workspace_access_user.dart';
import '../offline/core/workspace_scope.dart';
import '../utils/exceptions/app_exceptions.dart';
import '../utils/helper/nepali_date_time.dart';
import 'authorization_service.dart';
import 'firebase_service.dart';

/// In-memory projection of the business tables the CURRENT session is
/// allowed to see, for the existing observable UI state.
///
/// The cache owns no business data. Sembast (through `OfflineStorage` /
/// `LocalRecordRepository`) is the local source of truth: pending records and
/// tombstones are read from the repository, reference copies from the
/// reference-snapshot store, and a remote Firebase event is applied only when
/// no local record (pending edit or tombstone) exists for that id.
///
/// Two levels of scoping apply (spec section 22):
///   1. path level  - `Authz.canCachePath` decides whether a table loads at
///      all (guests load nothing, external users never load payments, ...).
///   2. record level - `_isInScope` keeps only the records the session may
///      see, and evicts a record that later moves out of scope.
class DataCacheService extends GetxController {
  static DataCacheService get instance => Get.find<DataCacheService>();

  DataCacheService({
    FirebaseService? firebaseService,
    String Function()? authUidProvider,
  }) : _firebaseService = firebaseService ?? FirebaseService(),
       _authUidProvider = authUidProvider ?? OfflineStorage.requireAuthUid;

  final FirebaseService _firebaseService;
  final String Function() _authUidProvider;

  /// Bumped whenever the projection is cleared. Work that started for an
  /// earlier session (a queued remote event, a slow location read) compares
  /// it before touching the maps, so it can never write into the next
  /// session's projection after a logout / relogin.
  int _generation = 0;

  /// Remote events are applied one after another: each one reads the local
  /// store first, so running them concurrently could let an older event
  /// finish after a newer one for the same record.
  Future<void> _eventTail = Future<void>.value();

  final users = <String, UserModel>{}.obs;
  final customers = <String, CustomerModel>{}.obs;
  final vehicles = <String, VehicleModel>{}.obs;
  final services = <String, ServiceModel>{}.obs;
  final activities = <String, ActivityModel>{}.obs;
  final payments = <String, PaymentModel>{}.obs;
  final expenses = <String, ExpenseModel>{}.obs;
  final expenseCategories = <String, ExpenseCategoryModel>{}.obs;
  final Map<String, Map<String, dynamic>> _activityLocations = {};

  final List<StreamSubscription<DatabaseEvent>> _listeners = [];

  Future<void>? _initFuture;
  bool _isInitialized = false;
  UserModel? _currentUser;

  bool get isInitialized => _isInitialized;

  @override
  bool get hasListeners => _listeners.isNotEmpty;

  UserModel? get currentUser => _currentUser;

  Future<void> initializeForUser(UserModel user) async {
    if (user.isGuest || !Authz.isSessionValid(actor: user)) {
      await clearCache();
      _currentUser = user;
      return;
    }

    if (_isInitialized && _currentUser?.id == user.id) {
      return;
    }

    if (_initFuture != null) {
      await _initFuture;
      if (_isInitialized && _currentUser?.id == user.id) {
        return;
      }
    }

    _currentUser = user;
    _initFuture = _initialize(user);

    try {
      await _initFuture;
    } finally {
      _initFuture = null;
    }
  }

  Future<void> _initialize(UserModel user) async {
    try {
      await _cancelListeners();
      await _clearData();

      // 1. Load local snapshots and ops first for instant offline startup
      await _loadLocalSnapshotsAndOps(user);

      // 2. Attach real-time Firebase listeners asynchronously in background
      _setupCache<VehicleModel>(
        user: user,
        path: 'vehicles',
        cache: vehicles,
        fromMap: VehicleModel.fromMap,
      );
      _setupCache<UserModel>(
        user: user,
        path: 'users',
        cache: users,
        fromMap: UserModel.fromMap,
      );
      _setupCache<CustomerModel>(
        user: user,
        path: 'customers',
        cache: customers,
        fromMap: CustomerModel.fromMap,
      );
      _setupCache<ServiceModel>(
        user: user,
        path: 'services',
        cache: services,
        fromMap: ServiceModel.fromMap,
      );
      _setupCache<ActivityModel>(
        user: user,
        path: 'activities',
        cache: activities,
        fromMap: ActivityModel.fromMap,
      );
      _setupCache<PaymentModel>(
        user: user,
        path: 'payments',
        cache: payments,
        fromMap: PaymentModel.fromMap,
      );
      _setupCache<ExpenseModel>(
        user: user,
        path: 'expenses',
        cache: expenses,
        fromMap: ExpenseModel.fromMap,
      );
      _setupCache<ExpenseCategoryModel>(
        user: user,
        path: 'expensecategories',
        cache: expenseCategories,
        fromMap: ExpenseCategoryModel.fromMap,
      );

      if (Authz.canCachePath('activity_locations', actor: user)) {
        _setupActivityLocationsCache();
      }

      _currentUser = user;
      _isInitialized = true;

      try {
        if (OfflineStorage.isAvailable && user.id.isNotEmpty) {
          final scope = WorkspaceScope.forCurrentEnvironment(
            ownerUserId: user.id,
            authUid: _authUidProvider(),
          );
          // The access profile is part of opening the workspace: without it
          // every local write is refused until something else supplies it.
          await OfflineStorage.instance.activateWorkspace(
            scope,
            ownerPhone: user.phone,
            access: workspaceAccessFor(
              user,
              ownedVehicleIds: vehicles.values
                  .where((vehicle) => vehicle.ownerId == user.id)
                  .map((vehicle) => vehicle.id),
            ),
          );
          debugPrint(
            '[SYNC_ENGINE_STARTED] Workspace activated successfully for user=${user.id}',
          );
        }
      } catch (e) {
        debugPrint('DataCacheService activateWorkspace notice: $e');
      }
    } catch (error) {
      _isInitialized = false;
      _currentUser = null;
      _logError('initializing cache', null, error);
      rethrow;
    }
  }

  Future<void> _loadLocalSnapshotsAndOps(UserModel user) async {
    if (!OfflineStorage.isAvailable || user.id.isEmpty) return;

    // 1. Reference copies verified against Firebase earlier (read-only).
    try {
      await _projectReferenceSnapshots(user);
    } catch (e) {
      debugPrint('DataCacheService local snapshot load notice: $e');
    }

    // 2. Pending local records and tombstones win over any reference copy.
    try {
      await _projectLocalRecords(user);
    } catch (e) {
      debugPrint('DataCacheService local record load notice: $e');
    }

    _refreshAll();
  }

  /// Loads the owner's reference snapshots into the maps. They live in the
  /// owner's global namespace (see `OfflineStorage.snapshotNamespace`).
  Future<void> _projectReferenceSnapshots(UserModel user) async {
    Future<void> load<T>(
      String path,
      RxMap<String, T> cache,
      T Function(Map<String, dynamic>) fromMap,
      String Function(T) idOf, {
      bool Function(T)? isVisible,
    }) async {
      // The path rule the remote listeners use: a snapshot stored under an
      // earlier role must not outlive the permission to read the table.
      if (!Authz.canCachePath(path, actor: user)) return;

      final rows = await OfflineStorage.instance.listReferenceSnapshots(
        ownerUserId: user.id,
        type: path,
      );

      for (final data in rows) {
        try {
          final record = fromMap(Map<String, dynamic>.from(data));
          if (isVisible == null || isVisible(record)) {
            cache[idOf(record)] = record;
          }
        } catch (e) {
          debugPrint('DataCacheService parse local $path snapshot error: $e');
        }
      }
    }

    await load<VehicleModel>(
      'vehicles',
      vehicles,
      VehicleModel.fromMap,
      (record) => record.id,
      isVisible: (record) => Authz.canViewVehicle(record, actor: user),
    );
    // Same record-level rule the remote listeners apply (`_isInScope`):
    // vehicles are loaded first because the user and activity rules read them.
    await load<UserModel>(
      'users',
      users,
      UserModel.fromMap,
      (record) => record.id,
      isVisible: (record) => _isInScope('users', record),
    );
    await load<ServiceModel>(
      'services',
      services,
      ServiceModel.fromMap,
      (record) => record.id,
    );
    await load<CustomerModel>(
      'customers',
      customers,
      CustomerModel.fromMap,
      (record) => record.id,
    );
    await load<ActivityModel>(
      'activities',
      activities,
      ActivityModel.fromMap,
      (record) => record.id,
      isVisible: (record) => _isInScope('activities', record),
    );
    await load<PaymentModel>(
      'payments',
      payments,
      PaymentModel.fromMap,
      (record) => record.id,
    );
    await load<ExpenseModel>(
      'expenses',
      expenses,
      ExpenseModel.fromMap,
      (record) => record.id,
    );
    await load<ExpenseCategoryModel>(
      'expensecategories',
      expenseCategories,
      ExpenseCategoryModel.fromMap,
      (record) => record.id,
    );
  }

  /// Applies the repository's pending records and tombstones to the maps.
  /// A tombstoned record is removed; any other pending record replaces what
  /// is projected for its id. Pending records are NOT filtered by
  /// `canCachePath`: a user's own unsynced write (for example a driver's
  /// expense) must stay visible even where the table is not listed remotely.
  Future<void> _projectLocalRecords(UserModel user, {int? generation}) async {
    final records = await OfflineStorage.instance.localRecords.listRecords(
      _projectionScope(user),
      allowUnopenedWorkspace: true,
    );

    if (generation != null && generation != _generation) return;

    for (final record in records) {
      if (record.isDeleted) {
        _dropTombstonedFromCache(record.entityType, record.recordId);
      } else {
        _projectLocalRecord(user, record);
      }
    }
  }

  void _projectLocalRecord(UserModel user, LocalRecord record) {
    final id = record.recordId;

    // A pending record can be a partial patch (for example only
    // `recentVehicleIds` of a user). It is laid over the record already
    // projected, so a patch never replaces a complete record with an
    // empty-looking one.
    Map<String, dynamic> merged(Map<String, dynamic>? base) => {
      ...?base,
      ...record.data,
    };

    try {
      switch (SyncEntity.canonical(record.entityType)) {
        case SyncEntity.activity:
          final activity = ActivityModel.fromMap(
            merged(activities[id]?.toMap()),
          );
          activities[activity.id] = activity;
          break;
        case SyncEntity.expense:
          final expense = ExpenseModel.fromMap(merged(expenses[id]?.toMap()));
          expenses[expense.id] = expense;
          break;
        case SyncEntity.customer:
          final customer = CustomerModel.fromMap(
            merged(customers[id]?.toMap()),
          );
          customers[customer.id] = customer;
          break;
        case SyncEntity.payment:
          final payment = PaymentModel.fromMap(merged(payments[id]?.toMap()));
          payments[payment.id] = payment;
          break;
        case SyncEntity.user:
          final person = UserModel.fromMap(merged(users[id]?.toMap()));
          users[person.id] = person;
          break;
        case SyncEntity.vehicle:
          final vehicle = VehicleModel.fromMap(merged(vehicles[id]?.toMap()));
          if (Authz.canViewVehicle(vehicle, actor: user)) {
            vehicles[vehicle.id] = vehicle;
          }
          break;
        case SyncEntity.service:
          final service = ServiceModel.fromMap(merged(services[id]?.toMap()));
          services[service.id] = service;
          break;
        case SyncEntity.expenseCategory:
          final category = ExpenseCategoryModel.fromMap(
            merged(expenseCategories[id]?.toMap()),
          );
          expenseCategories[category.id] = category;
          break;
      }
    } catch (e) {
      debugPrint(
        'DataCacheService parse local ${record.entityType}/$id error: $e',
      );
    }
  }

  void _refreshAll() {
    users.refresh();
    customers.refresh();
    vehicles.refresh();
    services.refresh();
    activities.refresh();
    payments.refresh();
    expenses.refresh();
    expenseCategories.refresh();
  }

  /// Workspace scope of the session being projected: `environment|owner`.
  WorkspaceScope _projectionScope(UserModel user) {
    return WorkspaceScope.forCurrentEnvironment(
      ownerUserId: user.id,
      authUid: _authUidProvider(),
    );
  }

  /// The local record (pending edit or tombstone) for [path]/[id], or `null`.
  Future<LocalRecord?> _localRecord(String path, String id) async {
    final user = _currentUser;
    if (!OfflineStorage.isAvailable || user == null || user.id.isEmpty) {
      return null;
    }

    return OfflineStorage.instance.localRecords.getRecord(
      _projectionScope(user),
      SyncEntity.canonical(path),
      id,
      allowUnopenedWorkspace: true,
    );
  }

  /// Re-reads pending local records and tombstones from the repository and
  /// applies them to the projection: records saved, edited or deleted
  /// locally since the cache was built. Reads only; nothing is written.
  Future<void> refreshLocalProjection() async {
    final user = _currentUser;
    if (user == null || !OfflineStorage.isAvailable) return;

    await _projectLocalRecords(user, generation: _generation);
    _refreshAll();
  }

  /// Removes a locally deleted record from the matching cache map.
  void _dropTombstonedFromCache(String entityType, String recordId) {
    switch (SyncEntity.canonical(entityType)) {
      case SyncEntity.activity:
        activities.remove(recordId);
        break;
      case SyncEntity.expense:
        expenses.remove(recordId);
        break;
      case SyncEntity.payment:
        payments.remove(recordId);
        break;
      case SyncEntity.customer:
        customers.remove(recordId);
        break;
      case SyncEntity.user:
        users.remove(recordId);
        break;
      case SyncEntity.vehicle:
        vehicles.remove(recordId);
        break;
      case SyncEntity.service:
        services.remove(recordId);
        break;
      case SyncEntity.expenseCategory:
        expenseCategories.remove(recordId);
        break;
    }
  }

  Future<void> _setupCache<T>({
    required UserModel user,
    required String path,
    required RxMap<String, T> cache,
    required T Function(Map<String, dynamic>) fromMap,
    int? limitToLast,
  }) async {
    if (!Authz.canCachePath(path, actor: user)) return;

    final isWindowed = limitToLast != null;

    try {
      final query = _firebaseService.getQuery(path, limitToLast: limitToLast);

      _listeners.add(
        query.onChildAdded.listen(
          (event) => _handleChildAdded(
            path: path,
            cache: cache,
            snapshot: event.snapshot,
            fromMap: fromMap,
          ),
          onError: (e) =>
              debugPrint('DataCacheService $path onChildAdded notice: $e'),
        ),
      );

      _listeners.add(
        query.onChildChanged.listen(
          (event) => _handleChildChanged(
            path: path,
            cache: cache,
            snapshot: event.snapshot,
            fromMap: fromMap,
          ),
          onError: (e) =>
              debugPrint('DataCacheService $path onChildChanged notice: $e'),
        ),
      );

      _listeners.add(
        query.onChildRemoved.listen(
          (event) => _handleChildRemoved(
            path: path,
            cache: cache,
            snapshot: event.snapshot,
            isWindowed: isWindowed,
          ),
          onError: (e) =>
              debugPrint('DataCacheService $path onChildRemoved notice: $e'),
        ),
      );
    } catch (e) {
      debugPrint('DataCacheService _setupCache notice for $path: $e');
    }
  }

  /// Test seam: runs a remote child_added/child_changed value through the
  /// same ordered, session-guarded path a Firebase event takes.
  @visibleForTesting
  Future<void> debugApplyRemote<T>({
    required String path,
    required Map<String, dynamic> data,
    required T Function(Map<String, dynamic>) fromMap,
  }) {
    return _enqueueEvent(
      (generation) => _addToCache(
        path: path,
        cache: getCache<T>(path),
        data: data,
        fromMap: fromMap,
        generation: generation,
      ),
    );
  }

  /// Test seam: a non-windowed remote child_removed.
  @visibleForTesting
  Future<void> debugRemoveRemote<T>({
    required String path,
    required String id,
  }) {
    return _enqueueEvent(
      (generation) => _removeFromCache(
        path: path,
        cache: getCache<T>(path),
        id: id,
        generation: generation,
      ),
    );
  }

  /// Test seam: queues arbitrary work on the remote-event queue (for
  /// example a gate that holds later events back).
  @visibleForTesting
  Future<void> debugEnqueueEvent(Future<void> Function() work) =>
      _enqueueEvent((_) => work());

  /// Runs [work] after every earlier remote event, unless the session it was
  /// queued for has ended. Errors are logged, never thrown, so one bad event
  /// cannot stop the ones behind it. The returned future completes when the
  /// work is done.
  Future<void> _enqueueEvent(Future<void> Function(int generation) work) {
    final generation = _generation;

    final run = _eventTail.then((_) async {
      if (generation != _generation) return;

      try {
        await work(generation);
      } catch (error) {
        debugPrint('DataCacheService remote event notice: $error');
      }
    });

    _eventTail = run;
    return run;
  }

  void _handleChildAdded<T>({
    required String path,
    required RxMap<String, T> cache,
    required DataSnapshot snapshot,
    required T Function(Map<String, dynamic>) fromMap,
  }) {
    _applyRemoteChild(
      path: path,
      cache: cache,
      snapshot: snapshot,
      fromMap: fromMap,
    );
  }

  void _handleChildChanged<T>({
    required String path,
    required RxMap<String, T> cache,
    required DataSnapshot snapshot,
    required T Function(Map<String, dynamic>) fromMap,
  }) {
    _applyRemoteChild(
      path: path,
      cache: cache,
      snapshot: snapshot,
      fromMap: fromMap,
    );
  }

  void _applyRemoteChild<T>({
    required String path,
    required RxMap<String, T> cache,
    required DataSnapshot snapshot,
    required T Function(Map<String, dynamic>) fromMap,
  }) {
    final data = _snapshotToMap(snapshot);

    unawaited(
      _enqueueEvent(
        (generation) => _addToCache(
          path: path,
          cache: cache,
          data: data,
          fromMap: fromMap,
          generation: generation,
        ),
      ),
    );
  }

  void _handleChildRemoved<T>({
    required String path,
    required RxMap<String, T> cache,
    required DataSnapshot snapshot,
    bool isWindowed = false,
  }) {
    if (isWindowed) {
      // F1: Windowed queries (limitToLast 50/100): child_removed is query window eviction, NOT remote deletion.
      // Never delete local reference snapshot or remove valid local records.
      return;
    }

    final id = snapshot.key?.trim();

    if (id == null || id.isEmpty) return;

    unawaited(
      _enqueueEvent(
        (generation) => _removeFromCache(
          path: path,
          cache: cache,
          id: id,
          generation: generation,
        ),
      ),
    );
  }

  /// Firebase no longer has the record. A pending local edit is kept (the
  /// sync engine raises the conflict); otherwise the projection and its
  /// reference copy go, so the record does not come back from the snapshot
  /// after a restart.
  Future<void> _removeFromCache<T>({
    required String path,
    required RxMap<String, T> cache,
    required String id,
    required int generation,
  }) async {
    final local = await _localRecord(path, id);

    if (generation != _generation) return;
    if (local != null && !local.isDeleted) return;

    cache.remove(id);

    // A tombstone carries its own copy of the record and is cleaned up by the
    // sync engine once the delete is acknowledged; only a record with no
    // local row at all loses its reference snapshot here.
    if (local != null) return;

    final user = _currentUser;
    if (OfflineStorage.isAvailable && user != null && user.id.isNotEmpty) {
      await OfflineStorage.instance.removeReferenceSnapshot(
        workspaceId: OfflineStorage.snapshotNamespace(user.id),
        type: path,
        recordId: id,
      );
    }
  }

  Future<void> _addToCache<T>({
    required String path,
    required RxMap<String, T> cache,
    required Map<String, dynamic> data,
    required T Function(Map<String, dynamic>) fromMap,
    required int generation,
  }) async {
    final id = data['id']?.toString().trim();

    if (id == null || id.isEmpty) return;

    if (T == UserModel && id == UserModel.systemUser.id) {
      return;
    }

    final T record;

    try {
      record = fromMap(data);
    } catch (error) {
      // A corrupt record is skipped, never stored as a valid-looking empty
      // one (spec section 24).
      _logError(
        'parsing record $id',
        path,
        DataValidationException(
          code: 'model-parse-failed',
          details: '$path/$id :: $error',
        ),
      );
      return;
    }

    if (!_isInScope(path, record)) {
      cache.remove(id);
      return;
    }

    if (record is ActivityModel && _activityLocations.containsKey(id)) {
      final locs = _activityLocations[id]!;
      if (locs['startLocation'] != null && locs['startLocation'] is Map) {
        record.startLocation = ActivityLocationModel.fromMap(
          Map<String, dynamic>.from(locs['startLocation'] as Map),
        );
      }
      if (locs['stopLocation'] != null && locs['stopLocation'] is Map) {
        record.stopLocation = ActivityLocationModel.fromMap(
          Map<String, dynamic>.from(locs['stopLocation'] as Map),
        );
      }
    }

    final LocalRecord? local;

    try {
      local = await _localRecord(path, id);
    } catch (e) {
      // Could not prove there is no unsynced local edit: keep the cached
      // copy instead of risking an overwrite of it by the remote value.
      debugPrint('DataCacheService local edit check failed for $path/$id: $e');
      return;
    }

    // The session ended while the local store was being read.
    if (generation != _generation) return;

    // A pending local edit or a local tombstone is newer than this remote
    // value: the local record wins, nothing is shown over it.
    if (local != null) return;

    cache[id] = record;

    final user = _currentUser;
    if (OfflineStorage.isAvailable && user != null && user.id.isNotEmpty) {
      unawaited(
        OfflineStorage.instance
            .putReferenceSnapshot(
              workspaceId: OfflineStorage.snapshotNamespace(user.id),
              type: path,
              recordId: id,
              data: data,
            )
            .catchError((Object e) {
              debugPrint('DataCacheService snapshot save notice: $e');
            }),
      );
    }
  }

  /// Record-level read scope for the current session.
  bool _isInScope<T>(String path, T record) {
    final user = _currentUser;

    if (user == null) return false;

    if (record is VehicleModel) {
      return Authz.canViewVehicle(record, actor: user);
    }

    if (record is ActivityModel) {
      if (!Authz.canViewActivity(
        record,
        vehicles[record.vehicleId],
        actor: user,
      )) {
        return false;
      }
      final isToday =
          isTodayDateTime(record.createdAt) ||
          isTodayDateTime(record.startTime);
      final hasDue = (record.amount - record.paidAmount) > 0;
      final isLive = record.isLive;
      return isToday || hasDue || isLive;
    }

    if (record is UserModel) {
      if (record.id == user.id) return true;
      if (Authz.can(Permissions.userView, actor: user)) return true;

      // Without user.view a session still needs the names of the people
      // attached to the vehicles it can see.
      return vehicles.values.any(
        (vehicle) =>
            vehicle.ownerId == record.id ||
            vehicle.driverId == record.id ||
            vehicle.supervisorId == record.id,
      );
    }

    return true;
  }

  Map<String, dynamic> _snapshotToMap(DataSnapshot snapshot) {
    final value = snapshot.value;

    if (value is! Map) return {};

    final data = Map<String, dynamic>.from(value);
    data['id'] ??= snapshot.key;

    return data;
  }

  Future<void> clearCache() async {
    await _cancelListeners();
    await _clearData();

    _currentUser = null;
    _isInitialized = false;
    _initFuture = null;
  }

  Future<void> _clearData() async {
    // Invalidates queued remote events and in-flight local reads of the
    // session being cleared.
    _generation++;
    users.clear();
    customers.clear();
    vehicles.clear();
    services.clear();
    activities.clear();
    payments.clear();
    expenses.clear();
    expenseCategories.clear();
    _activityLocations.clear();
  }

  Future<void> _setupActivityLocationsCache() async {
    try {
      final query = _firebaseService.getQuery(
        'activity_locations',
        limitToLast: 50,
      );
      final snapshot = await query.get().timeout(const Duration(seconds: 2));
      if (snapshot.exists && snapshot.value is Map) {
        final value = Map<Object?, Object?>.from(snapshot.value as Map);
        for (final entry in value.entries) {
          if (entry.value is! Map) continue;
          final id = entry.key?.toString().trim();
          if (id == null || id.isEmpty) continue;
          final data = Map<String, dynamic>.from(entry.value as Map);
          _activityLocations[id] = data;
          _mergeLocationToActivity(id, data);
        }
      }

      _listeners.add(
        query.onChildAdded.listen((event) {
          final id = event.snapshot.key?.trim();
          if (id == null || id.isEmpty || event.snapshot.value is! Map) return;
          final data = Map<String, dynamic>.from(event.snapshot.value as Map);
          _activityLocations[id] = data;
          _mergeLocationToActivity(id, data);
        }),
      );

      _listeners.add(
        query.onChildChanged.listen((event) {
          final id = event.snapshot.key?.trim();
          if (id == null || id.isEmpty || event.snapshot.value is! Map) return;
          final data = Map<String, dynamic>.from(event.snapshot.value as Map);
          _activityLocations[id] = data;
          _mergeLocationToActivity(id, data);
        }),
      );
    } catch (error) {
      _logError('loading', 'activity_locations', error);
    }
  }

  void _mergeLocationToActivity(String id, Map<String, dynamic> data) {
    final activity = activities[id];
    if (activity != null) {
      if (data['startLocation'] != null && data['startLocation'] is Map) {
        activity.startLocation = ActivityLocationModel.fromMap(
          Map<String, dynamic>.from(data['startLocation'] as Map),
        );
      }
      if (data['stopLocation'] != null && data['stopLocation'] is Map) {
        activity.stopLocation = ActivityLocationModel.fromMap(
          Map<String, dynamic>.from(data['stopLocation'] as Map),
        );
      }
      activities[id] = activity;
      activities.refresh();
    }
  }

  Future<void> _cancelListeners() async {
    if (_listeners.isEmpty) return;

    final listeners = List<StreamSubscription<DatabaseEvent>>.from(_listeners);

    _listeners.clear();

    await Future.wait(listeners.map((listener) => listener.cancel()));
  }

  RxMap<String, T> getCache<T>(String path) {
    switch (path.trim().toLowerCase()) {
      case 'users':
        return users as RxMap<String, T>;
      case 'customers':
        return customers as RxMap<String, T>;
      case 'vehicles':
        return vehicles as RxMap<String, T>;
      case 'services':
        return services as RxMap<String, T>;
      case 'activities':
        return activities as RxMap<String, T>;
      case 'payments':
        return payments as RxMap<String, T>;
      default:
        throw UnsupportedError('Unsupported cache path: $path');
    }
  }

  List<T> getCachedRecords<T>(String path) {
    return getCache<T>(path).values.toList();
  }

  T? getCachedRecord<T>(String path, String id) {
    return getCache<T>(path)[id.trim()];
  }

  T? getRecordByValue<T>(String path, bool Function(T item) test) {
    for (final item in getCache<T>(path).values) {
      if (test(item)) return item;
    }
    return null;
  }

  void _logError(String operation, String? path, Object error) {
    if (!kDebugMode) return;

    final location = path == null ? '' : ' [$path]';

    debugPrint(
      'DataCacheService: Error $operation$location: '
      '${AppException.from(error)}',
    );
  }

  @override
  void onClose() {
    for (final listener in _listeners) {
      listener.cancel();
    }

    _listeners.clear();

    super.onClose();
  }
}
