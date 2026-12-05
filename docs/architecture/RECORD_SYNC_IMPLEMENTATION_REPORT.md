# Record Sync Implementation Report

**Branch:** `feature/record-sync-completion` (from `phase-1` @ `048c5aa`)
**Git state:** all changes are **uncommitted and unpushed**, as instructed.

## Verification status

| Check | Result |
|---|---|
| `flutter analyze` | **NOT RUN — Flutter/Dart unavailable** |
| `flutter test` (new and existing) | **NOT RUN — Flutter/Dart unavailable** |
| Android / Web build | **NOT RUN — Flutter/Dart unavailable** |
| Bracket balance of every changed `.dart` file | passed (crude text check, not a compiler) |
| Identifiers used by new code checked against source | done by reading (see "Static checks") |
| Existing tests/callers affected by the delete change | none found by search |

**Nothing here is verified as working.** The code has never been compiled. Treat every behaviour below as "written to do X", pending the commands in the last section.

## Decisions

1. **Existing architecture kept.** Sembast, `SyncAdapter`, `SyncAdapterRegistry`, `SyncEngine`, queue and conflict store are unchanged in shape. No Drift, no second engine or queue.
2. **Four adapters added** (`user`, `vehicles`, `services`, `expense_category`). The first three are written by Settings screens that previously queued changes no adapter could send, so they ended `failed` locally. `expense_category` has no local writer yet; its adapter only makes the type syncable if one is added.
3. **Entity keys `vehicles` / `services` are plural on purpose.** The Settings controllers already save under those names, so existing queued records are picked up and not orphaned. `SyncEntity.canonical` now maps the singular and collection spellings to them. (`user` was already singular; `expense_category` is new.)
4. **`authUsers` is not synchronized.** The user adapter's path is `users` only. A test asserts that no adapter uses `authUsers`. The user record contains no credentials (checked in `user_model.dart`), and the Firebase Auth and login workflow code is untouched.
5. **`driverId` / `supervisorId` left out.** `VehicleSyncAdapter` strips both fields from create and update payloads, so syncing a registration edit cannot overwrite the live values the Activity Monitor writes directly. The Monitor's direct writes are unchanged and still outside the queue.
6. **Deletes use the existing tombstone design.** `markDeleted` already existed. The change is that the engine now processes `delete` entries, and the gateway can delete.
7. **Create then delete before upload sends nothing.** A record that was never attempted is purged locally. A record whose create was attempted but unconfirmed is tombstoned, and the engine first checks Firebase: if the record is absent it completes locally without a delete call; otherwise it deletes.
8. **Already-synced records are deletable.** After a sync only a snapshot exists locally. `requestDelete` builds the tombstone from that snapshot, so the delete is sent rather than only forgotten. (Found and fixed during this work; the first draft would have purged such records.)
9. **Conflicted records stay local-only on purpose.** The Sync Records screen passes `purgeOnly` for them, because the server copy of a conflicted id may be a different record.

## Modified files

| File | Change |
|---|---|
| `lib/offline/offline_constants.dart` | Added `SyncEntity.vehicle`, `.service`, `.expenseCategory`; extended `canonical()` |
| `lib/offline/offline_models.dart` | Added `LocalDeleteOutcome` enum (`purged`, `tombstoned`) |
| `lib/offline/sync/sync_remote_gateway.dart` | Added `deleteRecord(path, id)` to the interface and the Firebase implementation (`remove()`, idempotent) |
| `lib/offline/sync/sync_engine.dart` | Deletes no longer filtered out or excluded from the runnable count; new `_syncDeleteEntry`, `_isAbsentRemotely`, `_retryDeleteLater`; dispatch inside `_syncEntry` |
| `lib/offline/sync/sync_adapter_registry.dart` | Registered the four new adapters |
| `lib/offline/data/local_record_repository.dart` | Added `requestDelete`, `completeDelete`, and helpers `_purgeIn`, `_tombstoneIn`, `_locationTypeOf` |
| `lib/offline/data/reference_snapshot_dao.dart` | Added `delete(workspaceId, type, recordId)` (workspace-checked) |
| `lib/offline/offline_storage.dart` | `deleteLocalOnly` now returns `LocalDeleteOutcome?`, tombstones instead of just dropping, triggers a sync; new `purgeOnly` flag |
| `lib/services/data_cache_service.dart` | After loading snapshots, tombstoned records are dropped from the cache; ops-record loading now also handles user, vehicle, service, expense category |
| `lib/features/home/controller/sync_records_controller.dart` | Passes `purgeOnly` for conflicts; success message says when server removal is pending; cache update/remove handle services and expense categories |
| `test/offline/sync_engine_connection_test.dart` | Fake gateway gained `deleteRecord` |
| `docs/architecture/RECORD_SYNC_INVENTORY.md` | Stage 1 document (describes the state **before** these changes) |

**New files:** `lib/offline/sync/adapters/{user,vehicle,service,expense_category}_sync_adapter.dart`, `test/offline/sync_adapter_registry_test.dart`, `test/offline/delete_sync_test.dart`, this report.

## Tests written (all NOT RUN)

`sync_adapter_registry_test.dart`: every type has one adapter; Firebase paths preserved; `authUsers` never an adapter path; spellings canonicalize; unregistered type refused (`StateError`, `tryAdapterFor` null); parent-first ranks; vehicle payloads exclude `driverId`/`supervisorId`.

`delete_sync_test.dart` (in-memory Sembast and in-memory gateway): pending create → delete sends nothing; attempted create absent remotely sends no delete; attempted create that landed is deleted; tombstone and pending delete persist; success clears tombstone, queue entry and snapshot; tombstone listed for cache filtering; network failure retries and succeeds; permission-denied fails permanently and keeps the tombstone; restart recovery with a new engine; double delete queues once; delete after completion sends nothing; `completeDelete` never removes a live record; already-absent remote completes; another workspace's snapshot untouched.

**Not covered by any automated test:** `DataCacheService` behaviour (needs GetX and Firebase wiring), the Sync Records screen, Android-vs-Web platform behaviour, Firebase rule behaviour. These need manual or device testing.

## Static checks done (reading only)

Confirmed in source: the four abstract members of `SyncAdapter`; `SyncErrorCategory` values; `markRetryLater`/`markFailed` signatures; `listTombstones` and the `dao` getter; `ns` in `DataCacheService` equals the workspace id; `AppException.from`; `_requireSegment`; the cache skips remote snapshots while any local record (tombstones included) exists, so a pending delete is not undone by a Firebase listener.

## Open risks and items to check

1. **Compilation is unproven.** Most likely trouble spots: `FirebaseException` in `sync_remote_gateway.dart` (relies on `firebase_database` exporting it; add `import 'package:firebase_core/firebase_core.dart';` if analyze complains) and the `SyncEntity` constants used as `case` labels in `_dropTombstonedFromCache` (they are `static const`, so they should be valid).
2. **Firebase security rules not checked for delete or for the new payloads.** If a role may write but not delete, or a `.validate` rule rejects a user/vehicle/service payload, the entry ends `failed` (permission). Review `firebase_rtdb.rules.json` for `users`, `vehicles`, `services`, `expensecategories` and for delete on `customers`/`activities`/etc.
3. **Delete while the same record is mid-upload.** The entry keeps `syncing` and is only picked up after recovery. Intended, but untested.
4. **Delete order.** Deletes run in parent-first rank order, so a customer can be removed before its activities. Firebase enforces no foreign keys, so this is cosmetic, but the order is not child-first.
5. **Admin delete check is still wrong** (finding 4 of the inventory, `sync_records_controller.dart`). Not changed; that was not part of this approval.
6. **Direct Firebase writes remain** for customers, activities, locations and vehicle `driverId`/`supervisorId` (inventory Section 5). Not touched.
7. **Remote-side deletes by other devices** reach the cache through the existing Firebase listeners; not changed or tested here.
8. **`OFFLINE_SYNC_IMPLEMENTATION_STATUS.md`** is still stale.

## Commands to run locally (Android Studio terminal, project root)

```
git switch feature/record-sync-completion
flutter pub get
flutter analyze
flutter test test/offline/sync_adapter_registry_test.dart
flutter test test/offline/delete_sync_test.dart
flutter test test/offline
flutter build apk --debug
flutter build web
```

Send me the `flutter analyze` and `flutter test` output and I'll fix whatever fails. After all of them pass, a manual device check is still needed: delete a synced customer on the Sync Records screen while online, confirm it disappears from Firebase, log out and back in, and confirm it does not return; repeat offline and then reconnect.
