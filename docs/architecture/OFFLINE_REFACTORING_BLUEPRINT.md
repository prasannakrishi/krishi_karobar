# Offline Refactoring Blueprint

**Branch / commit:** `feature/record-sync-completion` @ `43627d46ef508074a15728b67768896aa3d7a04e`
**Companion documents:** `OFFLINE_ARCHITECTURE_AUDIT.md` (evidence, findings F1-F13), `OFFLINE_MODEL_COVERAGE_MATRIX.md`, `OFFLINE_MIGRATION_PLAN.md`.
**Status:** proposal. Nothing here is implemented. Nothing was run (**NOT RUN — Flutter/Dart unavailable**). Performance statements are reasoning, not measurements, and are marked NOT VERIFIED.

## 1. Recommendation in one paragraph

Do **not** rewrite. The sync layer (engine, registry, adapters, queue, conflict store, gateway) already matches the proposed shared-infrastructure design and is cleanly encapsulated. The real problems are in the **storage shape** and the **read path**: two stores hold the same record (`ops_records`, `ref_snapshot`), keys ignore the workspace, remote deletes never reach the snapshot, and the UI reads a cache that is a third copy. Fix those in stages: (1) correctness fixes that need no schema change; (2) one canonical flat `records` store, workspace-scoped keys, and a separate `record_meta`; (3) make `DataCacheService` a thin projection of that store; (4) harden remote writes (atomic update, atomic payment). Keep every Firebase path, field name, record id and uId signature.

## 2. Evaluation of the proposed design

### A. Canonical local business records: adopt, with one change

Use Sembast as the single local truth for the UI, with business fields stored **flat, exactly as in Firebase**, and no second nested copy.

Today a record can exist four times (audit F8): Firebase, `ref_snapshot.data`, `ops_records.data` (+ copied index fields), and the typed object in a `DataCacheService` map. The target keeps one stored row per record: the current local value (server copy with any pending edit applied). The "base" needed for conflict checks is one string (`baseUpdatedAt`), which already lives outside the business fields.

**Storage options compared**

| | Option A: one store per model | Option B: one `records` store, key `workspaceId\|entityType\|recordId` |
|---|---|---|
| Complexity | 10 store definitions, one DAO or a registry of stores; engine, tombstones, workspace wipe/counts, `listAllForOwner` and `UnsyncedRecordsReader` must iterate the registry | One store; the existing generic code (`LocalRecordDao`, `workspaceIdsForOwner`, `listTombstones`) keeps its shape |
| Query speed | Sembast has no secondary indexes, so every filtered `find` scans the **whole store**. Smaller stores (customers vs activities) scan less | Scans all types together. Filtering by type is a scan over everything |
| Querying needs found | Screens need by-customer, by-vehicle, by-status lists of one type; no cross-type query exists in feature code (searched) | Same queries work on flat business fields (`customerId`, `vehicleId`, `status`); customer's own id is the key |
| Migration | Route each old row by type into a new named store; a new store name per type | One source layout to one target layout (same shape as the existing `_v1ToV2`) |
| Maintainability | More plumbing per new model | Adding a model needs an adapter only |
| Reversibility | n/a | Reversible: DAOs are referenced only inside `lib/offline` (0 callers outside), so the choice can change without touching features |

**Recommendation: Option B**, because the existing engine, queue, tombstone and workspace code is already type-generic, and the app's data volume (one business) probably does not need per-type stores. This is **NOT VERIFIED**: no benchmark was run. **Gate:** before committing to Option B, benchmark a filtered `find` on a synthetic store (suggest 20,000 mixed records) on a low-end Android device and on Web. If a by-customer list takes noticeably longer than a screen transition, switch to Option A; the DAO boundary keeps that cheap.

**Isolation (fixes F2).** Put the workspace id in the key. A per-workspace database file is the stronger alternative, but it changes workspace lifecycle and its behaviour on Web (named IndexedDB databases per user) was not verified, so it is not recommended for the first pass.

**Flat records and envelope fields.** Because the stored map must equal the Firebase map, nothing else may live inside it: type and workspace come from the key; everything else goes to `record_meta` (B below). Filtering by workspace and type becomes a key-prefix filter instead of field equals; cost is the same scan.

### B. Separate local metadata: adopt; most fields already exist

| Proposed field | Exists today as | Where |
|---|---|---|
| recordType, recordId | `entityType`, `recordId` | key / `LocalRecord` |
| syncStatus | derived from queue `status` (`pending`, `syncing`, `failed`, `conflict`, waiting-for-parent) | `sync_queue` |
| operation | `SyncOperation` | `sync_queue` |
| localRevision | `revision` | `LocalRecord` |
| remoteRevision | none (only server `updatedAt` string) | add if CAS needs it (see 4.2) |
| baseVersion | `baseUpdatedAt` | `LocalRecord` |
| retryCount, nextAttemptAt | `attemptCount`, `nextAttemptAt` | `sync_queue` |
| tombstone | `deletedAt` / `isDeleted` | `LocalRecord` |
| lastModifiedAt | `updatedAt` | `LocalRecord` / business data |

Target: `record_meta` (same key as `records`) holds `isNew`, `revision`, `baseUpdatedAt`, `deletedAt`, `lastModifiedAt`, `syncStatus`. Whether to also fold `sync_queue` into it is **INVESTIGATE** (see file matrix): it would remove one more two-row-per-record pair, but `SyncQueueDao` (412 lines) and its transitions are already covered by tests, so keep it in the first pass.

**Non-upload guarantee.** Adapters must build payloads only from the flat record plus an explicit allow-list per adapter. A unit test should assert that no meta key appears in any adapter payload (today this holds by construction: payloads come from `data` only, checked for the customer and vehicle adapters, not all ten).

### C. Shared sync infrastructure: already present, harden it

Keep one `SyncEngine`, `SyncAdapterRegistry`, `SyncQueueDao`, `SyncConflictDao` and `SyncRemoteGateway`; adapters stay per type only for path, payload, parents and uId. Required hardening:

1. **Delete ordering:** delete children before parents. Today the delete branch of `_syncEntry` returns before the parent check and the queue is ordered by `createdAt`, so a customer can be removed before its activities (audit F14). Also stop counting "waiting for parent" as an attempt.
2. **Atomic updates (F5):** replace "read, compare `baseUpdatedAt`, then `mergeRecord`" with a Realtime Database transaction that compares `updatedAt` and applies the patch in one step (new gateway method `updateIfUnchanged`). Needs a Firebase rules check; do not change rules in this task.
3. **Atomic payment (F4):** today the activity balance update is written first and the payment second (the payment waits for its activity parents). Queue the payment and the activity balance changes as **one grouped operation** applied with one multi-path update (`FirebaseService.updateRecords` already exists at `firebase_service.dart:104`), so Firebase never holds the balance change without the payment. This is the one place where adapters genuinely differ. Per-path rule evaluation for multi-path writes must be checked first (NOT VERIFIED).
4. **Payment delete (F3):** until a compensating "reverse payment" operation exists, block generic deletion of `payments` in `requestDelete`.
5. **New conflict type `remoteDeleted`:** a remote delete of a record with a pending local edit becomes a conflict instead of silently dropping the edit.

### D. Repository responsibilities: one generic core, few specific repositories

- `RecordRepository` (generic): local CRUD, tombstone, queries on flat fields, transaction boundary, enqueue. This is what `LocalRecordRepository` already is, minus payment, conflict and sync-completion code.
- Specific repositories only where business rules differ: **Payment** (`savePaymentWithSettlements`, duplicate prevention, balance consistency), **Activity** (customer link, parent checks), **Expense** (uId reconcile).
- Reference-style types (user, vehicle, service, expense category) use the generic repository directly.
- Sync logic stays in the engine only, never in a model repository.
- `LocalRecordRepository` is 1,284 lines (F13); splitting it is a mechanical, low-risk step.

## 3. Current vs proposed data flow

**Current (read):** Firebase listener → `_addToCache` → typed map **and** `ref_snapshot.put` · app start → `_loadLocalSnapshotsAndOps` → map · UI reads map.
**Current (write):** controller → `saveLocal` → `ops_records` + `sync_queue` → engine → Firebase → `completeSync` → writes the server copy to `ref_snapshot` and removes the ops row and queue entry (if the record was edited while the sync ran, its `revision` differs and the row is kept). (Some controllers also write Firebase directly.)

**Proposed (read):** Firebase listener → `RecordRepository.ingestRemote` (one transaction; ignored if meta says pending/tombstoned; `child_removed` deletes the row if synced, raises `remoteDeleted` if edited) → `records` → reactive query → `DataCacheService` projection (same maps, same public API) → UI.
**Proposed (write):** controller → repository (validate, one transaction: `records` + `record_meta` + `sync_queue`) → engine → adapter → gateway (CAS update / grouped write) → ack → `completeSync` updates meta only (row already holds the value) → projection refreshes.

```
 Firebase listeners ──ingest──►  records  ◄──────── repository writes ◄── controllers
                                   │  ▲                       │
                               record_meta ◄─ sync_queue ◄────┘
                                   │
              reactive query       ▼                   SyncEngine ► Registry ► Adapter ► Gateway ► Firebase
 UI ◄── DataCacheService (projection, same API)
```

## 4. Keep / Simplify / Merge / Replace / Remove / Investigate

Caller counts are files referencing the name (`lib` / outside `lib/offline` / test); see audit Section 10.

| Item | Status | Callers | Responsibility and replacement |
|---|---|---|---|
| `ops_records` store | **REPLACE** | 4 lib files, 0 outside | Replaced by `records` (flat) + `record_meta` |
| `ref_snapshot` store | **MERGE** into `records` | `ReferenceSnapshotDao` 5 lib / 0 / 0; direct `snapshots.put` in `data_cache_service.dart` (~555), `vehicle_controller.dart:297, 303`, repository `completeSync` (~956) | A synced record is just a `records` row with meta `synced`; the two controller writes must go through the repository |
| `LocalRecord` | **REPLACE** (staged) | 14 lib / 0 / 3 tests | Split into flat business map + `RecordMeta`; keep a compatibility shim during migration |
| `LocalRecordRepository` | **SIMPLIFY** (split) | 3 lib / 0 / 1 | Generic `RecordRepository`; payment, conflict and sync-completion code move to their own classes. Delete/tombstone logic added in `43627d4` is kept |
| `ReferenceSnapshotDao` | **REMOVE** after merge | 5 / 0 / 0 | Replaced by the record DAO; `replaceType` (no callers) goes with it; its only unique duty, wiping a type, is replaced by key-prefix delete |
| `LocalRecordDao` | **REPLACE** | 4 / 0 / 0 | Record DAO over `records` with workspace-scoped keys |
| `LocalRecordIndex` / `RecordIndexFields` | **REMOVE** (after flat storage) | 4 / 0 / 0 | Filters run on flat business fields (`customerId`, `vehicleId`, `status`); a customer's own `customerId` is its key. `ownerType` is written but never read outside the repository: **INVESTIGATE** before dropping |
| `SyncQueueDao` | **KEEP** (INVESTIGATE merge into meta later) | 4 / 0 / 0 | Backoff, ordering, status transitions |
| `SyncConflictDao` | **KEEP** | 4 / 0 / 0 | Add `remoteDeleted` type |
| `SyncEngine` | **KEEP + SIMPLIFY** | 2 / 0 / 3 | Split `_syncEntry` into create, update, delete handlers; delete ordering; CAS update |
| `SyncRemoteGateway` | **KEEP, extend** | 2 / 0 / 3 | Add `updateIfUnchanged`, grouped write; existing `deleteRecord` stays |
| `SyncAdapterRegistry` + adapters | **KEEP** | 3 / 0 / 1 | Unchanged; registry keeps requiring canonical names |
| `DataCacheService` | **SIMPLIFY to projection** | 24 / 21 outside / 0 tests | Keep the eight maps and public API (21 outside callers); replace direct listener-to-map and snapshot writes with repository ingest and reactive queries |
| `WorkspaceRepository` | **KEEP** | 4 / 0 / 0 | Adapt wipe/count to new stores |
| `WorkspaceAccess`, `OfflineEntityRoles` | **KEEP** | 7 / 0 / 6; 3 / 0 / 0 | Authorization unchanged |
| `LocalSequenceDao` | **KEEP** | 3 / 0 / 0 | Offline expense counter |
| UID services (`ExpenseUidService`, format, remote, `SequenceService`) | **KEEP** | `SequenceService` 15 / 11 outside; `ExpenseUidService` 4 / 0 / 3 | Signatures, including `generateActivityUid({serviceType, vehicleUId})`, unchanged |
| `UnsyncedRecordsReader` | **KEEP** (adapt) | 2 / 1 / 2 | Read from new stores |
| `OfflineSchema` | **KEEP** | 2 / 0 / 0 | Add v3 migration |
| Direct Firebase writers (audit Section 6) | **INVESTIGATE** each | see audit | Decide per call: route through repository, or keep as intentionally online-only (audit log, registration) |

Every removed responsibility has a replacement above. Nothing is recommended for deletion before its callers are migrated.

## 5. Business safety rules (preserved)

| Rule | How it is preserved |
|---|---|
| `id` immutable, `uId` is display only, never regenerated on edit | Key uses `id`; `uId` stays a business field; existing UID signatures untouched. Customer and activity uId remain issued at sync time (F12) |
| Customers organization-wide, not vehicle-owned | Unchanged Firebase path `customers`; no `vehicleId` on customers (`customer_model.dart` has none). **Gap:** `organizationId` does not exist in the schema (F9); the owner must decide whether it should |
| Workspace isolation, no cross-user leakage; guests get no unauthorized local data | Workspace id in every key (F2); `OfflineEntityRoles` / `WorkspaceAccess` unchanged |
| Atomic payments, balance consistency, duplicate prevention | Local transaction kept; remote grouped write added (F4); duplicate id refusal kept |
| Expense uId sequence safety | `ExpenseUidService` unchanged |
| Parent-child ordering, unsynced retention, tombstones, conflicts, stale protection | Engine ranks kept; delete order added; `remoteDeleted` conflict; CAS update |
| Login, authorization, navigation, UI, calculations, Firebase paths, field names, customer sharing | Not touched by any stage |

## 6. Risks and mitigations

| Risk | Mitigation |
|---|---|
| Data loss during store migration (unsynced records) | Single-transaction migration; keep old stores until verified; idempotent re-run; pre-migration export to a backup store; a dry run that counts rows per type before and after |
| Two accounts sharing records on one device | Workspace-scoped keys first (Stage 2); test with two workspaces and the same id |
| Ghost records and missed remote deletes (F1) | Stage 1 fix; reconciliation rule for windowed collections is **undecided** (a record outside the `limitToLast` window cannot be inferred deleted); resolve with a lazy per-record `readRecord` check |
| Performance of Option B | Benchmark gate (Section 2A) |
| Multi-path write and CAS vs Firebase rules | Review rules before Stage 4; do not change rules in this task |
| Regressions in 24 files that use `DataCacheService` | Keep its public API; change only how its maps are filled |
| Clock-based conflict detection | Prefer a server-assigned revision if rules allow; otherwise keep `updatedAt` CAS |

## 7. Test plan

All **NOT RUN**. "Exists" means a test file was read; it does not mean the test passes.

| Required verification | Existing test | Gap |
|---|---|---|
| `flutter analyze`, `flutter test`, Android debug build, Web build | none run | Run locally (commands in the migration plan) |
| Offline create / update | `payment_settlement_test`, `unsynced_records_reader_test`, `dashboard_sync_records_test` | No generic create/update-through-engine test for every type |
| Offline delete | `delete_sync_test` (14 tests, written on this branch) | Payment delete reversal; delete ordering |
| Retry after failure | `delete_sync_test` (delete retry), `sync_recovery_test` | Create/update retry with backoff timing |
| App restart recovery | `sync_recovery_test`, `delete_sync_test`, `dashboard_sync_records_test` | Restart with pending create + conflict |
| Multi-device sync | none | Listener ingest tests with a fake remote |
| Concurrent edit conflict | `dashboard_sync_records_test` covers classification only | Engine conflict detection: `idConflict`, `dataConflict`, CAS race |
| Organization isolation | one snapshot-isolation test in `delete_sync_test` | Same record id in two workspaces for `ops` and `snap` |
| Multiple account login isolation | `WorkspaceAccess` referenced in 6 test files (content not audited) | Explicit two-account switch test |
| Atomic payment | `payment_settlement_test` (7 tests) | Remote grouped write |
| UID uniqueness | `ExpenseUidService` referenced in 3 test files | Customer/activity uId collision; offline expense reconcile |
| Firebase acknowledgement failure | `delete_sync_test` (permission-denied, timeout) | Create/update ack failure; lost-ack replays |
| Duplicate operation prevention | `payment_settlement_test` (same payment id), `delete_sync_test` (double delete) | Double create after lost ack |
| `DataCacheService` | none | Projection and ingest tests |

## 8. Recommended implementation sequence

1. **Stage 1 (no schema change):** snapshot delete on `child_removed`; refuse or key-guard `snapshots.put` across workspaces; block payment delete; route the two controller `snapshots.put` calls and decide each direct write.
2. **Stage 2:** schema v3: workspace-scoped keys, merge `ops_records` + `ref_snapshot` into `records`, add `record_meta`. Benchmark first.
3. **Stage 3:** `DataCacheService` as projection; repository `ingestRemote`.
4. **Stage 4:** CAS update, grouped payment write, `remoteDeleted`, delete ordering.
5. **Stage 5 (optional):** fold `sync_queue` into meta; split `LocalRecordRepository`.

Each stage ships separately, with its tests green locally, before the next begins.

## 9. Final recommendation

Adopt the proposed design with these decisions: Option B storage (after the benchmark), workspace-scoped keys, flat records plus `record_meta`, a projection-style `DataCacheService`, and no rewrite of the sync engine. Do Stage 1 first: it fixes data-integrity findings F1-F3 with no schema change and no change to UI behaviour. Defer everything structural until the existing tests have actually been run on a machine with Flutter.
