# Offline Model Coverage Matrix

**Repository:** `prasannakrishi/krishi_karobar`  
**Branch / commit:** `feature/record-sync-completion` @ `90e6986f233f279703fdb369eddb7de385e89539`  
**Companion Documents:** `OFFLINE_ARCHITECTURE_AUDIT.md`, `OFFLINE_REFACTORING_BLUEPRINT.md`, `OFFLINE_MIGRATION_PLAN.md`.  
**Status:** Refined Coverage Matrix (Phase 0.1 — Documentation Only)

---

## 1. Entity Capability & Storage Matrix

| Business Entity | Firebase Path | Sembast Store (Current) | Drift Table (Target) | Local Create | Local Read | Local Update | Local Delete | Sync Adapter & Rank | Sync Strategy & Failure Policy |
|:---|:---|:---|:---|:---:|:---:|:---:|:---:|:---|:---|
| **Customer** | `/customers` | `ops`, `snap` | `customers` | Yes | Yes (Cache) | Yes | Soft Delete / Local Delete | `CustomerSyncAdapter` (Rank 10) | Local-first, org-scoped (`organizationId`). Parent to Activity and Payment. |
| **Activity** | `/activities` | `ops`, `snap` | `activities` | Yes | Yes (Cache, Window 50) | Yes | Local-only delete / Tombstone | `ActivitySyncAdapter` (Rank 20) | Local-first, vehicle-assigned. Parent to Location and Payment Allocation. |
| **Activity Location** | `/activity_locations` | `ops`, `snap` | `activity_locations` | Yes | Yes (Merged) | Yes | Cascades with Activity | `LocationSyncAdapter.activity()` (Rank 25) | 1-to-1 extension to Activity. Foreign key `ON DELETE CASCADE`. |
| **Expense** | `expenses` | `ops`, `snap` | `expenses` | Yes | Yes (Cache, Window 100) | Yes | Local-only delete / Tombstone | `ExpenseSyncAdapter` (Rank 30) | Local-first. `uId` allocated via `ExpenseUidService`. |
| **Expense Location** | `/expense_locations` | `ops`, `snap` | `expense_locations` | Yes | Yes (Merged) | Yes | Cascades with Expense | `LocationSyncAdapter.expense()` (Rank 35) | 1-to-1 extension to Expense. Foreign key `ON DELETE CASCADE`. |
| **Payment** | `/payments` | `ops`, `snap` | `payments` + `payment_allocations` | Yes | Yes (Cache) | Immutable | **Blocked** (Reversal required) | `PaymentSyncAdapter` (Rank 40) | Atomic multi-path write with Activity balance patches. Generic delete blocked. |
| **Vehicle** | `/vehicles` | `ops`, `snap` | `vehicles` | Yes | Yes (Cache) | Yes | Soft Delete | `VehicleSyncAdapter` (Rank 3) | Local-first. Vehicle assignment belongs to Activity. |
| **User** | `/users` | `ops`, `snap` | `users` | Yes | Yes (Cache) | Yes | Soft Delete | `UserSyncAdapter` (Rank 2) | Role & permission bounds. System user `SU-01` exempt. |
| **Service** | `/services` | `ops`, `snap` | `services` | Yes | Yes (Cache) | Yes | Soft Delete | `ServiceSyncAdapter` (Rank 4) | Master data pricing and service unit definitions. |

---

## 2. Sync Queue Execution & Dependency Ranking

```
 [User: 2] ──► [Vehicle: 3] ──► [Service: 4] ──► [Customer: 10]
                                                         │
                                                         ▼
 [Payment: 40] ◄── [Location: 25] ◄── [Activity: 20] ────┘
       │
       └─► (Grouped Multi-Path Remote Update with Activity Settlement Patches)
```

1. **Dependency Check:** Child entries (Activity) verify parent presence in outbox/snapshots before executing.
2. **Execution Order:**
   - Queue entries run by `createdAt` timestamp pass.
   - Parent dependencies hold child execution in `QueueStatus.blocked` state without incrementing `attemptCount`.
3. **Deletion Cascade Order:**
   - Child records (Locations, Payment Allocations) delete before parent records (Activity, Payment).

---

## 3. Query Window Eviction Rules

| Entity Collection | Listener Query Window | Eviction Handling Rule |
|:---|:---:|:---|
| **Activities** | `limitToLast(50)` | `child_removed` event treated as **query window eviction**. Local reference snapshot preserved. |
| **Expenses** | `limitToLast(100)` | `child_removed` event treated as **query window eviction**. Local reference snapshot preserved. |
| **Other Collections** | Unlimited | `child_removed` verified via `readRecord` before removing local snapshot. |
