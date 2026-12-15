# Offline Architecture Audit — Current Phase-1 Baseline

**Repository:** `prasannakrishi/krishi_karobar`  
**Audited branch / commit:** `phase-1` @ `f1eb5080ba213c7938f12ef215b36baa253bb521`  
**Audit date:** 2026-12-15  
**Method:** Git history and source-level documentation review. No runtime verification was performed in this update.

## Product boundary: Office User App

> **Decision (2026-12-15):** This repository is the **Krishi Karobar Office User App** and remains the continuation of the existing Flutter project. It is not being replaced by a new office application. The Customer App and separate Central Admin App are planned as distinct clients of the Prasanna Krishi platform's centralized backend and shared business database. Those two applications and the shared-backend/API migration are **not implemented in this repository yet**. Office-facing roles and workflows remain in this app; enterprise-wide platform administration belongs to the separate Admin App. The existing Web Admin Login selector is an authentication entry point, not evidence that a separate Central Admin App exists. Firebase Realtime Database remains the current remote data layer; do not describe the future centralized backend as already delivered.

## 1. Final architecture decisions

- Retain Sembast as the only local operational database.
- Android/file-backed database name: `kk_offline_<environment>.db`.
- Web persistence: IndexedDB via `sembast_web`.
- Do not introduce Drift, SQLite, or a second sync engine.
- Workspace identity is `environment|ownerUserId`; Firebase Auth UID is stored separately.
- Vehicle selection is a record-level filter/access constraint, not part of workspace identity.
- Sembast is authoritative for local operational records. `DataCacheService` is the observable in-memory projection; Firebase RTDB remains the remote store and authorization boundary.

## 2. Store and key model

| Store | Responsibility | Key scope |
|---|---|---|
| `workspace_meta` | Workspace identity, state, access profile | Current workspace metadata |
| `ops_records` | Local business records, revisions, tombstones | `environment|owner|entityType|recordId` |
| `sync_queue` | Durable create/update/delete outbox entries | `environment|owner|entityType|recordId` |
| `sync_conflicts` | Unresolved conflicts and resolution metadata | `environment|owner|conflictId` |
| `ref_snapshot` | Server-confirmed reference snapshots | `environment|owner|type|recordId` |
| `local_sequences` | Offline ID counters | Entity/scope/year key |
| `local_deleted_keys` | Local deletion markers against stale remote events | Workspace/type/record |

The canonical key builder/parser is `lib/offline/core/offline_keys.dart`. Schema v3 migration validates old keys and record metadata, moves malformed/ambiguous rows to quarantine, verifies counts transactionally, refuses downgrade, and backs up file-backed databases before migration.

## 3. Current data flow

```text
Feature controllers
      |
      v
OfflineStorage / LocalRecordRepository
      |  one local transaction: record + queue state
      v
Sembast DAOs and stores
      |
      +----> DataCacheService (observable UI projection)
      |
      v
SyncEngine -> claim/lease -> dependency ordering -> SyncAdapterRegistry
      |
      v
SyncRemoteGateway -> Firebase Realtime Database
      |
      v
remote acknowledgement/read-back + _lastOpId verification
```

Remote events are ordered and session-generation guarded. The projection overlays pending local records over reference snapshots and applies tombstones so stale remote events do not resurrect local deletions.

## 4. Sync engine reliability

Stage 4 added guarded queue transitions, leases, stale-claim recovery, permanent/transient/pause-run error classification, scheduled retry, dependency blocking, update/delete conflict cases, and safe engine shutdown.

Stage 5 adds stable operation identity and remote idempotency verification via `_lastOpId`, plus `ThreeWayMerger` for non-overlapping field-level changes. Conflict resolution offers Keep Local, Keep Server, and Merge, with workspace/role checks. Cross-tab worker coordination uses Sembast transactions/leases, but must still be exercised in real browser tabs.

Tombstones remain until remote delete completion. A never-uploaded local create can be purged locally; a previously synced record requires the remote deletion workflow. Financial payments are protected from generic deletion; use a reversal/adjustment workflow if one is introduced.

## 5. Adapter coverage

Standard adapter coverage includes:
- Customer `customers`
- Activity `activities`
- Expense `expenses`
- Activity location `activity_locations`
- Expense location `expense_locations`
- Payment `payments`
- User `users`
- Vehicle `vehicles`
- Service `services`
- Expense category `expensecategories`

Authentication mappings such as `authUsers` are not ordinary business records and are not synchronized through these adapters.

## 6. Business invariants

- `id` is the immutable record key; `uId` is the human-readable display sequence.
- Customer ownership is organization-wide; customers are not vehicle-owned.
- Activity owns the vehicle assignment and references customer, organization, vehicle, and supervisor.
- Existing Activity UID generation must remain unchanged.
- Local authorization is defense-in-depth; RTDB rules are the remote security boundary.
- Never clear a workspace containing unsynchronized business data.

## 7. Remaining audit risks

- Direct Firebase side effects remain in some application workflows; not every read/write is proven local-first.
- Cross-device Monitor updates must be tested with simultaneous device/tab activity.
- Web multi-tab lease correctness requires real-browser testing.
- Payment allocation/reconciliation and deletion/reversal rules require end-to-end tests.
- Reference-data seeding and refresh must be tested through user/workspace changes.
- Android file database and Web IndexedDB restart/reload behavior require separate tests.
- GPS permission denial, manual location/distance fallback, and pricing recalculation require UI tests.

## 8. Verification

This is a source-level architecture audit only. It did not run Flutter/Dart tools or Firebase/device/browser tests. The exact latest commit must be formatted, analyzed, tested, and built locally before marking any runtime claim as verified.
