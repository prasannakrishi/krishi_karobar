# Offline Refactoring Blueprint

**Repository:** `prasannakrishi/krishi_karobar`  
**Branch / commit:** `feature/record-sync-completion` @ `90e6986f233f279703fdb369eddb7de385e89539`  
**Companion Documents:** `OFFLINE_ARCHITECTURE_AUDIT.md` (Findings F1–F8), `OFFLINE_MODEL_COVERAGE_MATRIX.md`, `OFFLINE_MIGRATION_PLAN.md`.  
**Status:** Architecture Refinement & Blueprint (Phase 0.1 — Documentation Only)

---

## 1. Executive Summary

This blueprint defines the structural refactoring plan for transitioning Krishi Karobar App from Sembast to a **Drift SQLite Offline-First Architecture** on Android, while maintaining a **Firebase-only Online Architecture** on Flutter Web.

### Key Refactoring Goals:
1. **Single Source of Truth:** Replace duplicated Sembast stores (`ops_records` + `ref_snapshot`) with a single Drift SQLite table per entity on Android, paired with `record_sync_state`.
2. **Workspace-Scoped Composite Keys:** Enforce `workspaceId|entityType|recordId` composite primary keys across all local tables and outbox queues.
3. **Atomic Multi-Path Remote Sync:** Group Payment creation and Activity balance adjustments into a single atomic remote operation.
4. **DataCacheService as Reactive Projection:** Transform `DataCacheService` from a write-target into a read-only GetX projection over the underlying local database.

---

## 2. Evaluation of Database Storage Options

### Storage Architecture Comparison

| Metric | Option A: One Store / Table per Entity | Option B: Single Generic `records` Table |
|---|---|---|
| **Query Performance** | **High:** SQLite indexes on `customerId`, `vehicleId`, `createdAt` execute $O(\log N)$ lookups. | **Low:** Single text table requires scanning across all record types. |
| **Type Safety & Constraints** | **Strong:** Strongly-typed Drift columns (`IntColumn`, `DateTimeColumn`, `RealColumn`). | **Weak:** JSON text payloads inside generic text columns. |
| **Maintenance & Drift DAOs** | Dedicated entity DAOs (`CustomerDao`, `ActivityDao`, `PaymentDao`). | Single generic DAO. |
| **Recommendation** | **APPROVED:** Adopt Option A (Drift SQLite typed tables per entity) for Android. | Rejected for production relational engine. |

---

## 3. Corrected System & Sync Table Schemas (Drift Schema v3)

### System Table 1: `SyncOutboxTable` (`sync_outbox`)
```dart
class SyncOutboxTable extends Table {
  TextColumn get operationId => text()(); // UUID v4 GUID
  TextColumn get workspaceId => text()(); // environment|ownerUserId
  TextColumn get entityType => text()(); // customer, activity, expense, payment, user, vehicle, service
  TextColumn get recordId => text()(); // Business record GUID
  TextColumn get operation => text()(); // create, update, delete
  TextColumn get status => text()(); // pending, syncing, failed, conflict, blocked
  IntColumn get attemptCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get lastAttemptAt => dateTime().nullable()();
  DateTimeColumn get nextAttemptAt => dateTime().nullable()();
  TextColumn get lastError => text().nullable()();
  TextColumn get lastErrorCategory => text().nullable()();
  BoolColumn get uidClaimed => boolean().withDefault(const Constant(false))();
  TextColumn get payloadJson => text()();

  @override
  Set<Column> get primaryKey => {operationId};
}
```

### System Table 2: `RecordSyncStateTable` (`record_sync_state`)
```dart
class RecordSyncStateTable extends Table {
  TextColumn get workspaceId => text()();
  TextColumn get entityType => text()();
  TextColumn get recordId => text()();
  IntColumn get localRevision => integer().withDefault(const Constant(1))();
  IntColumn get serverVersion => integer().withDefault(const Constant(0))();
  TextColumn get baseUpdatedAt => text().nullable()();
  BoolColumn get isNew => boolean().withDefault(const Constant(true))();
  BoolColumn get isLocallyDeleted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {workspaceId, entityType, recordId};
}
```

### System Table 3: `PaymentAllocationsTable` (`payment_allocations`)
```dart
class PaymentAllocationsTable extends Table {
  TextColumn get id => text()(); // UUID v4 GUID
  TextColumn get paymentId => text().references(PaymentsTable, #id, onDelete: KeyAction.cascade)();
  TextColumn get activityId => text().references(ActivitiesTable, #id)();
  IntColumn get previousDue => integer()();
  IntColumn get paidAmount => integer()();
  IntColumn get discount => integer().withDefault(const Constant(0))();
  IntColumn get remainingDue => integer()();

  @override
  Set<Column> get primaryKey => {id};
}
```

---

## 4. Refactored Sync Mechanics & Failure Resolutions

### A. Window Eviction vs. Remote Delete (Refinement F1)
- Stream events for windowed queries (`activities: limitToLast(50)`, `expenses: limitToLast(100)`) emitting `child_removed` are classified as **query window evictions**, NOT server deletions.
- Local records and snapshots are preserved in Drift SQLite when evicted from a windowed stream listener.
- Genuine server deletions are confirmed via `readRecord` verification before marking `isLocallyDeleted = true`.

### B. Atomic Payment & Settlement Synchronization (Refinement F4)
- Local Payment creation and Activity balance adjustments commit in **one atomic Drift transaction**.
- During background sync, `SyncEngine` executes Payment creation and Activity balance updates as **one grouped multi-path remote write** (`FirebaseService.updateRecords`):
  ```json
  {
    "payments/PAY_01": { ... },
    "activities/ACT_01/paidAmount": 500,
    "activities/ACT_01/dueAmount": 0,
    "activities/ACT_01/status": "paid"
  }
  ```
- If the network drops during transmission, zero partial changes remain on Firebase RTDB.

### C. Dependency Waiting without Counter Inflation (Refinement F5)
- When a child record (e.g. Activity) waits for an unsynced parent (e.g. Customer), `SyncEngine` sets status to `QueueStatus.blocked`.
- Waiting for a parent dependency **does NOT increment `attemptCount`** or trigger backoff penalties.

---

## 5. Platform-Specific Repository Division

```
                          [CustomerRepository Interface]
                                       │
                 ┌─────────────────────┴─────────────────────┐
                 │                                           │
                 ▼                                           ▼
   [CustomerRepositoryDrift]                     [CustomerRepositoryWeb]
   (Android Local-First)                         (Web Direct Firebase)
   • Drift Transaction                            • Direct Firebase RTDB write
   • Outbox Queue Insert                          • Immediate Network Error handling
   • Instant Projection Refresh
```

---

## 6. Five-Stage Refactoring Sequence

### Stage 1: Correctness & Safety Fixes (No Schema Change)
- Correct `child_removed` window eviction handling in `DataCacheService`.
- Enforce workspace scope checks on snapshot writes.
- Block generic payment deletion in Sync Records UI.
- Move direct snapshot writes behind repository interface.

### Stage 2: Drift SQLite Integration & Schema v3 (Android Only)
- Benchmark Drift SQLite vs Sembast queries.
- Implement Drift database tables (`customers`, `activities`, `payments`, `payment_allocations`, `expenses`, `vehicles`, `users`, `services`, `sync_outbox`, `record_sync_state`).
- Execute idempotent Sembast-to-Drift migrator (`SembastToDriftMigrator`).

### Stage 3: DataCacheService as Reactive Projection
- Convert `DataCacheService` maps into GetX reactive projections over Drift SQLite streams on Android.
- Preserve existing public API for all 21 feature callers.

### Stage 4: Remote Synchronization Hardening
- Implement atomic multi-path updates for Payments and Activity settlements.
- Implement compare-and-set (`updateIfUnchanged`) gateway operations.
- Enforce parent-first create and child-first delete execution.

### Stage 5: Legacy Sembast Cleanup
- Archive legacy Sembast store files to `.bak` backup files.
- Remove Sembast DAOs from Android build pipeline.
