# Offline Model Coverage Matrix (Sembast Roadmap)

**Repository:** `prasannakrishi/krishi_karobar`
**Branch / Commit:** `feature/record-sync-completion` @ `119fbeb7abcbbea40269e476ecdbb0ed5d65e7d8`
**Companion Documents:** `OFFLINE_ARCHITECTURE_AUDIT.md`, `OFFLINE_REFACTORING_BLUEPRINT.md`, `OFFLINE_MIGRATION_PLAN.md`.
**Status:** Coverage Matrix (Sembast Retention)

---

## 1. Entity Capability & Storage Matrix

| Business Entity | Firebase Path | Local Store | Local Create | Local Read | Local Update | Local Delete | Sync Adapter & Rank | Sync Strategy & Failure Policy |
|:---|:---|:---|:---:|:---:|:---:|:---:|:---|:---|
| **Customer** | `/customers` | `ops`, `snap` | Yes | Yes (Cache) | Yes | Soft Delete / Local Delete | `CustomerSyncAdapter` (Rank 10) | Local-first, org-scoped (`organizationId`). Parent to Activity and Payment. |
| **Activity** | `/activities` | `ops`, `snap` | Yes | Yes (Cache) | Yes | Local-only delete / Tombstone | `ActivitySyncAdapter` (Rank 20) | Local-first, vehicle-assigned. Parent to Location and Payment Allocation. |
| **Activity Location** | `/activity_locations` | `ops`, `snap` | Yes | Yes (Merged) | Yes | Cascades with Activity | `LocationSyncAdapter.activity()` (Rank 25) | 1-to-1 extension to Activity. |
| **Expense** | `/expenses` | `ops`, `snap` | Yes | Yes (Cache) | Yes | Local-only delete / Tombstone | `ExpenseSyncAdapter` (Rank 30) | Local-first. `uId` allocated via `ExpenseUidService`. |
| **Expense Location** | `/expense_locations` | `ops`, `snap` | Yes | Yes (Merged) | Yes | Cascades with Expense | `LocationSyncAdapter.expense()` (Rank 35) | 1-to-1 extension to Expense. |
| **Payment** | `/payments` | `ops`, `snap` | Yes | Yes (Cache) | Immutable | **Blocked** (Reversal required) | `PaymentSyncAdapter` (Rank 40) | Local-first. Generic delete blocked in Stage 1 to protect settlement history. |
| **Vehicle** | `/vehicles` | `ops`, `snap` | Yes | Yes (Cache) | Yes | Soft Delete | `VehicleSyncAdapter` (Rank 3) | Local-first. Vehicle assignment belongs to Activity. |
| **User** | `/users` | `ops`, `snap` | Yes | Yes (Cache) | Yes | Soft Delete | `UserSyncAdapter` (Rank 2) | Role & permission bounds. System user `SU-01` exempt. |
| **Service** | `/services` | `ops`, `snap` | Yes | Yes (Cache) | Yes | Soft Delete | `ServiceSyncAdapter` (Rank 4) | Master data pricing and service unit definitions. |

---

## 2. Updated Roadmap & Business Rules

- **Database:** Sembast retained (`kk_offline_<env>.db`).
- **Roadmap:**
  1. Stage 1 — Correctness & Safety Fixes (Completed)
  2. Stage 2 — Sembast Workspace Isolation & Key Hardening
  3. Stage 3 — Repository & Data Projection (implemented, not validated)
  4. Stage 4 — Remote Sync & Conflict Hardening
  5. Stage 5 — Cleanup & Performance Optimization
- **Preserved Rules:** `id` (GUID), `uId` (display sequence), organization-wide customers, `generateActivityUid({required String serviceType, required String vehicleUId})` signature.

---

## 3. Stage 3 Projection Coverage

**Status:** Implemented in working tree, NOT validated (no Flutter/Dart SDK in the authoring session; format, analyze, test, builds not run). Not committed.

Cache path = key used by `DataCacheService`; snapshot type = `ReferenceType.canonical`; pending type = `SyncEntity.canonical`.

| Entity | Cache path | Snapshot projection (Authz) | Pending/tombstone projection | Remote events | Projection test written |
|:---|:---|:---|:---|:---|:---:|
| Customer | `customers` | `canCachePath` | Yes | Ordered, local wins | Yes |
| Activity | `activities` | `canCachePath` + `_isInScope` (today / due / live) | Yes (no scope filter) | Ordered, local wins | Yes |
| Expense | `expenses` | `canCachePath` | Yes (no path filter) | Ordered, local wins | Cleanup only |
| Payment | `payments` | `canCachePath` (org only) | Yes | Ordered, local wins | Yes (gating) |
| Vehicle | `vehicles` | `canCachePath` + `canViewVehicle` | Yes (`canViewVehicle`) | Ordered, local wins | Cleanup only |
| User | `users` | `canCachePath` + `_isInScope` | Yes, partial patches merged | Ordered, local wins | Yes |
| Service | `services` | `canCachePath` | Yes | Ordered, local wins | Cleanup only |
| Expense category | `expensecategories` | `canCachePath` | Yes | Ordered, local wins | Cleanup only |
| Activity / expense location | not a projected map | n/a | Ignored by projection | `activity_locations` merge unchanged | No |

"Untested" entries rely on code shared with the tested entities; none of the tests have been run.
