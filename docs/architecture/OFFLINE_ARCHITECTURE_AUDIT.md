# Offline Architecture Audit (Sembast Roadmap)

**Repository:** `prasannakrishi/krishi_karobar`
**Branch / Commit Audited:** `feature/record-sync-completion` @ `119fbeb7abcbbea40269e476ecdbb0ed5d65e7d8`
**Date:** 2026-12-04
**Scope:** Documentation only. No production Dart source files, database schemas, or Firebase rules modified.

---

## 1. Architectural Decision: Sembast Retention

The final architecture decision for the **Krishi Karobar App** is to **retain Sembast as the local database**.
- **Local Database:** Sembast NoSQL (`LocalDatabase`, `kk_offline_<env>.db`).
- **Web Storage:** IndexedDB-backed Sembast storage (`sembast_web`).
- **No Drift:** Drift SQLite and native database bridges will **not** be introduced. Future offline architecture improvements build directly on the existing Sembast foundation.

---

## 2. Files Inspected & Verified

| Measure | Count / Details |
|---|---|
| Tracked Dart files under `lib/` | 198 files |
| Core offline files (`lib/offline/`) | 40 files (LocalRecordRepository, DAOs, SyncEngine, SyncAdapters) |
| Core service files (`lib/services/`) | 9 files (DataCacheService, SequencesService, FirebaseService) |
| Offline test files (`test/offline/`) | 9 test files encompassing 55 passing test cases |

---

## 3. Sembast Stores & Workspace Scoping (`lib/offline/offline_constants.dart`)

| Store Name | DAO / Owner | Key Format | Content & Responsibility |
|---|---|---|---|
| `ops_records` | `LocalRecordDao` | `entityType\|recordId` | Pending/edited `LocalRecord` business maps and revision/tombstone metadata. |
| `ref_snapshot` | `ReferenceSnapshotDao` | `type\|recordId` | Last server-confirmed reference snapshots (`workspaceId`, `type`, `recordId`, `data`). |
| `sync_queue` | `SyncQueueDao` | `entityType\|recordId` | `SyncQueueEntry` outbox tracking operation, status, attemptCount, errors. |
| `sync_conflicts` | `SyncConflictDao` | `conflictId` (UUID) | Open sync conflicts and resolution metadata. |
| `workspace_meta` | `WorkspaceRepository` | `current` | Current `WorkspaceInfo` (owner, environment, state, access profile). |
| `local_sequences` | `LocalSequenceDao` | `entityKey\|scopeKey\|yearKey` | Offline sequence counters for ID reservation. |
| `local_deleted_keys` | `ReferenceSnapshotDao` | `workspaceId\|type\|recordId` | Local-only deletion markers preventing stale RTDB stream re-insertion. |

---

## 4. Stage 1 Baseline (Completed)

**Baseline Commit:** `119fbeb7abcbbea40269e476ecdbb0ed5d65e7d8`

### Completed Stage 1 Fixes:
1. **Query-Window Eviction Safety (F1):** Windowed queries (`activities: limitToLast(50)`, `expenses: limitToLast(100)`) treat `child_removed` as query window eviction rather than server deletion, protecting local snapshots.
2. **Workspace Snapshot Protection (F2):** Validated workspace identifiers on snapshot writes.
3. **Payment Deletion Protection (F3):** Blocked generic payment record deletion in controllers and repositories to preserve financial settlement history and activity balances.
4. **Test Suite Health:** All 55 automated offline tests passed successfully.

---

## 5. Updated 5-Stage Architecture Roadmap

1. **Stage 1 — Correctness & Safety Fixes (Completed)**
2. **Stage 2 — Sembast Workspace Isolation & Key Hardening**
3. **Stage 3 — Repository & Data Projection** (implemented, not validated)
4. **Stage 4 — Remote Sync & Conflict Hardening**
5. **Stage 5 — Cleanup & Performance Optimization**

---

## 6. Business Rules & UID Preservation

- **Immutable ID (`id`):** The real database primary key (UUID v4 GUID) remains unchanged.
- **Display Sequence (`uId`):** Human-readable business sequence (`C$year-0001`, `$serviceCode$vehiclePart-$period$sequence`, etc.).
- **Method Signature:** `generateActivityUid({required String serviceType, required String vehicleUId})` signature and behavior remain 100% untouched.
- **Organization Ownership:** Customers are organization-wide (`organizationId` / `ownerUserId`), not vehicle-owned. Activities retain `customerId`, `organizationId`, `vehicleId`, and `supervisorId`.

---

## 7. Stage 3 Findings (verified against source, working tree on `bd0c02d`)

**Status:** Implemented in working tree, NOT validated (no Flutter/Dart SDK in the authoring session; format, analyze, test, builds not run). Not committed.

| Finding | Evidence | State |
|:---|:---|:---|
| `DataCacheService` read `localRecords.dao` and `snapshots` directly; `listAllForOwner` scanned all workspaces of an owner | `data_cache_service.dart` (before) | Fixed: reads go through `LocalRecordRepository.listRecords` (scope-validated) and `OfflineStorage.listReferenceSnapshots` |
| `clearCache` skipped `expenses` and `expenseCategories` | `_clearData` (before) | Fixed (all 8 collections) |
| Remote events ran concurrently and could write after logout | `_addToCache` awaited local store with no session check | Fixed: ordered queue + generation guard |
| Remote delete left the reference snapshot (record returned after restart) | `_handleChildRemoved` | Fixed (snapshot removed only when no local row) |
| Snapshot load ignored `Authz.canCachePath` and record scope | `_loadLocalSnapshotsAndOps` (before) | Fixed |
| `vehicle_controller` wrote snapshots through the raw DAO | `setDefaultVehicle` | Fixed (`putReferenceSnapshot`) |
| Controllers mutate the cache after saves (41 statements + 45 refresh calls, 9 files) | grep | Deferred (documented compatibility boundary) |
| `sync_records_controller` (`queue.resetToPending` x3, `conflicts.resolve`, `snapshots.get`) / `home_controller` (`queue.changes`) use DAOs directly | grep | Deferred (Stage 4) |
| No new import cycle: `data_cache_service` gained only `offline_models.dart`; no `lib/offline` file gained a `services/` import | static review | Verified by reading, not by analyzer |

Documents that describe `119fbeb` are historical; the current claims above were checked against the working tree.
