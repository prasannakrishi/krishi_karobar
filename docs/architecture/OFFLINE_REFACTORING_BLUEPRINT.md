# Offline Refactoring Blueprint — Sembast Retention

**Repository:** `prasannakrishi/krishi_karobar`  
**Current baseline:** `phase-1` @ `f1eb5080ba213c7938f12ef215b36baa253bb521`  
**Updated:** 2026-12-15

## Product boundary: Office User App

> **Decision (2026-12-15):** This repository is the **Krishi Karobar Office User App** and remains the continuation of the existing Flutter project. It is not being replaced by a new office application. The Customer App and separate Central Admin App are planned as distinct clients of the Prasanna Krishi platform's centralized backend and shared business database. Those two applications and the shared-backend/API migration are **not implemented in this repository yet**. Office-facing roles and workflows remain in this app; enterprise-wide platform administration belongs to the separate Admin App. The existing Web Admin Login selector is an authentication entry point, not evidence that a separate Central Admin App exists. Firebase Realtime Database remains the current remote data layer; do not describe the future centralized backend as already delivered.

## 1. Architecture direction

Retain Sembast for Android and Web (IndexedDB through `sembast_web`). Do not introduce Drift, SQLite, or a parallel queue/engine.

Workspace identity is `environment|ownerUserId`. Vehicle selection is a record-level access constraint. Firebase Auth UID remains separate from the business user ID.

## 2. Target/current component responsibilities

| Component | Responsibility |
|---|---|
| `LocalDatabase` / database factories | Platform-specific Sembast open/close |
| `OfflineSchema` / `OfflineKeys` | Schema migration and canonical workspace-scoped keys |
| `WorkspaceRepository` | Open, lock, reactivate, and protect dirty workspace lifecycle |
| `LocalRecordRepository` | Scoped local record CRUD, patches, tombstones, queue transactions, conflict resolution |
| DAOs | Store-level operations for records, queue, conflicts, snapshots, sequences |
| `OfflineStorage` | Application-facing offline facade |
| `SyncEngine` | Claims, dependencies, retry, idempotency, remote verification, conflict handling, shutdown |
| `SyncAdapterRegistry` | Entity-specific serialization and remote paths |
| `SyncRemoteGateway` | Firebase RTDB remote operations |
| `DataCacheService` | Observable in-memory projection for existing UI |
| `ThreeWayMerger` | Field-level merge for non-overlapping local/remote changes |

## 3. Data flow

```text
Controller
  -> OfflineStorage / LocalRecordRepository
  -> Sembast transaction (record + queue)
  -> DataCacheService projection
  -> SyncEngine (lease + dependency + retry)
  -> SyncAdapter
  -> SyncRemoteGateway
  -> Firebase RTDB
```

Remote events are ordered and session-generation guarded. Pending local data overrides the reference snapshot; tombstones hide stale remote copies. Do not make the observable cache the source of truth.

## 4. Completed implementation stages

1. Correctness/safety baseline.
2. Workspace-scoped keys and schema v3 migration.
3. Repository and cache projection hardening.
4. Queue reliability, leases, retry/error classification, dependency blocking, conflict safety, and engine shutdown.
5. Remote idempotency using stable `opId` / `_lastOpId`, field-level three-way merge, and conflict actions.

These stages are merged into `phase-1`. Further work should focus on coverage and verification rather than designing a second offline architecture.

## 5. Compatibility boundaries and invariants

- Preserve model `id` and `uId` semantics and existing Activity UID generation.
- Customer is organization-wide; vehicle assignment belongs to Activity.
- Payment settlement history must not be removed by generic delete.
- Auth credentials and `authUsers` are not ordinary sync entities.
- Firebase RTDB rules remain authoritative for remote access.
- Never discard dirty workspace data during logout, owner switch, or migration.

## 6. Follow-up refactoring

- Inventory direct Firebase operations still outside the local repository/sync engine.
- Move any remaining business writes to local-first persistence only after validating semantics and rollback.
- Reduce direct cache mutation only when replacement preserves current GetX UI behavior.
- Encapsulate remaining direct DAO calls behind repository APIs.
- Verify all paths in Android and Web; real multi-tab concurrency needs browser tests.
- Keep changes file-by-file and avoid unrelated auth/routing/controller/storage rewrites.
