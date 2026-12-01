# Offline Model Coverage Matrix

**Branch / commit:** `feature/record-sync-completion` @ `43627d46ef508074a15728b67768896aa3d7a04e`
**Basis:** call sites and method bodies read in source. A capability is marked **Yes** only where code was found. **Nothing was executed**: every "Sync Status" is code-level only and **NOT RUN — Flutter/Dart unavailable**.

Legend: **Store** = where the record lives locally. `ops` = `ops_records` (pending/edited), `snap` = `ref_snapshot` (last server copy). **Read (cache)** = reached only through `DataCacheService` maps, which are filled from `snap` + `ops` + Firebase listeners; no screen queries the repository.

| Model | Firebase path | Sembast store | Local Create | Local Read | Local Update | Local Delete | Sync adapter | Sync status |
|---|---|---|---|---|---|---|---|---|
| Customer | `customers` | `ops` (pending), `snap` (synced) | Yes: `customer_controller.dart:203`; also `activity_form_dialog.dart:219`, `monitor_controller.dart:1592, 1683` (create vs update not separated at those three) | Yes (cache) | Yes: `customer_controller.dart:172` | **Soft delete** from Settings (`customer_controller.dart:260`, `status: inactive`, `isDeleted: true`); tombstone via Sync Records screen; **direct hard delete** at `monitor_controller.dart:1708` | `CustomerSyncAdapter` (rank 10) | Adapter registered. Also written directly at `activity_form_dialog.dart:211`, `monitor_controller.dart:1694`. NOT RUN |
| Activity | `activities` | `ops`, `snap` | Yes: `activity_form_dialog.dart:357`, `monitor_controller.dart:826, 1051` | Yes (cache, window 50) | Yes: `activity_controller.dart:615, 764, 869`, `monitor_controller.dart:1479` | Tombstone via Sync Records screen; cascades to its location | `ActivitySyncAdapter` (20), parent `customer` | Adapter registered. Duplicate direct writes at `activity_controller.dart:633, 801`, `monitor_controller.dart:159`. NOT RUN |
| ActivityLocation | `activity_locations` | `ops`, `snap` | Yes: `location_service.dart:184, 226` | Yes (cache, merged into activity) | Yes (same calls) | Tombstoned with its activity (`requestDelete`) | `LocationSyncAdapter.activity()` (25), parent `activity` | Adapter registered. Duplicate direct writes `location_service.dart:198, 240`. NOT RUN |
| Expense | `expenses` | `ops`, `snap` | Yes: `expense_form_dialog.dart:213`, `activity_controller.dart:387` | Yes (cache, window 100) | Update path not separately confirmed | Tombstone via Sync Records screen; cascades to location | `ExpenseSyncAdapter` (30), parent `activity`; uId via `ExpenseUidService.reconcile` | Adapter registered. NOT RUN |
| ExpenseLocation | `expense_locations` | `ops`, `snap` | **No local writer found** (`location_service.dart` writes activity locations only) | Not found in cache code | No writer found | Tombstoned with its expense | `LocationSyncAdapter.expense()` (35), parent `expense` | Adapter registered, no producer found. NOT RUN |
| Payment (+ embedded allocations) | `payments` | `ops`, `snap` | Yes: `savePaymentWithSettlements`, `saveNewRecords` (atomic local transaction); `activity_form_dialog.dart:363` | Yes (cache) | **None found** (payments appear immutable) | Generic tombstone only. **No reversal of settled activity balances** (finding F3) | `PaymentSyncAdapter` (40), parents `customer` + one `activity` per allocation | Adapter registered. Remote write is separate from the activity balance updates (F4). NOT RUN |
| User | `users` (login map `authUsers` is **not** synced) | `ops`, `snap` | Yes: `user_controller.dart:323` | Yes (cache) | Yes: `user_controller.dart:431`; `vehicle_controller.dart:314` (`recentVehicleIds`) | **Soft delete only** (`status: inactive`, `isDeleted: true`, `user_controller.dart:504`) | `UserSyncAdapter` (2), new on this branch | Before `43627d4` queued entries ended `failed` (no adapter). Now registered. NOT RUN |
| Vehicle | `vehicles` | `ops`, `snap` | Yes: `vehicle_controller.dart:663` | Yes (cache) | Yes: `vehicle_controller.dart:727`; `driverId`/`supervisorId` **direct to Firebase** (`monitor_controller.dart:911, 928`) | Soft delete (`vehicle_controller.dart:840`) | `VehicleSyncAdapter` (3); strips `driverId`, `supervisorId`. New. | Registered. Controller also writes `snap` directly (`vehicle_controller.dart:297, 303`). NOT RUN |
| Service | `services` | `ops`, `snap` | Yes: `service_controller.dart:250` | Yes (cache) | Yes: `service_controller.dart:307` | Soft delete (`service_controller.dart:384`) | `ServiceSyncAdapter` (4). New. | Registered. NOT RUN |
| ExpenseCategory | `expensecategories` | `snap` only (no local writer) | **No local writer found** | Yes (cache) | No writer found | No | `ExpenseCategorySyncAdapter` (5). New, no producer yet | Registered. NOT RUN |
| AuthUser mapping | `authUsers` | none | Firebase only (`login_controllers.dart:135-175`) | Firebase only | Firebase only | Rollback delete at `login_controllers.dart:158` | **None, by design** | Firebase-direct |
| Audit log | `audit_logs` | none | Firebase only (`audit_service.dart:33`) | n/a | n/a | n/a | None | Firebase-direct, online only |
| Sequences | `sequences` (Firebase transaction), `local_sequences` (offline counter) | `local_sequences` | `SequenceService.generateSequence/generateActivityUid` (online), `LocalSequenceDao.allocateNext` + `ExpenseUidService` (offline expense) | n/a | n/a | n/a | n/a | Customer and activity uId need a server round trip at sync time (F12) |
| Notification queue | `notification_queue` | none | Written at registration (`login_controllers.dart`, line range 135-175) | n/a | n/a | n/a | None | Firebase-direct; exact write line not isolated |

Note: the `(rank N)` values are each adapter's `dependencyRank`. They sort the registry's adapter list only; the sync queue runs by `createdAt`, and parent-first order is enforced per entry (audit Section 4 and F14).

## Summary of coverage gaps

1. **Read is never local-first.** No model has a repository read path used by screens; all reads go through the cache and its Firebase listeners.
2. **Delete is incomplete for business records:** no payment reversal (F3); for activities and expenses no delete path outside the Sync Records screen was found; customers, users, vehicles and services only soft-delete from Settings (`status: inactive`, `isDeleted: true`), which syncs as an update and never removes the Firebase record.
3. **Writers without local-first:** AuthUser mapping, audit log, notification queue, vehicle `driverId`/`supervisorId`, and the duplicate direct writes listed above.
4. **Adapters without producers:** `expense_location`, `expense_category`.
5. **Not implemented anywhere (confirmed by search):** `organizationId` on any model.

## Confirmed by search, not by running

Entity-type spellings written by controllers (`'users'`, `'vehicles'`, `'services'`, `'customers'`, `'activities'`, `'expenses'`, `'payments'`) are mapped to adapter types by `SyncEntity.canonical`. A type spelling not in that map reaches the engine as itself and fails with "No sync adapter registered" (`sync_engine.dart`, `_syncEntry`).
