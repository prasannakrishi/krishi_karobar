# Record Sync Inventory — Current Phase-1

**Repository:** `prasannakrishi/krishi_karobar`  
**Baseline:** `phase-1` @ `f1eb5080ba213c7938f12ef215b36baa253bb521`  
**Updated:** 2026-12-15  
**Supersedes:** Initial inventory from `feature/record-sync-completion` @ `048c5aa`.

## Product boundary: Office User App

> **Decision (2026-12-15):** This repository is the **Krishi Karobar Office User App** and remains the continuation of the existing Flutter project. It is not being replaced by a new office application. The Customer App and separate Central Admin App are planned as distinct clients of the Prasanna Krishi platform's centralized backend and shared business database. Those two applications and the shared-backend/API migration are **not implemented in this repository yet**. Office-facing roles and workflows remain in this app; enterprise-wide platform administration belongs to the separate Admin App. The existing Web Admin Login selector is an authentication entry point, not evidence that a separate Central Admin App exists. Firebase Realtime Database remains the current remote data layer; do not describe the future centralized backend as already delivered.

## 1. Current architecture

- Local database: Sembast for Android/file-backed platforms and IndexedDB via `sembast_web` on Web.
- Workspace: `environment|ownerUserId`; vehicle is a record scope/filter.
- Write path: feature controller -> `OfflineStorage` / `LocalRecordRepository` -> Sembast record + queue transaction -> `SyncEngine` -> adapter -> Firebase RTDB.
- Cache: `DataCacheService` projects snapshots and pending local records into observable maps.
- Sync: leases/claims, retry classification, dependency ordering, idempotency, tombstones, and conflict resolution.

## 2. Registered adapter inventory

| Entity | Firebase path | Adapter | Notes |
|---|---|---|---|
| Customer | `customers` | CustomerSyncAdapter | Organization-wide customer data |
| Activity | `activities` | ActivitySyncAdapter | Customer/vehicle/supervisor-linked operations |
| Activity Location | `activity_locations` | LocationSyncAdapter.activity | Activity location extension |
| Expense | `expenses` | ExpenseSyncAdapter | Expense UID service |
| Expense Location | `expense_locations` | LocationSyncAdapter.expense | Expense location extension |
| Payment | `payments` | PaymentSyncAdapter | Allocations and settlement integrity |
| User | `users` | UserSyncAdapter | Business profile only |
| Vehicle | `vehicles` | VehicleSyncAdapter | Does not overwrite live driver/supervisor assignment fields |
| Service | `services` | ServiceSyncAdapter | Pricing configuration/master data |
| Expense Category | `expensecategories` | ExpenseCategorySyncAdapter | Master/reference data |

`authUsers` remains an authentication mapping, not a business adapter. Credentials and authentication secrets must never be copied into operational sync records.

## 3. Create/update/delete behavior

- Local writes persist through the repository and queue; remote synchronization is asynchronous.
- Updates are revision-aware; newer local edits must not be overwritten by completion of an older sync attempt.
- Delete uses tombstones for remotely known records. Tombstones are retained until the remote delete is confirmed.
- Never-uploaded local records may be purged locally.
- Conflicted records require explicit conflict-safe handling; do not delete a remote record merely because its ID matches.
- Payments are protected from generic deletion.

## 4. Important direct Firebase integration boundary

The repository has evolved beyond the original inventory, but some controllers/services still perform direct Firebase operations for live behavior, session/authentication, audit, and selected operational updates. These paths are not all converted to adapter-only writes.

Before changing a direct call:
1. Identify whether it is authentication/session, live-presence, reference refresh, audit, or business-record mutation.
2. Check whether a local repository write already occurs.
3. Avoid duplicate remote writes or conflicting update order.
4. Preserve RTDB rules and existing role/vehicle constraints.
5. Add offline/reconnect and cross-device tests.

Authentication mappings, audit events, sequence allocation, and ephemeral live presence may have distinct semantics and should not be blindly routed through ordinary record adapters.

## 5. Key business invariants

- Customer ownership is organization-wide.
- Activity owns vehicle assignment.
- Existing Activity UID generation and model `id`/`uId` semantics are preserved.
- Payment settlement history is not removed through generic delete.
- Firebase RTDB rules are authoritative for remote access.
- Workspace switching/logout must not discard unsynchronized records.

## 6. Known verification gaps

- Complete direct Firebase read/write audit.
- Real Android and Web local persistence.
- Web multi-tab lease race and tab-close recovery.
- Cross-device Monitor pause/resume/stop.
- Payment allocation and duplicate retry.
- Synced/local-only/conflicted delete paths.
- Admin Login denial and RTDB role mismatch.
- Manual Activity form service filtering and location fallback.
- Trolly/Day Rent calculation and Recent Activity recalculation.

No runtime verification was performed as part of this document update.
