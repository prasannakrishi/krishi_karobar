# Offline Migration Plan

**Branch / commit:** `feature/record-sync-completion` @ `43627d46ef508074a15728b67768896aa3d7a04e`
**Status:** plan only. No schema was changed and nothing was run (**NOT RUN — Flutter/Dart unavailable**).
**Related:** `OFFLINE_REFACTORING_BLUEPRINT.md` (design, file matrix), `OFFLINE_ARCHITECTURE_AUDIT.md` (findings F1-F13).

## 1. Starting point (verified by reading)

- Sembast stores: `ops_records`, `ref_snapshot`, `sync_queue`, `sync_conflicts`, `workspace_meta`, `local_sequences`.
- `OfflineSchema.version = 2`; `migrate(db, old, new, {environment})` skips a brand-new file (`old == 0`) and a newer file (`old >= new`), runs `_v1ToV2` in one transaction, and wraps failures in `OfflineStorageException.migrationFailed`.
- `_v1ToV2` is the pattern to copy: it never overwrites a different record that already owns the new key, moves matching queue and conflict rows with the record, and is safe to run twice.
- Keys today: `ops_records` and `ref_snapshot` = `type|recordId`; `sync_queue` = `queueId` = `type|recordId`.

## 2. Principles

1. **No unsynced record is ever dropped.** Pending creates, updates, tombstones and conflicts survive every stage.
2. **Firebase is not touched.** Paths, field names, record ids and uId formats do not change; the migration is local only.
3. **One stage per release.** Each stage is shippable and reversible on its own.
4. **Old data stays until proven.** A new store is filled first; the old one is removed only in a later release.
5. **Do not claim success without a run.** Every stage below ends with checks that must be executed locally.

## 3. Stages

### Stage 1: correctness fixes (no schema change)

| Change | Evidence it addresses | Notes |
|---|---|---|
| Delete the snapshot when `child_removed` arrives for a synced record | F1 (`_handleChildRemoved`, `replaceType` unused) | Ghost records can still exist from before; add a one-time reconcile for non-windowed collections |
| Refuse (or workspace-key) a `snapshots.put` over a row owned by another workspace | F2 | Throw the same `OfflineScopeException` `ops_records` already uses |
| Block deletion of `payments` in `requestDelete` until reversal exists | F3 | Show a clear message in the Sync Records screen |
| Move `vehicle_controller.dart:297, 303` snapshot writes behind the repository | F6, audit Section 6 | |
| Decide each direct Firebase write: route, or document as online-only | F6 | `monitor_controller.dart:1708` (hard delete) first |

**Rollback:** revert the commit; no data format changed.

### Stage 2: schema v3 (the structural step)

Target stores: `records` (flat business map, key `workspaceId|entityType|recordId`) and `record_meta` (same key). `sync_queue` and `sync_conflicts` are re-keyed to the same workspace-scoped key. `workspace_meta`, `local_sequences` unchanged.

**Migration steps (single Sembast transaction, in this order):**

1. Read `oldVersion`; return if `0` or `>= 3` (same guard as today).
2. For each `ops_records` row: write `records[newKey] = data` (flat), `record_meta[newKey] = {isNew, revision, baseUpdatedAt, deletedAt, lastModifiedAt, syncStatus}`. Skip if the new key exists and holds a different record.
3. For each `ref_snapshot` row **with no ops row at the same type and id**: write `records[newKey] = data`, `record_meta[newKey] = {syncStatus: synced, baseUpdatedAt: data.updatedAt}`. If an ops row exists, the ops row already carries the pending value; the snapshot is dropped (its only extra information is the older server copy, kept implicitly by `baseUpdatedAt`).
4. Re-key `sync_queue` and `sync_conflicts` rows with the new workspace-scoped key.
5. Write counts per type before and after into a `migration_log` row; abort the transaction (so nothing changes) if any count of pending, tombstoned or conflicted rows differs.
6. **Keep `ops_records` and `ref_snapshot` untouched** (read-only) in this release.

**Conflict case:** two workspaces holding the same `type|recordId` cannot exist today in `ops_records` (guard) but can in `ref_snapshot` (last writer wins). The migration keeps the row's current `workspaceId`; the other account's copy is rebuilt from Firebase at its next online login. Offline-only accounts affected by this are **NOT VERIFIED** to exist; log them in `migration_log`.

**Backward compatibility:** until Stage 3, `DataCacheService` reads through a compatibility shim that maps `records` + `record_meta` back to `LocalRecord`-shaped values (14 `lib` files reference `LocalRecord`, all inside `lib/offline`), so the 21 files outside `lib/offline` that use `DataCacheService` see no change.

**Rollback:** the old stores are still present, so the previous app version can be restored from them; the new stores are ignored by it. A downgrade after new writes would lose those writes, so Stage 2 should be released only after Stage 1 has run for at least one release.

**Gate before starting:** the Option B benchmark described in the blueprint (Section 2A).

### Stage 3: cache as projection

`DataCacheService` keeps its eight maps and public API. Firebase listeners call `RecordRepository.ingestRemote` (one transaction; ignored if meta is pending or tombstoned; `child_removed` deletes a synced row or raises `remoteDeleted` for an edited one). The maps are filled from reactive queries on `records`.

**Rollback:** feature-flag the projection and keep the old listener path available for one release.

### Stage 4: remote-write hardening

| Change | Detail |
|---|---|
| `updateIfUnchanged` in the gateway | RTDB transaction comparing `updatedAt`; replaces read-then-merge (F5). Review Firebase rules first |
| Grouped payment write | Payment plus activity balance patches as one multi-path update (F4). Review per-path rules first |
| Delete ordering | Children before parents |
| `remoteDeleted` conflict | New `ConflictType` and resolution UI text |

### Stage 5: cleanup (separate release, after Stage 3 has run in the field)

Drop `ops_records` and `ref_snapshot`; remove `ReferenceSnapshotDao`, `LocalRecordDao`, `LocalRecordIndex`; split `LocalRecordRepository`; optionally fold `sync_queue` into `record_meta`. Removal needs the caller list in the blueprint to be empty first.

## 4. Existing-data checklist (run before and after Stage 2)

1. Count rows per `entityType` in `ops_records`, per `type` in `ref_snapshot`, per status in `sync_queue`, and rows in `sync_conflicts`.
2. List every `isNew == true` record and every tombstone (`deletedAt != null`).
3. After migration, confirm the same counts in `records` / `record_meta` / queue, and that each pending record's flat map equals the old `data`.
4. Confirm each queue entry still resolves to a record, and each conflict still resolves to its record.

## 5. Risks

| Risk | Mitigation |
|---|---|
| Migration aborts midway | Single transaction; nothing changes on failure; `migrationFailed` surfaces the cause |
| Unsynced record lost | Step 5 count check; old stores kept |
| Duplicate rows after re-run | Idempotent: skip existing new keys |
| Downgrade after Stage 2 | Documented; release after Stage 1 has soaked |
| Web storage limits / behaviour | **NOT VERIFIED**: test on Web with realistic volume before release |
| Rules reject CAS or grouped writes | Rules review in Stage 4; rules are not changed here |

## 6. Test plan for the migration

Unit tests on in-memory Sembast (same harness as `delete_sync_test.dart`): v2 fixture with pending create, pending update, tombstone, conflict, synced snapshot, snapshot plus ops for the same id, two workspaces with the same id; assert counts, flat-map equality, idempotent second run, abort on a forced count mismatch. All **NOT RUN**.

## 7. Commands to run locally (Android Studio terminal, project root)

```
git switch feature/record-sync-completion
flutter pub get
flutter analyze
flutter test test/offline
flutter build apk --debug
flutter build web
```

Manual device checks after the unit tests pass: offline create, update and delete then reconnect; kill the app with pending items and restart; two accounts on one device editing the same shared customer; delete a record on device A while device B is offline, then start B; pay an activity partly and fully offline, reconnect, and compare payment and balance in Firebase.

## 8. Recommended order

Run the existing tests locally and fix what fails; then Stage 1; then the benchmark; then Stage 2. Stages 3-5 only after Stage 2 has run in the field.
