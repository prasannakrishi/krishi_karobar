# Offline Architecture Audit

**Repository:** `prasannakrishi/krishi_karobar`
**Branch / commit audited:** `feature/record-sync-completion` @ `43627d46ef508074a15728b67768896aa3d7a04e` (local HEAD and remote head both confirmed identical; `phase-1` untouched at `048c5aa`)
**Date:** 2026-12-02
**Scope:** documentation only. No Dart source, schema, Firebase rule or data was changed.

## How to read this document

- **Evidence rule:** a statement is a finding only if the code was read. Each has a file path and method name.
- **NOT VERIFIED** means the behaviour follows from the code but was never run.
- **NOT RUN** applies to every test, analyzer and build result: **Flutter/Dart is not installed in this workspace**, so no test, `flutter analyze` or build was executed. No test result is claimed anywhere in these documents.
- The earlier Stage 1 inventory (`RECORD_SYNC_INVENTORY.md`) and implementation report were treated as unverified; where they conflict with this audit, this audit wins (see Section 9).

## 1. Files inspected

| Measure | Count |
|---|---|
| Dart files under `lib/` (tracked) | 198 |
| of which `lib/offline` / `lib/services` / `lib/models` / `lib/features` | 40 / 9 / 11 / 74 |
| Test files under `test/` | 9 |
| Files **searched** (repository-wide grep) | all 198 `lib` files and all 9 test files |
| Files **opened and read**, in whole or in the relevant section | about 35 (offline core/data/sync/uid, `data_cache_service`, `firebase_service`, `sequences_service`, the ten adapters, selected controllers, test names and bodies) |

The remaining roughly 160 `lib/features` and UI files were searched for Firebase and local-storage calls only, not read.

## 2. Current architecture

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

Direct Firebase writes that skip the queue exist beside this path (Section 6).

## 3. Sembast stores (`lib/offline/offline_constants.dart`, `OfflineStores`)

| Store | DAO / owner | Key | What it holds |
|---|---|---|---|
| `ops_records` | `LocalRecordDao` | `entityType\|recordId` (**no workspace in key**) | A `LocalRecord`: business fields **nested** under `data`, plus `isNew`, `revision`, `baseUpdatedAt`, `deletedAt`, and copied index fields `vehicleId`, `customerId`, `recordStatus`, `ownerType`, `isDeleted` |
| `ref_snapshot` | `ReferenceSnapshotDao` | `type\|recordId` (**no workspace in key**) | `{workspaceId, type, recordId, data, loadedAt}`: the last server copy |
| `sync_queue` | `SyncQueueDao` | `queueId = entityType\|recordId` | `SyncQueueEntry`: operation, status, attemptCount, nextAttemptAt, lastError, category |
| `sync_conflicts` | `SyncConflictDao` | generated | `SyncConflict`: type (`idConflict`, `dataConflict`), local/server data |
| `workspace_meta` | `WorkspaceRepository` | fixed | Current `WorkspaceInfo` (owner, environment, access) |
| `local_sequences` | `LocalSequenceDao` | per sequence | Offline counters (used by expense uId) |

Schema version is `2` (`OfflineSchema.version`, `core/offline_schema.dart`); `migrate()` runs `_v1ToV2` in one transaction.

## 4. Classes and responsibilities

| Class | File | Responsibility (verified by reading) |
|---|---|---|
| `OfflineStorage` | `offline/offline_storage.dart` | Facade: opens DB, exposes `localRecords`, `snapshots`, `queue`, `conflicts`, `workspaces`, `syncEngine`; static `saveLocal` / `saveLocalOrThrow` |
| `LocalRecordRepository` | `offline/data/local_record_repository.dart` (1,284 lines) | Local CRUD, patch with stale check, payment settlement transaction, tombstone delete, `completeSync`, conflict raise/resolve |
| `LocalRecordDao`, `ReferenceSnapshotDao`, `SyncQueueDao`, `SyncConflictDao`, `LocalSequenceDao` | `offline/data/` | Store access |
| `WorkspaceRepository` | `offline/data/workspace_repository.dart` | Workspace open/lock/count/wipe |
| `LocalRecordIndex` / `RecordIndexFields` | `offline/core/record_index.dart` | Derives `vehicleId`, `customerId`, `status` copies from `data` |
| `WorkspaceScope`, `WorkspaceAccess`, `OfflineEntityRoles` | `offline/core/` | Workspace id = `environment\|ownerUserId`; who may write which type |
| `SyncEngine` | `offline/sync/sync_engine.dart` | Serialized queue runner; create/update/delete; backoff (5s…30m, `maxAttempts` 12); startup recovery of `syncing` entries |
| `SyncRemoteGateway` | `offline/sync/sync_remote_gateway.dart` | `readRecord`, `createIfAbsent`, `mergeRecord`, `deleteRecord` |
| `SyncAdapterRegistry` + 10 adapters | `offline/sync/` | Per-type path, rank, parents, payload; keyed by canonical entity type, **no canonicalization inside the registry** (the engine canonicalizes first). `dependencyRank` is used only to sort the registry's adapter list (`sync_adapter_registry.dart:53`); the queue itself is ordered by `createdAt` (`sync_queue_dao.dart:50`, that this is the list the engine runs was not separately confirmed), and parent-first order is enforced per entry in `_syncEntry` |
| `RecordComparator` | `offline/sync/record_comparator.dart` | Field comparison used for conflict decisions |
| `UnsyncedRecordsReader` | `offline/sync/unsynced_records_reader.dart` | Read-only list for the Sync Records screen |
| `ExpenseUidService` + format/remote | `offline/uid/` | Offline expense uId allocation and reconcile |
| `SequenceService` | `services/sequences_service.dart` | Firebase-transaction counters: `generateSequence(prefix)`, `generateActivityUid({serviceType, vehicleUId})` (signature unchanged) |
| `DataCacheService` | `services/data_cache_service.dart` (766 lines) | See Section 5 |

Registered adapters (`SyncAdapterRegistry.standard()`): user (rank 2), vehicles (3), services (4), expense_category (5), customer (10), activity (20), activity_location (25), expense (30), expense_location (35), payment (40).

## 5. What `DataCacheService` does

- Holds eight GetX maps (`users`, `customers`, `vehicles`, `services`, `activities`, `payments`, `expenses`, `expenseCategories`). **The UI reads these maps, not Sembast.**
- `_initialize` → `_loadLocalSnapshotsAndOps`: loads `ref_snapshot` rows and pending `ops_records` into the maps, drops tombstones (`_dropTombstonedFromCache`), then attaches Firebase listeners per collection via `_setupCache`.
- Listeners are windowed: `activities` `limitToLast: 50`, `expenses` `limitToLast: 100`; other collections are unlimited.
- `_handleChildAdded/Changed` → `_addToCache`: ignores a remote record while any local `ops_records` row exists for it, otherwise updates the map and writes `ref_snapshot` (`snapshots.put`, around line 555).
- `_handleChildRemoved` removes the id from the map **only**.
- Also merges activity locations into activities (`_setupActivityLocationsCache`, `_mergeLocationToActivity`).

## 6. Direct Firebase access outside the engine

**Writes** (excluding `firebase_service.dart`, `sync_remote_gateway.dart`):

| Location | Path | Operation |
|---|---|---|
| `features/recent_activity/controllers/activity_controller.dart:633, 801` | `activities` | `updateRecord` |
| `features/recent_activity/screen/widgets/activity_form_dialog.dart:211` | `customers` | `saveRecord` |
| `features/activity_monitor/controllers/monitor_controller.dart:159` | generic path | `updateRecord`, fire-and-forget |
| `…monitor_controller.dart:911, 928` | `vehicles` | `updateRecord` (`driverId`/`supervisorId`) |
| `…monitor_controller.dart:1694` | `customers` | `saveRecord` |
| `…monitor_controller.dart:1708` | `customers` | `deleteRecord` (rollback; no tombstone) |
| `services/location_service.dart:198, 240` | location docs | `updateRecord` |
| `features/authentication/controllers/login_controllers.dart:135, 152, 158, 175` | `authUsers`, `users`, other | registration saves and a rollback delete |
| `services/audit_service.dart:33` | `audit_logs` | `saveRecord` |

**Reads:** `features/payment/controllers/payment_controller.dart:93` queries `activities` by `customerId` straight from Firebase (online only). `services/sequences_service.dart` and `offline/uid/expense_uid_remote.dart` use Firebase transactions for counters.

**Snapshot writes from outside the repository:** `features/user_setting/controller/vehicle_controller.dart:297, 303` call `snapshots.put` directly.

Several writers (activities, customers, locations) also save locally first, so the same change can reach Firebase twice by different routes. Whether each is intentional redundancy was not assessed.

## 7. Offline CRUD workflows (from call sites)

- **Create / update:** features call `OfflineStorage.saveLocal(OrThrow)` or `localRecords.saveRecord/patchRecord` (9 files, 18 call lines outside `lib/offline`) → one Sembast transaction writes `ops_records` and `sync_queue` → `SyncEngine`.
- **Payment:** `savePaymentWithSettlements` stores the payment and every settled activity change in **one local transaction**; refuses a payment id that already exists, a settlement against another customer's activity, and stale patches (`_assertNotStale`, compares client `updatedAt`).
- **Delete:** `requestDelete` / `completeDelete` (added on this branch): purge if never sent, else tombstone + queued `delete`; engine runs `_syncDeleteEntry`. Reachable from the Sync Records screen only (`sync_records_controller.dart`). Settings-screen "delete" for customers, users, vehicles and services is a soft delete (`status: inactive`, `isDeleted: true`) saved as an update (checked at `customer_controller.dart:260`, `user_controller.dart:504`, `vehicle_controller.dart:840`, `service_controller.dart:384`).
- **Retry:** `markRetryLater` with backoff, permanent failures `markFailed`; startup `recoverInterruptedEntries` resets stuck `syncing` entries.
- **Conflict:** engine raises `idConflict` when a create finds a different record at the same id, and `dataConflict` when an update's `baseUpdatedAt` differs from the server's `updatedAt` (only when both exist). Resolution via `resolveConflict`.

## 8. Findings

Severity: **P0** data loss or wrong business state; **P1** reliability / isolation; **P2** maintainability.

**F1 (P0) Remote deletes never reach the local snapshot.** `_handleChildRemoved` (`data_cache_service.dart` ~470) updates the map only; `ReferenceSnapshotDao.replaceType` has **no callers**; the only snapshot delete is the new `completeDelete`. A record deleted on another device stays in `ref_snapshot` and is reloaded into the cache by `_loadLocalSnapshotsAndOps` on every start. NOT VERIFIED at runtime.

**F2 (P0) Store keys ignore the workspace.** `ops_records`, `ref_snapshot` and `sync_queue` are keyed `type|recordId`; `workspaceId` is a field. For `ops_records`, `_requireKeyFree` (repository ~1190) throws `OfflineScopeException` when another workspace holds the key, so a second account on the same device **cannot edit a shared record** the first account has pending locally. For `ref_snapshot`, `put` silently overwrites and reassigns `workspaceId`, so two accounts that both load the same shared customer take turns owning the row; the loser reads `null` from `get` until the next online load. Customers are organization-wide, so this is the normal case, not a corner case. NOT VERIFIED at runtime.

**F3 (P0) Deleting a payment does not reverse its settlement.** `requestDelete` is generic. Nothing in the code reverses `paidAmount`/due on the activities a payment settled. Deleting a payment through the Sync Records screen would leave activity balances reduced. (The delete path is new on this branch.)

**F4 (P0/P1) A payment and its activity balance changes sync as separate queue entries, in a fixed unsafe order.** The local transaction is atomic, but remotely they are separate writes. `_syncEntry` (`sync_engine.dart` ~237) makes a child wait while any of its parents still has a queue entry that is not `failed`; a payment's parents are its customer and each settled activity (`PaymentSyncAdapter.parentsOf`). The activity's balance update is exactly such a queue entry, so the **balance change is written to Firebase first and the payment record second**. If the payment create then fails (permission, validation, repeated network error), Firebase holds the reduced balance with no payment until the retry succeeds or an operator intervenes. NOT VERIFIED at runtime.

**F5 (P1) Update conflict detection is a read-then-write, not atomic.** The engine reads the server record, compares `baseUpdatedAt`, then calls `mergeRecord` (`sync_engine.dart` update branch). Another device can write in between. The comparison also trusts client clocks and is skipped when either `updatedAt` is missing.

**F6 (P1) Bypasses of the local-first path** (Section 6). Direct writes to `customers`, `activities`, `vehicles` and location documents can succeed or fail independently of the queue; `monitor_controller.dart:1708` hard-deletes a customer with no tombstone.

**F7 (P1) The UI cannot read local data without the cache.** Local business data is only visible through `DataCacheService`, which is rebuilt from snapshots plus ops plus live listeners. There is no repository query API used by screens. Activities and expenses beyond the listener window (50 / 100) are invisible offline; `payment_controller.dart:93` works around this by querying Firebase, which fails offline.

**F8 (P1) Up to four representations of one business record:** the Firebase record; `ref_snapshot.data`; `ops_records.data` plus its copied index fields; and the typed object in the `DataCacheService` map. The merge rule is "any local row wins, snapshot otherwise" (`_addToCache`, `_loadLocalSnapshotsAndOps`).

**F9 (P1) `organizationId` does not exist.** A search of `lib/` and `firebase_rtdb.rules.json` finds no `organizationId`. "Organization-wide customers" currently means one global `customers` path read by every authenticated user, with a per-user local workspace. Any requirement that activities carry `organizationId` is **not met by the current schema**.

**F10 (P1) Remote delete scope.** `requestDelete`/`_syncDeleteEntry` have no unit-level check that the acting role may delete the type; they rely on Firebase rules. Whether those rules allow every role the screen exposes was not checked.

**F11 (P2) Sync fields live in the business record document.** `LocalRecord` keeps `isNew`, `revision`, `baseUpdatedAt`, `deletedAt` beside `data`. Adapters build payloads from `data` only (read for the customer and vehicle adapters), so they are not uploaded, but the separation is by convention.

**F12 (P2) Customer uId is issued at sync time** (`CustomerSyncAdapter`, `generateSequence('C')`) and activity uId likewise (`generateActivityUid`), both Firebase transactions. Offline records show a pending uId until synced. Expense uId uses a local sequence plus `reconcile`.

**F13 (P2) `LocalRecordRepository` is 1,284 lines** mixing CRUD, payments, deletes, conflicts and sync completion.

**F14 (P2) Waiting for a parent counts as a failed attempt, and deletes ignore parents.** The parent wait calls `markRetryLater(... retryAfter: 2s)` (`sync_engine.dart` ~245), which increments `attemptCount` and sets `lastAttemptAt` although nothing was sent. Consequence seen in `requestDelete`: a create that only waited for its parent looks "attempted", so deleting it takes the tombstone path (one extra remote read) instead of the local purge. Safe, but the counters do not mean what their names say. Separately, the delete branch in `_syncEntry` returns before the parent check, so deletes run in queue order with no child-first rule: a customer delete can run before its activities' deletes.

**Not found / confirmed absent:** Firebase RTDB native persistence is not enabled (`setPersistenceEnabled` / `keepSynced` do not appear in `lib/`).

## 9. Corrections to earlier reports

- The earlier statement that Settings controllers made direct Firebase writes was wrong (corrected in Stage 1): they only call `saveLocal`.
- The earlier Stage 1 inventory described `deleteLocalOnly` and the unprocessed `delete` entries; both were changed in commit `43627d4`. That inventory is marked as describing the pre-change state.
- The implementation report calls the new adapter and delete work "written", never "working". That remains accurate: nothing was run.

## 10. Caller analysis (counts of files referencing the name; `lib` / outside `lib/offline` / test)

| Symbol | lib | outside offline | test |
|---|---|---|---|
| `DataCacheService` | 24 | 21 | 0 |
| `SequenceService` | 15 | 11 | 3 |
| `WorkspaceAccess` | 7 | 0 | 6 |
| `ReferenceSnapshotDao` | 5 | 0 | 0 |
| `LocalRecordDao`, `LocalRecordIndex`, `SyncQueueDao`, `SyncConflictDao`, `WorkspaceRepository` | 4 each | 0 | 0 |
| `LocalRecordRepository` | 3 | 0 | 1 |
| `SyncEngine` / `SyncRemoteGateway` | 2 | 0 | 3 |
| `SyncAdapterRegistry` | 3 | 0 | 1 |

Features reach the offline layer through the `OfflineStorage` facade: `.localRecords.` in 9 files (18 lines), `.snapshots.` in 2 files (11 lines), `.queue.` in 2 files, `.conflicts.` in 1 file, `OfflineStorage.saveLocal*` in 6 files (16 lines). The offline layer is therefore well encapsulated; `DataCacheService` is the real coupling point.

## 11. Tests (existing; all NOT RUN)

Nine files in `test/offline/`: `dashboard_sync_records_test`, `delete_sync_test` (new), `payment_settlement_test`, `save_failure_test`, `sync_adapter_registry_test` (new), `sync_engine_connection_test`, `sync_recovery_test`, `sync_status_dialog_test`, `unsynced_records_reader_test`. No test touches `DataCacheService`, `SyncEngine` conflict detection, multi-account isolation of `ref_snapshot`, or listener-driven snapshot updates. See the test plan in the blueprint.
