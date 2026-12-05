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
 [Stage 3: Repository & Data Projection]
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
- **Scope:** Enhance repository boundaries and refine `DataCacheService` as a read-only projection over local Sembast records.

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
