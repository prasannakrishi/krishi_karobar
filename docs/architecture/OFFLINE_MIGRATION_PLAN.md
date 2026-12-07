# Offline Migration Plan (Sembast Roadmap)

**Repository:** `prasannakrishi/krishi_karobar`
**Branch / Commit:** `feature/record-sync-completion` @ `119fbeb7abcbbea40269e476ecdbb0ed5d65e7d8`
**Companion Documents:** `OFFLINE_ARCHITECTURE_AUDIT.md`, `OFFLINE_REFACTORING_BLUEPRINT.md`, `OFFLINE_MODEL_COVERAGE_MATRIX.md`.
**Status:** Migration Plan (Sembast Retention)

---

## 1. Migration Principles

1. **Retain Sembast:** Sembast remains the local database engine for Android and Web (`sembast_web`). Drift is excluded.
2. **Zero Data Loss:** Unsynced creates, edits, tombstones, and open conflicts are preserved across all migration steps.
3. **Gradual Rollout:** Each stage ships independently with zero breaking changes to existing GetX UI controllers or Firebase RTDB schemas.

---

## 2. Updated 5-Stage Architecture Roadmap

```
 [Stage 1: Correctness & Safety Fixes] (Completed)
                       │
                       ▼
 [Stage 2: Sembast Workspace Isolation & Key Hardening]
                       │
                       ▼
 [Stage 3: Repository & Data Projection] (Implemented, NOT validated)
                       │
                       ▼
 [Stage 4: Remote Sync & Conflict Hardening]
                       │
                       ▼
 [Stage 5: Cleanup & Performance Optimization]
```

---

## 3. Detailed Stage Breakdown

### Stage 1 — Correctness & Safety Fixes (Completed)
- **Commit:** `119fbeb7abcbbea40269e476ecdbb0ed5d65e7d8`
- **Scope:** Windowed Firebase query removal safety (`limitToLast` eviction protection), reference snapshot workspace validation, protection against generic payment deletion, and related cache/sync safety fixes.
- **Verification:** 55 automated offline tests passed successfully.

### Stage 2 — Sembast Workspace Isolation & Key Hardening
- **Scope:** Transition local Sembast store keys (`ops_records`, `ref_snapshot`, `sync_queue`) to workspace-scoped composite keys (`workspaceId|entityType|recordId`).
- **Safety:** Implement idempotent schema migration routines to re-key existing Sembast records without data loss during workspace switching or relogin.

### Stage 3 — Repository & Data Projection
- **Status:** Implemented in working tree, NOT validated (no Flutter/Dart SDK in the authoring session; format, analyze, test, builds not run). Not committed.
- **Scope:** Enhance repository boundaries and refine `DataCacheService` as a read-only projection over local Sembast records.

**Data flow (actual):** controllers -> `OfflineStorage` / `LocalRecordRepository` (all business-record writes; workspace + role checks) -> DAOs -> Sembast -> `DataCacheService` (in-memory Rx projection).

**Implemented (static review only)**
- `LocalRecordRepository.getRecord/listRecords`: optional `allowUnopenedWorkspace` for read-only projection while a session starts. Scope is still validated; an open workspace of another environment/owner is always refused. Writes never use it.
- `OfflineStorage`: `putReferenceSnapshot` (workspace-checked), `removeReferenceSnapshot` (workspace-checked), `listReferenceSnapshots` (owner-namespace keyed, not checked against the open workspace - the key `environment|owner` is the isolation). `vehicle_controller` uses `putReferenceSnapshot`.
- `DataCacheService` startup: reference snapshots (filtered by `Authz.canCachePath`, and for users/activities/vehicles by the same record-level rule as remote events), then pending records and tombstones on top. Pending wins; tombstones remove; partial patches merge over the projected record.
- Remote events: serialized in arrival order, skipped when any local record (pending or tombstone) exists for the id, dropped if the session ended (generation counter checked at start and after the local read).
- Remote non-windowed `child_removed`: removes the projection; deletes the reference snapshot only when no local row exists; keeps records with a pending edit.
- `clearCache` clears all eight observable collections (expenses and expense categories were previously leaked across relogin).
- `refreshLocalProjection()` re-applies pending records and tombstones from Sembast without network.
- `authUid` for projection reads comes from an injectable provider (default `OfflineStorage.requireAuthUid`).

**Tested (written, never executed)** - `test/offline/data_cache_projection_test.dart`: workspace-scoped reads/writes, cross-owner refusal (incl. unopened-workspace reads), same id in two workspaces, org-wide customer, activity vehicle association, tombstone preserved and not editable, pending update, empty DB, offline projection, rebuild after write/update/delete, pending vs snapshot precedence, tombstone vs snapshot, partial user patch, Authz gating (admin vs external), remote vs pending, remote vs tombstone, event ordering, remote delete + snapshot cleanup, queued-event drop after logout and after relogin, all-collection cleanup, owner switch.

**Untested**
- A remote event already past its first generation check when the logout happens (mid-flight): guarded by the second check after the local read; no deterministic test.
- Real Firebase listeners and `DataSnapshot` parsing (`_snapshotToMap`); tests inject through `debugApplyRemote` / `debugRemoveRemote` / `debugEnqueueEvent` (`@visibleForTesting`).
- `activateWorkspace` inside `initializeForUser` (it needs `SequenceService`; failure is caught and logged, as before).

**Deferred / compatibility boundary**
- Controllers still write the cache directly after a local save: 41 map assignment/remove statements and 45 `.refresh()` calls in 9 files (`activity_controller`, `activity_form_dialog`, `monitor_controller`, `payment_controller`, `sync_records_controller`, `user_controller`, `vehicle_controller`, `customer_controller`, `service_controller`), plus in-place object mutations. Sembast stays authoritative because every such write follows a successful repository save. Migrating them to `refreshLocalProjection()` is a follow-up.
- Direct store access outside `lib/offline/` still present: `sync_records_controller` (`queue.resetToPending` x3, `conflicts.resolve`, `snapshots.get`), `home_controller` (`queue.changes()` listener). Belong with Stage 4 queue/conflict work.
- `refreshLocalProjection()` cannot see a never-synced record that was purged locally (no tombstone); the deleting controller removes it from the cache.
- Pending local records are not filtered by `canCachePath` / `_isInScope` (a user's own unsynced write stays visible); only reference snapshots and remote events are.
- A pending record is merged over the projected snapshot copy, so a field absent from the local record keeps its snapshot value.
- Remote events still enter local storage only as cache-written reference snapshots; moving that into the sync engine is Stage 4.

**Behaviour changes to confirm:** remote delete now also removes the snapshot (when no local row); snapshot load now respects `canCachePath` and record scope. Because `_isInScope` for activities (upstream, `fdbaa4b` line) keeps only activities that are today, have a due balance or are live, startup from snapshots now shows the same subset the online listener shows; older fully paid activities no longer appear after an offline restart.

**Base note:** the branch was cut from the then-current tip of `feature/record-sync-completion` (`fdbaa4b`), 13 commits after `bd0c02d`; the patch applied without conflicts and the overlapping files were re-reviewed (`deleteLocalOnly` now returns `restoredBase`, which `refreshLocalProjection()` projects as the restored base record; `limitToLast` windows were removed upstream, `isWindowed` handling kept).

**Commands not executed:** `dart format .`, `flutter pub get`, `flutter analyze`, `flutter test`, `flutter test test/offline`, `flutter build apk --debug`, `flutter build web`.

### Stage 4 — Remote Sync & Conflict Hardening
- **Scope:** Harden outbox queue processing, multi-path atomic updates for payments/settlements, and conflict resolution rules.

### Stage 5 — Cleanup & Performance Optimization
- **Scope:** Prune obsolete Sembast stores and optimize query performance across large local datasets.

---

## 4. Preserved Business Rules & Signatures

- `id` is the immutable record GUID.
- `uId` is the display sequence.
- Customers are organization-wide (`organizationId`), not vehicle-owned.
- Activities retain `customerId`, `organizationId`, `vehicleId`, and `supervisorId`.
- Vehicle assignment belongs to the Activity.
- The exact method signature `generateActivityUid({required String serviceType, required String vehicleUId})` is 100% preserved.
