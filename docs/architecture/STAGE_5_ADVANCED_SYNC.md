# Stage 5 Architecture — Advanced Sync & Conflict Management

**Status:** Implemented and merged into `phase-1`.  
**Merge commit:** `1035e4da8d986a993e55a1a0b953d6c530fd725b` (2026-12-08).  
**Current baseline:** `phase-1` @ `f1eb5080ba213c7938f12ef215b36baa253bb521`.  
**Updated:** 2026-12-15.

## Product boundary: Office User App

> **Decision (2026-12-15):** This repository is the **Krishi Karobar Office User App** and remains the continuation of the existing Flutter project. It is not being replaced by a new office application. The Customer App and separate Central Admin App are planned as distinct clients of the Prasanna Krishi platform's centralized backend and shared business database. Those two applications and the shared-backend/API migration are **not implemented in this repository yet**. Office-facing roles and workflows remain in this app; enterprise-wide platform administration belongs to the separate Admin App. The existing Web Admin Login selector is an authentication entry point, not evidence that a separate Central Admin App exists. Firebase Realtime Database remains the current remote data layer; do not describe the future centralized backend as already delivered.

## 1. Remote idempotency

- Each queued operation has a stable `opId`.
- Adapter payloads carry the operation identity as `_lastOpId` on Firebase RTDB writes.
- On retry after an uncertain/lost acknowledgement, the engine checks remote operation identity to distinguish its own prior write from a foreign record or genuine conflict.
- This prevents duplicate creates and false conflict classification when the remote write succeeded but the client did not receive the acknowledgement.

## 2. Three-way field merge

`ThreeWayMerger` compares:
- **Base:** last server-confirmed version used by the local edit.
- **Local:** user's current local version.
- **Remote:** latest server version.

Non-overlapping field changes are combined automatically. If both sides changed the same field incompatibly, merge fails with the conflicting field names and requires explicit resolution. Merge must not silently choose a winner for overlapping edits.

## 3. Conflict resolution

Sync Records supports:
- **Keep Local:** retain local data and queue a new update against the current remote base.
- **Keep Server:** replace the local pending version with the remote version.
- **Merge:** apply the three-way result when fields do not overlap; otherwise ask for an explicit Keep Local/Keep Server choice.
- **Retry:** reset eligible failed/pending work and run the sync engine again.

Conflict actions are guarded by workspace and role authorization. Preserve both local and remote copies until a resolution is committed.

## 4. Cross-tab and worker safety

Sembast transaction/lease coordination is used to prevent concurrent Web tabs from claiming the same work. Stage 4 shutdown and stale-claim recovery remain in effect. This is source-level implementation; test real browsers with multiple tabs, tab termination, and reconnect before relying on the guarantee operationally.

## 5. Related fixes merged with Stage 5

- Activity Monitor pause/resume and field edits route through `LocalRecordRepository.patchRecord` when a local activity exists, enabling queued cross-device updates.
- Monitor cache binding/timer rehydration was hardened for cross-tab state changes.
- Sync Records retry feedback and orphan/not-queued cleanup were improved.
- Activity pricing and Trolly/Day Rent integration followed in later commits; see root README and offline status.

## 6. Verification

The Stage 5 implementation and test changes are merged. This document does not claim the latest branch has passed the test suite or production integration tests. Run formatting, analyzer, offline/full tests, Android build, Web build, and real multi-tab/Firebase checks on the exact current `phase-1` head.
