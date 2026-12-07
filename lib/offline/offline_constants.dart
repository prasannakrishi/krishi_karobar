/// Shared vocabulary of the Offline Engine. Plain string constants (same
/// style as `ActivityStatus`) so values persist as readable text in Sembast.
class OfflineStores {
  OfflineStores._();

  static const String workspaceMeta = 'workspace_meta';
  static const String opsRecords = 'ops_records';
  static const String refSnapshot = 'ref_snapshot';
  static const String localSequences = 'local_sequences';
  static const String syncQueue = 'sync_queue';
  static const String syncConflicts = 'sync_conflicts';

  /// Rows a schema migration could not safely re-key. Kept intact (the full
  /// original value, its source store and key and the reason) and never
  /// deleted by migration or workspace cleanup.
  static const String migrationQuarantine = 'migration_quarantine';
}

class WorkspaceState {
  WorkspaceState._();

  /// The owner is signed in and may create/edit offline records.
  static const String active = 'active';

  /// Session ended while unsynced data remained. Records are kept and
  /// synchronized, but nothing new may be created until the owner returns.
  static const String locked = 'locked';
}

/// Entity types the queue can reference. The DAO layer accepts any
/// non-empty entity type, so a `user` adapter can be added later without
/// touching storage.
class SyncEntity {
  SyncEntity._();

  static const String customer = 'customer';
  static const String activity = 'activity';
  static const String expense = 'expense';
  static const String payment = 'payment';
  static const String user = 'user';

  /// Plural on purpose: the Settings controllers have always saved these
  /// local records under `vehicles` / `services`, so the adapters use the
  /// same keys and records already stored on devices are picked up instead
  /// of being orphaned by a rename.
  static const String vehicle = 'vehicles';
  static const String service = 'services';

  /// No controller wrote this type locally before its adapter existed, so
  /// it follows the reference-type spelling.
  static const String expenseCategory = 'expense_category';

  /// GPS location documents written next to an activity / expense.
  static const String activityLocation = 'activity_location';
  static const String expenseLocation = 'expense_location';

  /// One spelling per entity. Controllers historically used both plural
  /// collection names (`customers`) and singular names (`customer`); the
  /// local store keys records by type, so both spellings must map to one.
  static String canonical(String type) {
    switch (type.trim()) {
      case 'customers':
      case 'customer':
        return customer;
      case 'activities':
      case 'activity':
        return activity;
      case 'expenses':
      case 'expense':
        return expense;
      case 'payments':
      case 'payment':
        return payment;
      case 'users':
      case 'user':
        return user;
      case 'vehicles':
      case 'vehicle':
        return vehicle;
      case 'services':
      case 'service':
        return service;
      case 'expensecategories':
      case 'expense_categories':
      case 'expense_category':
        return expenseCategory;
      case 'activity_locations':
      case 'activity_location':
        return activityLocation;
      case 'expense_locations':
      case 'expense_location':
        return expenseLocation;
      default:
        return type.trim();
    }
  }
}

class SyncOperation {
  SyncOperation._();

  static const String create = 'create';
  static const String update = 'update';

  /// Tombstone: the record was deleted locally. The original record is kept
  /// (never discarded) until a later stage syncs the deletion.
  static const String delete = 'delete';
}

class QueueStatus {
  QueueStatus._();

  static const String pending = 'pending';
  static const String syncing = 'syncing';
  static const String failed = 'failed';
  static const String conflict = 'conflict';

  /// Waiting for a parent record (e.g. the customer of an activity).
  static const String blocked = 'blocked';
}

class ConflictType {
  ConflictType._();

  /// The immutable record id already exists on the server with
  /// incompatible data.
  static const String idConflict = 'id_conflict';

  /// The server copy changed after this workspace loaded it.
  static const String dataConflict = 'data_conflict';

  static const String parentMissing = 'parent_missing';

  /// Server-side due differs from the locally recorded `previousDue`.
  static const String paymentDueMismatch = 'payment_due_mismatch';

  static const String uidUnresolvable = 'uid_unresolvable';

  /// A local delete met a server copy that another device changed after this
  /// workspace loaded it. Nothing is deleted until the conflict is resolved.
  static const String deleteVsUpdate = 'delete_vs_update';

  /// A local update met a server copy that another device deleted.
  static const String updateVsDelete = 'update_vs_delete';
}

class ConflictStatus {
  ConflictStatus._();

  static const String open = 'open';
  static const String resolved = 'resolved';
}

class ConflictResolution {
  ConflictResolution._();

  static const String keepLocal = 'keep_local';
  static const String keepServer = 'keep_server';
  static const String merge = 'merge';
}

class SyncErrorCategory {
  SyncErrorCategory._();

  static const String unauthenticated = 'unauthenticated';
  static const String noAccess = 'no_access';
  static const String permission = 'permission';
  static const String recordNotFound = 'record_not_found';
  static const String recordAlreadyExists = 'record_already_exists';
  static const String uidConflict = 'uid_conflict';
  static const String dataConflict = 'data_conflict';
  static const String validation = 'validation';
  static const String network = 'network';
  static const String server = 'server';
  static const String unknown = 'unknown';

  /// The record waits for (or is blocked by) a parent record.
  static const String dependency = 'dependency';
}

/// Allowed queue status moves. The queue DAO refuses any other move, so a
/// stale writer (a second tab, a late retry) can never reopen a conflicted
/// entry or run an entry that is already in flight.
class QueueTransitions {
  QueueTransitions._();

  static const Map<String, Set<String>> _allowed = {
    QueueStatus.pending: {
      QueueStatus.pending,
      QueueStatus.syncing,
      QueueStatus.blocked,
      QueueStatus.failed,
      QueueStatus.conflict,
    },
    QueueStatus.syncing: {
      QueueStatus.pending,
      QueueStatus.blocked,
      QueueStatus.failed,
      QueueStatus.conflict,
    },
    QueueStatus.blocked: {
      QueueStatus.pending,
      QueueStatus.syncing,
      QueueStatus.blocked,
      QueueStatus.failed,
      QueueStatus.conflict,
    },
    QueueStatus.failed: {
      QueueStatus.pending,
      QueueStatus.syncing,
      QueueStatus.conflict,
    },
    // Only an explicit resolution (or reset) leaves a conflict.
    QueueStatus.conflict: {QueueStatus.pending},
  };

  static bool canMove(String from, String to) =>
      _allowed[from]?.contains(to) ?? false;
}

/// Read-only reference data kept so the UI works offline.
class ReferenceType {
  ReferenceType._();

  static const String vehicle = 'vehicle';
  static const String user = 'user';
  static const String service = 'service';
  static const String customer = 'customer';
  static const String activity = 'activity';
  static const String expense = 'expense';
  static const String payment = 'payment';
  static const String expenseCategory = 'expense_category';
  static const String activityLocation = 'activity_location';

  /// Collection names used by `DataCacheService` / controllers map to the
  /// one reference type the engine reads (`vehicles` -> `vehicle`).
  static String canonical(String type) {
    switch (type.trim()) {
      case 'vehicles':
        return vehicle;
      case 'users':
        return user;
      case 'services':
        return service;
      case 'customers':
        return customer;
      case 'activities':
        return activity;
      case 'expenses':
        return expense;
      case 'payments':
        return payment;
      case 'expensecategories':
      case 'expense_categories':
      case 'expenseCategory':
        return expenseCategory;
      case 'activity_locations':
        return activityLocation;
      default:
        return type.trim();
    }
  }
}

class OfflineBackoff {
  OfflineBackoff._();

  static const List<Duration> _steps = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 45),
    Duration(minutes: 2),
    Duration(minutes: 5),
    Duration(minutes: 15),
  ];

  static const Duration max = Duration(minutes: 30);

  /// Delay before retry number [attempt] (1-based).
  static Duration delayFor(int attempt) {
    if (attempt <= 0) return Duration.zero;
    if (attempt > _steps.length) return max;
    return _steps[attempt - 1];
  }
}

String nowUtcIso() => DateTime.now().toUtc().toIso8601String();
