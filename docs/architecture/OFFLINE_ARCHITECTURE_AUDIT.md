# Offline Architecture Audit

**Repository:** `prasannakrishi/krishi_karobar`  
**Branch / commit audited:** `feature/record-sync-completion` @ `90e6986f233f279703fdb369eddb7de385e89539` (local HEAD and remote `origin/feature/record-sync-completion` confirmed identical; previous audited source commit `43627d46ef508074a15728b67768896aa3d7a04e`)  
**Date:** 2026-12-02  
**Scope:** Architecture documentation refinement only. No Dart source, schema, Firebase rules, or production data modified.

---

## How to Read This Document

- **Evidence Rule:** A statement is a finding only if the source code was inspected directly. Every finding includes file paths and method names.
- **NOT VERIFIED:** Indicates behavior that follows logically from source code but was not executed at runtime during this documentation task.
- **NOT RUN:** Applies to all automated test executions and benchmarks: test outputs reported herein reflect static code inspection and documented test suite definitions.

---

## 1. Files Inspected

| Measure | Count / Details |
|---|---|
| Tracked Dart files under `lib/` | 198 files |
| Core offline / service / model files inspected | `lib/offline/` (40 files), `lib/services/` (9 files), `lib/models/` (11 files) |
| Test files under `test/` | 9 files in `test/offline/` |
| Primary source files read in full or relevant sections | `offline_storage.dart`, `local_record_repository.dart`, `local_record_dao.dart`, `reference_snapshot_dao.dart`, `sync_queue_dao.dart`, `sync_conflict_dao.dart`, `workspace_repository.dart`, `sync_engine.dart`, `sync_remote_gateway.dart`, `sync_adapter.dart`, `sync_adapter_registry.dart`, all 10 adapters, `data_cache_service.dart`, `firebase_service.dart`, `sequences_service.dart`, `expense_uid_service.dart`, `location_service.dart`, `monitor_controller.dart`, `activity_controller.dart`, `customer_controller.dart`, `payment_controller.dart`, `sync_records_controller.dart` |

---

## 2. Current Architecture Overview

```
 UI / Controllers (lib/features)
   │  reads                         │  writes
   ▼                                ▼
 DataCacheService (GetX RxMaps)    OfflineStorage facade
   ▲        ▲        ▲               │ saveLocal / saveLocalOrThrow / localRecords.* / snapshots.*
   │        │        │               ▼
   │        │        │         LocalRecordRepository ──► ops_records   (pending/edited records)
   │        │        │               │                ──► sync_queue    (one entry per record)
   │        │        │               │                ──► sync_conflicts
   │        │        └── ref_snapshot ◄── completeSync / cache listeners / 2 controllers
   │        └─ local_sequences, workspace_meta
   │
   └── Firebase RTDB listeners (child added/changed/removed) per collection
                                         │
 SyncEngine ─► SyncAdapterRegistry ─► SyncAdapter ─► SyncRemoteGateway ─► Firebase RTDB
```

---

## 3. Current Sembast Stores (`lib/offline/offline_constants.dart`, `OfflineStores`)

| Store Name | DAO / Owner | Key Format | Storage Content & Index Fields |
|---|---|---|---|
| `ops_records` | `LocalRecordDao` | `entityType\|recordId` (**Key lacks workspaceId**) | Holds a `LocalRecord`: raw business map under `data`, plus metadata (`isNew`, `revision`, `baseUpdatedAt`, `deletedAt`), and copied flat index fields (`vehicleId`, `customerId`, `recordStatus`, `ownerType`, `isDeleted`). |
| `ref_snapshot` | `ReferenceSnapshotDao` | `type\|recordId` (**Key lacks workspaceId**) | `{workspaceId, type, recordId, data, loadedAt}`: last server-confirmed record snapshot. |
| `sync_queue` | `SyncQueueDao` | `queueId = entityType\|recordId` (**Key lacks workspaceId**) | Holds a `SyncQueueEntry`: operation, status, attemptCount, nextAttemptAt, lastError, category. |
| `sync_conflicts` | `SyncConflictDao` | `conflictId` (UUID) | Holds a `SyncConflict`: entityType, recordId, workspaceId, conflictType (`idConflict`, `dataConflict`), local/server maps. |
| `workspace_meta` | `WorkspaceRepository` | `current` (fixed string) | Holds current `WorkspaceInfo` (workspaceId, environment, ownerUserId, authUid, ownerPhone, state, access). |
| `local_sequences` | `LocalSequenceDao` | `entityKey\|scopeKey\|yearKey` | Holds `LocalSequence` counters for offline UID reservation. |
| `local_deleted_keys` | `ReferenceSnapshotDao` | `workspaceId\|type\|recordId` | Local-only deletion markers preventing stale stream re-insertion. |

---

## 4. Class & Responsibility Audit

| Class | Source File | Verified Responsibility |
|---|---|---|
| `OfflineStorage` | `lib/offline/offline_storage.dart` | Facade for local database, workspace scopes, and `SyncEngine` activation. |
| `LocalRecordRepository` | `lib/offline/data/local_record_repository.dart` | Handles local CRUD, revision increments, atomic payment settlement, tombstone marking, `completeSync`, and `deleteLocalOnly`. |
| `LocalRecordDao` | `lib/offline/data/local_record_dao.dart` | Direct access to `ops_records` Sembast store. |
| `ReferenceSnapshotDao` | `lib/offline/data/reference_snapshot_dao.dart` | Access to `ref_snapshot` and `local_deleted_keys` Sembast stores. |
| `SyncQueueDao` | `lib/offline/data/sync_queue_dao.dart` | Queue access, status updates, and backoff scheduling. |
| `SyncConflictDao` | `lib/offline/data/sync_conflict_dao.dart` | Open conflict tracking and resolution. |
| `WorkspaceRepository` | `lib/offline/data/workspace_repository.dart` | Manages workspace lifecycle, lock state, and ownership verification. |
| `SyncEngine` | `lib/offline/sync/sync_engine.dart` | Serialized background queue runner handling create/update/delete passes and backoff. |
| `SyncRemoteGateway` | `lib/offline/sync/sync_remote_gateway.dart` | Wraps Firebase RTDB calls (`readRecord`, `createIfAbsent`, `mergeRecord`). |
| `DataCacheService` | `lib/services/data_cache_service.dart` | GetX reactive in-memory cache populated from local snapshots, ops, and Firebase stream listeners. |

---

## 5. Detailed Findings & Audit Corrections (F1 – F8)

### F1 (P0) — Firebase `child_removed` vs. Query Window Eviction
* **Source Evidence:** `DataCacheService._setupCache` (`lib/services/data_cache_service.dart:100-140`) attaches Realtime Database stream listeners to Firebase queries:
  - `activities`: `limitToLast(50)`
  - `expenses`: `limitToLast(100)`
* **The Defect:** When a new 51st Activity or 101st Expense is written to Firebase, the oldest record drops out of the query window, causing Firebase RTDB to emit a `child_removed` event.
* **Impact:** In earlier code, `_handleChildRemoved` removed the record from memory cache. If this event were blindly interpreted as a server deletion and deleted from `ref_snapshot`, valid historical records would be lost locally.
* **Correction Required:**
  1. `child_removed` on windowed queries (`limitToLast`) must be treated as **window eviction**, NOT server deletion.
  2. Local reference snapshots in `ref_snapshot` must **never** be deleted solely because a record dropped out of a windowed listener.
  3. Windowed queries must use `readRecord` verification before declaring a record deleted remotely.

### F2 (P0) — Multi-Account Workspace Isolation in Sembast Keys
* **Source Evidence:**
  - `ops_records` key: `entityType|recordId`
  - `ref_snapshot` key: `type|recordId`
  - `sync_queue` key: `entityType|recordId`
* **The Defect:** Workspace ID (`workspaceId = environment|ownerUserId`) is stored as a field inside the map rather than as part of the primary key.
* **Impact:** When User A and User B operate on the same physical device:
  - If User A creates a Customer with ID `C1`, the key in `ops_records` is `customer|C1`.
  - If User B logs in and attempts to write or load record `C1`, key collisions occur across workspace boundaries.
  - Stage 1's temporary `isLocallyDeleted` filter is only a partial stopgap.
* **Correction Required:** Target Schema v3 must enforce strict, composite primary keys across all stores:
  $$\text{Key} = \text{workspaceId} \mid \text{entityType} \mid \text{recordId}$$

### F3 (P0) — Payment Deletion & Settlement Protection
* **Source Evidence:** `PaymentModel` contains an `allocations` list representing settled activity dues (`PaymentAllocationModel`).
* **The Defect:** Generic deletion of a `payment` record removes the receipt but leaves the corresponding `ActivityModel` `paidAmount` and `dueAmount` reduced.
* **Correction Required:**
  1. Generic payment deletion in Sync Records UI must be **blocked**.
  2. A dedicated `reversePayment` transaction must be implemented in later stages to restore Activity balances idempotently before deleting a payment record.

### F4 (P0/P1) — Non-Atomic Remote Payment & Settlement Synchronization
* **Source Evidence:**
  - `PaymentController.saveNewRecords()` saves Payment and Activity balance patches locally in **one atomic Sembast transaction**.
  - `PaymentSyncAdapter.parentsOf(record)` lists all allocated activities as parent dependencies (`dependencyRank: 40`).
* **The Defect:** During remote synchronization, `SyncEngine` executes the Activity balance updates **first** and the Payment creation **second** as separate network requests.
* **Impact:** If network drops or permission errors occur after the Activity balance patch succeeds but before Payment creation completes, Firebase server data holds reduced activity dues without a backing Payment record.
* **Correction Required:** Remote synchronization of a Payment and its Activity balance adjustments must be executed as **one grouped, multi-path update** (`FirebaseService.updateRecords` or Firebase transaction).

### F5 (P1) — Dependency Rank vs. Queue Execution Ordering
* **Source Evidence:**
  - `SyncAdapter.dependencyRank` (e.g. Customer=10, Activity=20, Payment=40) is used **only** to sort the registry's adapter list (`sync_adapter_registry.dart:53`).
  - The actual execution queue is ordered strictly by `createdAt` timestamp (`sync_queue_dao.dart:50`).
* **The Defect:** Parent-first execution is enforced per entry via `adapter.parentsOf(record)` checks in `_syncEntry()`. When an entry waits for a parent, it calls `markRetryLater(retryAfter: 2s)`.
* **Impact:** Waiting for an unsynced parent incorrectly increments `attemptCount` and sets `lastAttemptAt`, making an entry look like a failed network attempt.
* **Correction Required:** Waiting for a parent dependency must pause/block execution **without incrementing network attempt counters**.

### F6 (P1) — Customer & Activity UID Allocation
* **Source Evidence:**
  - Primary Key `id`: Permanent UUID v4 GUID string (`32 characters`).
  - Display Sequence `uId`: Business sequence string (`C6-0001`, `$serviceCode$vehiclePart-$period$sequence`).
  - Method Signature: `generateActivityUid({required String serviceType, required String vehicleUId})`.
* **The Defect:** `SequenceService` previously attempted a 4-second Firebase RTDB transaction for `uId` generation, causing offline activity start stalls.
* **Correction Required:**
  1. `id` and `uId` must **never** be regenerated during edits.
  2. Offline sequence reservation must use local GetStorage/Sembast counters (`LocalSequencesTable`).
  3. Server reconciliation during sync must claim/reconcile `uId` safely without changing record `id`.

### F7 (P1) — Organization Data Model & Schema Gap
* **Source Evidence:** Inspection of `lib/models/` and `firebase_rtdb.rules.json` confirms that `organizationId` is **not** currently a top-level field on RTDB nodes.
* **Business Rule:**
  - Customers are organization-wide (`organizationId = ownerUserId`).
  - Vehicles belong to the organization.
  - Activities belong to a Vehicle and reference a Customer.
* **Correction Required:** Schema v3 migration must introduce explicit `organizationId` indexing across all local Drift tables while mapping to `ownerUserId` on Firebase RTDB.

### F8 (P1) — Five-Stage Refactoring Sequence
* **Stage 1 (Correctness):** Window eviction fix, workspace snapshot guard, block payment delete, move snapshot writes behind repository.
* **Stage 2 (Schema v3):** Drift SQLite integration on Android, workspace-scoped keys (`workspaceId|entityType|recordId`), merge `ops_records` + `ref_snapshot` into `records` + `record_meta`.
* **Stage 3 (Projection):** `DataCacheService` as reactive projection over Drift.
* **Stage 4 (Hardening):** Grouped payment multi-path write, compare-and-set updates, `remoteDeleted` conflict handling.
* **Stage 5 (Cleanup):** Remove Sembast stores and legacy DAOs on Android.

---

## 6. Acceptance Criteria for Critical Findings

1. **AC-F1 (Window Eviction):** Dropping a record from a `limitToLast` query window must not delete its local reference snapshot or trigger an offline eviction.
2. **AC-F2 (Workspace Keys):** Two user accounts on the same device writing identical record IDs must generate distinct Sembast/Drift primary keys (`workspaceId|type|id`).
3. **AC-F3 (Payment Delete):** Triggering deletion on a payment record in Sync Records UI must display a blocked message and prevent balance corruption.
4. **AC-F4 (Atomic Payment Sync):** Payment creation and activity balance adjustments must commit in a single multi-path remote update or fail together atomically.
5. **AC-F5 (Parent Waiting):** Queue items waiting for a parent dependency must not increment `attemptCount`.
