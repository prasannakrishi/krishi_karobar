# Offline Migration Plan

**Repository:** `prasannakrishi/krishi_karobar`  
**Branch / commit:** `feature/record-sync-completion` @ `90e6986f233f279703fdb369eddb7de385e89539`  
**Companion Documents:** `OFFLINE_ARCHITECTURE_AUDIT.md`, `OFFLINE_REFACTORING_BLUEPRINT.md`, `OFFLINE_MODEL_COVERAGE_MATRIX.md`.  
**Status:** Architecture Refinement (Phase 0.1 — Documentation Only)

---

## 1. Migration Principles

1. **Zero Data Loss:** Unsynced creates, edits, tombstones, and open conflicts are preserved across all migration steps.
2. **Platform Separation:** Drift SQLite migration applies strictly to **Android**. Flutter Web operates online against Firebase RTDB.
3. **Idempotence:** Every migration step is repeatable and crash-safe. Sembast data files are retained as backup (`.bak`).
4. **Gradual Rollout:** Each stage ships independently with zero breaking changes to existing GetX UI controllers or Firebase RTDB schemas.

---

## 2. Refined Five-Stage Implementation Plan

```
 [Stage 1: Correctness & Safety Fixes] (Sembast)
                  │
                  ▼
 [Stage 2: Drift SQLite Integration & Schema v3] (Android)
                  │
                  ▼
 [Stage 3: DataCacheService as Reactive Projection]
                  │
                  ▼
 [Stage 4: Remote Synchronization Hardening] (Multi-Path Write)
                  │
                  ▼
 [Stage 5: Sembast Legacy Cleanup]
```

### Stage 1: Correctness & Safety Fixes (No Schema Change)
- **F1 Correction:** Update `DataCacheService` so `child_removed` events on windowed queries (`activities: 50`, `expenses: 100`) are classified as query window evictions, preserving local reference snapshots.
- **F2 Correction:** Apply workspace scope checks (`workspaceId = environment|ownerUserId`) on snapshot writes.
- **F3 Correction:** Block generic payment deletion in Sync Records UI to protect settlement history.
- **F6 Correction:** Move direct snapshot writes behind repository interface.

### Stage 2: Drift SQLite Integration & Schema v3 (Android Only)
- Benchmark Drift SQLite vs Sembast query performance.
- Create Drift database tables (`customers`, `activities`, `activity_locations`, `payments`, `payment_allocations`, `expenses`, `expense_locations`, `vehicles`, `users`, `services`, `sync_outbox`, `record_sync_state`, `sync_conflicts`, `workspace_meta`, `local_sequences`).
- Execute `SembastToDriftMigrator` transactionally:
  - Migrate `ops_records` $\rightarrow$ Drift business tables + `record_sync_state`.
  - Migrate `sync_queue` $\rightarrow$ `sync_outbox`.
  - Migrate `sync_conflicts` $\rightarrow$ `sync_conflicts`.
  - Migrate `ref_snapshot` $\rightarrow$ Drift business tables.
- Verify row counts before setting `sembast_drift_migration_completed_v1 = true`.

### Stage 3: DataCacheService as Reactive Projection
- Refactor `DataCacheService` maps to act as read-only GetX projections over Drift SQLite stream queries on Android.
- Maintain existing public API (`cache.activities`, `cache.customers`, etc.) for all 21 feature callers.

### Stage 4: Remote Synchronization Hardening
- Implement atomic multi-path remote update for Payments and Activity settlements:
  $$\text{Payment Write} + \text{Activity Settlement Patches} \implies \text{Single Firebase Multi-Path Update}$$
- Implement compare-and-set (`updateIfUnchanged`) gateway operations.
- Enforce child-first deletion ordering (Locations/Allocations deleted before parent Activity/Payment).

### Stage 5: Legacy Sembast Cleanup
- Archive legacy Sembast store files to `krishi_karobar.db.bak`.
- Remove Sembast DAOs from Android build pipeline.

---

## 3. Verification Commands & Acceptance Checklist

### Verification Commands (Project Root):
```bash
# 1. Verify static code analysis
flutter analyze

# 2. Run automated offline test suite
flutter test test/offline

# 3. Verify Android debug build
flutter build apk --debug

# 4. Verify Web build
flutter build web
```

### Acceptance Criteria Checklist:
- [ ] **AC-1:** Window eviction on `limitToLast` queries does not delete local reference snapshots.
- [ ] **AC-2:** Multi-account switching on same device maintains strict workspace key isolation.
- [ ] **AC-3:** Payment deletion in Sync Records UI is blocked.
- [ ] **AC-4:** Payment creation and activity balance updates sync as one atomic multi-path write to Firebase.
- [ ] **AC-5:** Unsynced parent dependency wait does not increment `attemptCount`.
- [ ] **AC-6:** Sembast-to-Drift migration runs idempotently without dropping pending outbox entries.
