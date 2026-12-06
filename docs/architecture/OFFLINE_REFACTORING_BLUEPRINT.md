# Offline Refactoring Blueprint (Sembast Roadmap)

**Repository:** `prasannakrishi/krishi_karobar`
**Branch / Commit:** `feature/record-sync-completion` @ `119fbeb7abcbbea40269e476ecdbb0ed5d65e7d8`
**Companion Documents:** `OFFLINE_ARCHITECTURE_AUDIT.md`, `OFFLINE_MODEL_COVERAGE_MATRIX.md`, `OFFLINE_MIGRATION_PLAN.md`.
**Status:** Architecture Refactoring Blueprint (Sembast Retention)

---

## 1. Executive Summary: Sembast Retention

We will **retain Sembast as the local database** for Android (`kk_offline_<env>.db`) and Web (IndexedDB via `sembast_web`).
- **No Drift:** Drift SQLite will not be introduced.
- **Incremental Hardening:** We will refactor and harden the existing Sembast storage architecture incrementally through well-defined stages.

---

## 2. Stage 2 Focus: Sembast Workspace Isolation & Key Hardening

### The Isolation Problem
Currently, Sembast stores (`ops_records`, `ref_snapshot`, `sync_queue`) use string keys formatted as `type|recordId` without embedding the `workspaceId` in the primary key itself (`workspaceId` is only stored inside the record map).
- **Risk:** When multiple accounts or workspaces operate on the same device, record key collisions can occur for shared records (such as organization-wide customers).

### Target Workspace-Aware Composite Key Design
In Stage 2, key generation across local Sembast stores will be hardened to use a strict workspace-scoped composite key format:
$$\text{Key} = \text{workspaceId} \mid \text{entityType} \mid \text{recordId}$$

### Stage 2 Objectives:
1. **Workspace-Scoped Keys:** Embed `workspaceId` in all local Sembast store keys.
2. **Multi-Account Isolation:** Ensure data from Workspace A never collides with or exposes data from Workspace B on shared devices.
3. **Queue & Conflict Compatibility:** Align `SyncQueueEntry` and `SyncConflict` keys with workspace scoping.
4. **Backward-Compatible Migration:** Provide an idempotent schema migration routine to safely re-key existing Sembast records without data loss.

---

## 3. Updated 5-Stage Roadmap

1. **Stage 1 — Correctness & Safety Fixes (Completed)**
2. **Stage 2 — Sembast Workspace Isolation & Key Hardening**
3. **Stage 3 — Repository & Data Projection** (implemented, not validated)
4. **Stage 4 — Remote Sync & Conflict Hardening**
5. **Stage 5 — Cleanup & Performance Optimization**

---

## 4. Preserved Business Rules & Signatures

- `id` is the immutable database record GUID.
- `uId` is the display sequence.
- Customers are organization-wide (`organizationId`), not vehicle-owned.
- Activities retain `customerId`, `organizationId`, `vehicleId`, and `supervisorId`.
- Vehicle assignment belongs to the Activity.
- The exact method signature `generateActivityUid({required String serviceType, required String vehicleUId})` is 100% preserved.

---

## 5. Stage 3 Design: Repository & Data Projection

**Status:** Implemented in working tree, NOT validated (no Flutter/Dart SDK in the authoring session; format, analyze, test, builds not run). Not committed.

```text
Controllers -> OfflineStorage / LocalRecordRepository -> DAOs -> Sembast
                                                            |
                          DataCacheService (read-only projection, Rx maps for the UI)
                          ^ pending records + tombstones (repository, scope-validated)
                          ^ reference snapshots (owner namespace, Authz-filtered)
                          ^ remote events (only when no local row exists for the id)
```

- **Ownership:** Sembast owns business records. The cache holds derived in-memory copies and persists only reference snapshots (never pending data).
- **Precedence:** pending local record > tombstone (hides) > remote event / snapshot.
- **Workspace enforcement:** write scope = open workspace + role check; read scope = same, with `allowUnopenedWorkspace` only for startup reads (never for writes), still refusing another environment/owner.
- **Session safety:** generation counter bumped on every clear; queued remote events are dropped, and a read that straddles a logout is discarded.
- **UI compatibility:** observable maps, `getCache`, `getCachedRecord(s)`, `getRecordByValue`, `initializeForUser`, `clearCache` unchanged. Added: `refreshLocalProjection()`.
- **Compatibility boundary (deferred):** controllers keep writing the cache after a successful repository save.
- **Stage 4 dependencies:** sync-engine-owned snapshot writes; queue/conflict access behind repository APIs; conflict handling when a remote delete meets a pending edit.
- **Tested / untested:** see `OFFLINE_MIGRATION_PLAN.md` Stage 3 section (tests written, none executed).
