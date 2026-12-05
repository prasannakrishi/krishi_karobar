# Record Sync Inventory

**Branch:** `feature/record-sync-completion` (from `phase-1` @ `048c5aa`)
**Note:** this inventory describes the code **before** the Stage 2/3 changes. See `RECORD_SYNC_IMPLEMENTATION_REPORT.md` for what changed afterwards.
**Method:** read from source. Nothing in this document was executed; no Flutter, analyze or test run has been performed. Items not checked are marked **not verified**.

## 1. Architecture as implemented

- Local database: **Sembast** (IO, Web and stub factories under `lib/offline/core/`). There is no Drift/SQLite in `pubspec.yaml` or `lib/`.
- Stores (`OfflineStores`): `workspace_meta`, `ops_records`, `ref_snapshot`, `local_sequences`, `sync_queue`, `sync_conflicts`.
- Workspace id: `environment|ownerUserId`. Vehicle is a record filter, not a workspace.
- Write path: `OfflineStorage.saveLocal / saveLocalOrThrow` -> `LocalRecordRepository.saveRecord / patchRecord / markDeleted` -> record + queue entry in one transaction -> `SyncEngine` -> `SyncAdapterRegistry` -> `SyncAdapter` -> Firebase RTDB.
- Remote writes go through `SyncRemoteGateway` (`readRecord`, `createIfAbsent`, `mergeRecord`, and the update path). **The gateway has no delete method.**

## 2. Registered adapters (`SyncAdapterRegistry.standard()`)

| Entity type | Class | Firebase path | Rank | Parents | Write mode | Verification | uId |
|---|---|---|---|---|---|---|---|
| `customer` | `CustomerSyncAdapter` | `customers` | 10 | none | createIfAbsent | readBack | `generateSequence('C')` at sync time |
| `activity` | `ActivitySyncAdapter` | `activities` | 20 | `customer` (`customerId`) | createIfAbsent | readBack | `generateActivityUid` |
| `activity_location` | `LocationSyncAdapter.activity()` | `activity_locations` | 25 | `activity` (same id) | merge | writeAcknowledged | not applicable |
| `expense` | `ExpenseSyncAdapter` | `expenses` | 30 | `activity` (`activityId`) | createIfAbsent | readBack | `ExpenseUidService.reconcile` |
| `expense_location` | `LocationSyncAdapter.expense()` | `expense_locations` | 35 | `expense` (same id) | merge | writeAcknowledged | not applicable |
| `payment` | `PaymentSyncAdapter` | `payments` | 40 | `customer`, plus one `activity` per allocation | createIfAbsent | readBack | not verified |

No other entity type has an adapter. A queue entry for an unregistered type is marked `failed` (validation, "No sync adapter registered for ...") by `SyncEngine._syncEntry`.

## 3. Business models (`lib/models/`)

| Model | Firebase path | Local write roles (`OfflineEntityRoles`) | Adapter |
|---|---|---|---|
| `CustomerModel` | `customers` | all business roles | yes |
| `ActivityModel` (+ `ActivityLocationModel`) | `activities`, `activity_locations` | all business roles / operations roles | yes |
| `ExpenseModel` | `expenses`, `expense_locations` | operations roles | yes |
| `PaymentModel` (+ `PaymentAllocationModel`) | `payments` | all business roles | yes |
| `UserModel` | `users` (and `authUsers/{authUid}` for login mapping) | admin only (default branch) | **no** |
| `VehicleModel` | `vehicles` | admin only (default branch) | **no** |
| `ServiceModel` | `services` | admin only (default branch) | **no** |
| `ExpenseCategoryModel` | `expensecategories` | admin only (default branch) | **no** |

**Organization:** there is no `Organization` model and no `organizations` path in the code or in `firebase_rtdb.rules.json`. "Organization" exists only as a user type (`user_types.dart`) and as the workspace owner concept. Nothing to adapt.

Other Firebase paths in the rules: `authUsers`, `audit_logs`, `notification_queue`, `sequences`. `audit_logs` is written directly by `AuditService`; `sequences` by the sequence services. Neither is a business record in the sync sense (not verified beyond the rules and the `AuditService` call).

## 4. Existing CREATE / UPDATE / DELETE behaviour

### Customers, activities, expenses, payments, locations
- **Create / update:** local-first through `saveRecord` / `patchRecord`; queued as `create` / `update`; synced by the engine.
- **Delete:** `LocalRecordRepository.markDeleted` writes a tombstone (`deletedAt`) and queues a `delete`, so the design for tombstones exists. But `SyncEngine.syncNow` filters out every `delete` entry and `_runnableCount` ignores them, so a queued delete never runs. `SyncRemoteGateway` cannot delete.
- **Newest path (commit `048c5aa`):** the Sync Records screen calls `deleteLocalOnly`, which removes the record and queue entry with **no tombstone and no remote delete**. A record already on Firebase would reappear on the next cache refresh. Not tested.

### Users, vehicles, services (Settings screens)
- Create, edit and "delete" call only `OfflineStorage.saveLocal(entityType: 'users' | 'vehicles' | 'services', ...)`. Each controller declares a `FirebaseService` field but never calls it (checked by search: no `firebaseService.` call in `lib/features/user_setting/controller/`).
- "Delete" in these controllers is a soft delete: a save with `{'status': 'inactive', 'isDeleted': true}`.
- These entity types have no adapter. `LocalRecordRepository._store` queues every save through `upsertForSave` without checking for an adapter, `nextRunnable` returns pending entries, and `SyncEngine._syncEntry` then marks them `failed` ("No sync adapter registered"). The change never reaches Firebase. **Established by reading code only; a test must confirm the runtime behaviour.**
- `DataCacheService` is updated in memory right after the local save, so the UI looks correct while the data is local-only.

### Customers via forms and the monitor
- `ActivityFormDialog` and `MonitorController` still call `firebaseService.saveRecord('customers', ...)` directly in addition to the local save.
- `MonitorController._rollbackNewCustomer` calls `firebaseService.deleteRecord('customers', ...)` directly (hard delete, bypasses queue).

## 5. Direct Firebase writes found outside the engine

| Location | Path | Operation |
|---|---|---|
| `monitor_controller.dart:159` | generic `path` | `updateRecord` (fire and forget) |
| `monitor_controller.dart:911, 928` | `vehicles` | `updateRecord` (dynamic `driverId` / `supervisorId`) |
| `monitor_controller.dart:1694` | `customers` | `saveRecord` |
| `monitor_controller.dart:1708` | `customers` | `deleteRecord` (rollback) |
| `activity_form_dialog.dart:211` | `customers` | `saveRecord` |
| `activity_controller.dart:633, 801` | `activities` | `updateRecord` |
| `location_service.dart:198, 240` | location documents | `updateRecord` |
| `login_controllers.dart:135, 152, 158, 175` | `authUsers`, `users`, `notification_queue` | self-registration: `saveRecord` x3, plus `deleteRecord` of the `authUsers` mapping as a rollback |
| `audit_service.dart:33` | `audit_logs` | `saveRecord` |

Several of these (activities, locations, customers) also save locally first, so they duplicate what the engine would send. Whether each is intentional redundancy or a leftover was not assessed.

## 6. Reference-only versus synchronized

- **Synchronized (adapter exists):** customer, activity, activity_location, expense, expense_location, payment.
- **Reference snapshots (`ref_snapshot`) read by `DataCacheService`:** vehicles, users, services, plus the types above after sync.
- **Undecided (Stage 2):** user, vehicle, service, expense_category. Their current state is the worst of both options: written locally, never synced.

## 7. Gaps and risks

1. **Silent data loss risk for users, vehicles and services.** Settings changes stay on the device. (Section 4.)
2. **Delete is not synchronised anywhere.** Tombstone queueing exists; processing and a gateway delete do not. The newest local-only delete leaves no tombstone.
3. **`deleteLocalOnly` can resurrect records** that exist remotely.
4. **Delete confirmation check looks wrong.** Admins skip the prompt; non-admins are verified against their own account (phone-login users usually have no email, and the fallback accepts any 6+ character password for users who already hold the admin role). `sync_records_controller.dart`.
5. **Mixed write paths.** Direct Firebase writes sit beside local-first writes for customers and activities (Section 5).
6. **Documentation drift.** `OFFLINE_SYNC_IMPLEMENTATION_STATUS.md` describes commit `631769d` (2026-11-01), before five later commits.
7. **No verification.** Nothing here has been built or tested in this environment.
