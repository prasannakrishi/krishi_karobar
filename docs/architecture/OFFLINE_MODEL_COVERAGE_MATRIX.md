# Offline Model Coverage Matrix

**Repository:** `prasannakrishi/krishi_karobar`  
**Baseline:** `phase-1` @ `f1eb5080ba213c7938f12ef215b36baa253bb521`  
**Updated:** 2026-12-15

## Product boundary: Office User App

> **Decision (2026-12-15):** This repository is the **Krishi Karobar Office User App** and remains the continuation of the existing Flutter project. It is not being replaced by a new office application. The Customer App and separate Central Admin App are planned as distinct clients of the Prasanna Krishi platform's centralized backend and shared business database. Those two applications and the shared-backend/API migration are **not implemented in this repository yet**. Office-facing roles and workflows remain in this app; enterprise-wide platform administration belongs to the separate Admin App. The existing Web Admin Login selector is an authentication entry point, not evidence that a separate Central Admin App exists. Firebase Realtime Database remains the current remote data layer; do not describe the future centralized backend as already delivered.

## 1. Entity and adapter coverage

| Entity | Firebase path | Adapter | Local-first role | Important constraint |
|---|---|---|---|---|
| Customer | `customers` | CustomerSyncAdapter | Organization-wide shared customer records | Not vehicle-owned; deduplication/sequence rules apply |
| Activity | `activities` | ActivitySyncAdapter | Operations record with vehicle/customer/supervisor references | Vehicle assignment belongs to Activity; live edits use patch path |
| Activity location | `activity_locations` | LocationSyncAdapter.activity | Activity-associated location data | Cascades/association must remain consistent |
| Expense | `expenses` | ExpenseSyncAdapter | Expense records | Expense UID uses dedicated offline allocation/reconciliation |
| Expense location | `expense_locations` | LocationSyncAdapter.expense | Expense-associated location data | Keep parent reference valid |
| Payment | `payments` | PaymentSyncAdapter | Payment and allocation records | Generic deletion is blocked; preserve settlement integrity |
| User | `users` | UserSyncAdapter | Admin-managed business user profile | Does not sync auth credentials/mapping |
| Vehicle | `vehicles` | VehicleSyncAdapter | Admin-managed vehicle master data | Live driver/supervisor assignments are handled separately |
| Service | `services` | ServiceSyncAdapter | Admin-managed service master data | Includes pricing type, minimum amount, and rate/unit semantics |
| Expense category | `expensecategories` | ExpenseCategorySyncAdapter | Expense master/reference data | Verify category cache refresh and authorization |

The adapter registry is the supported set of entities the sync engine can process. A registered adapter alone does not prove every form/controller path is offline-ready.

## 2. Common local persistence model

- Sembast stores: workspace metadata, operational records, sync queue, conflicts, reference snapshots, local sequences, and local deletion markers.
- Keys are workspace-scoped: `environment|ownerUserId|entityType|recordId` (conflicts use workspace + conflict ID).
- Repository writes persist record and queue state transactionally.
- `DataCacheService` projects reference snapshots plus pending records/tombstones into observable maps.
- The sync engine handles operation claims, dependency ordering, retries, idempotency, remote verification, and conflicts.

## 3. Business constraints

- `id`: immutable database key; `uId`: display sequence.
- Customer records are organization-wide.
- Activity records own vehicle assignment and reference customer, organization, and supervisor.
- Payment history is financially sensitive; no generic hard-delete path.
- Activity UID generation remains unchanged.
- Auth records/credentials are not business sync entities.

## 4. Feature-specific data

### Activity pricing
- Standard services retain time-based amount calculation.
- Trolly stores pricing type, minimum amount, distance, and rate/km.
- Day Rent stores pricing type, minimum amount, extra hours, and rate/hour.
- Recent Activity recalculation uses shared pricing helpers so display/edit calculations align with Monitor logic.

### Location
- Activity start/end location can be captured from GPS or selected through the map picker.
- If GPS permission or coordinates are unavailable, the workflow must preserve a manual entry/fallback path.
- Trolly distance can use Haversine distance from selected coordinates or manual distance input.

## 5. Verification matrix

| Scenario | Automated coverage | Manual verification still required |
|---|---|---|
| Workspace key isolation / schema v3 | Offline unit tests and migration tests exist | Upgrade existing device DB and confirm backup/quarantine recovery |
| Queue retry, dependency, conflict | Stage 4/5 offline tests exist | Live Firebase, app interruption, role denial |
| Three-way merge | Merger/conflict tests exist | Real multi-device concurrent edits |
| Payment atomicity and old dues | Focused offline tests exist | Real customer settlement and retry/reconnect |
| Monitor cross-device state | Controller/source changes merged | Two devices and two Web tabs |
| Manual activity service list | Source change merged | Compare supported services against Monitor for each vehicle type |
| GPS/map picker | Source change merged | Permission denied, GPS unavailable, Android/Web behavior |
| Trolly/Day Rent | Pricing helper tests and integration commits exist | GPS distance, manual override, time boundaries, Recent Activity edit |
| Admin Login | Guard and selector tests added | OTP + backend role mismatch, denied sign-in, Android unchanged |
| Android/Web persistence | Platform factories exist | Restart/reload and offline-to-online tests |

**Execution status for this documentation update:** no Flutter tests, analyzer, APK build, or Web build were run. Do not label these scenarios passed until the exact baseline commit is tested.
