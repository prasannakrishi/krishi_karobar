# Offline Migration Plan — Sembast-Only Roadmap

**Repository:** `prasannakrishi/krishi_karobar`  
**Current baseline:** `phase-1` @ `f1eb5080ba213c7938f12ef215b36baa253bb521`  
**Updated:** 2026-12-15  
**Companion documents:** Architecture Audit, Refactoring Blueprint, Model Coverage Matrix, Schema v3 Migration.

## Product boundary: Office User App

> **Decision (2026-12-15):** This repository is the **Krishi Karobar Office User App** and remains the continuation of the existing Flutter project. It is not being replaced by a new office application. The Customer App and separate Central Admin App are planned as distinct clients of the Prasanna Krishi platform's centralized backend and shared business database. Those two applications and the shared-backend/API migration are **not implemented in this repository yet**. Office-facing roles and workflows remain in this app; enterprise-wide platform administration belongs to the separate Admin App. The existing Web Admin Login selector is an authentication entry point, not evidence that a separate Central Admin App exists. Firebase Realtime Database remains the current remote data layer; do not describe the future centralized backend as already delivered.

## 1. Migration principles

1. Retain Sembast on Android and Web; do not add Drift/SQLite.
2. Preserve unsynced creates, updates, tombstones, and conflicts through all migrations.
3. Keep existing model IDs, display sequences, Firebase paths, and business rules stable.
4. Keep migration changes incremental and independently verifiable.
5. Do not mark source implementation as runtime-verified unless Flutter tests/builds were run on the exact commit.

## 2. Stage completion

| Stage | Scope | Current status |
|---|---|---|
| 1 — Correctness and safety | Query-window handling, snapshot validation, payment deletion protection, initial offline correctness | Completed and merged |
| 2 — Workspace isolation | Composite workspace keys, centralized key builder, schema v3 migration, quarantine and backup safeguards | Completed and merged |
| 3 — Repository/cache projection | Sembast repository boundaries, local projection, ordered remote events, session-generation guards | Completed and merged |
| 4 — Sync reliability | Queue leases/transitions, stale recovery, error classification, dependency blocking, retry/backoff, conflict lifecycle, shutdown safety | Completed and merged |
| 5 — Advanced sync | Remote idempotency, stable operation IDs, three-way field merge, conflict actions, cross-tab safety improvements | Completed and merged |

Stage completion means implementation was merged into `phase-1`; it does not certify full offline feature coverage or release verification.

## 3. Current data path

```text
Feature controller -> OfflineStorage / LocalRecordRepository
                    -> Sembast record + queue transaction
                    -> DataCacheService observable projection
                    -> SyncEngine -> Adapter -> Firebase RTDB
```

The cache is a projection, not the primary local database. Pending records override snapshots; tombstones suppress stale data. Remote event handling is ordered and session-generation guarded.

## 4. Current entity integration

The standard registry covers customer, activity, expense, activity location, expense location, payment, user, vehicle, service, and expense category. Authentication mappings and credentials are excluded from ordinary business-record sync.

The app includes local-first persistence for key activity, customer, expense, location, and payment workflows. Payment settlement writes are designed to keep payment and affected activity balances atomic in the local repository. Monitor pause/resume/field edits now use repository patches for cross-device synchronization when a local activity record exists.

## 5. Application-level work included in the current baseline

- Trolly: minimum amount + rate/km × distance; GPS coordinates can produce Haversine distance, with manual distance entry as fallback/override.
- Day Rent: minimum amount + hourly rate × extra hours.
- Standard time-based service calculation remains unchanged.
- Pricing inputs are stored as an activity pricing snapshot and reused by Recent Activity recalculation.
- Manual activity form now shares Monitor-style service compatibility filtering and GPS/Google Maps location pickers.
- Web Admin Login is an OTP-authenticated request with a second authorization check against the business profile and RTDB auth role mapping.
- New-day recovery offers actions for existing active records instead of a repeated unresolvable warning.

## 6. Follow-up verification/migration work

1. Audit all remaining direct Firebase read/write paths and decide whether each is remote-only, reference refresh, or should become local-first.
2. Test old and new workspace data on shared devices; verify schema v3 backup, rollback, and quarantine recovery.
3. Verify payments with multiple allocations, retries, older dues, cancelled/tombstoned activities, and reconnect.
4. Verify tombstone behavior for local-only, synced, and conflicted records.
5. Verify real Web multi-tab claims and Android process interruption.
6. Verify reference snapshots and authorization after logout/login as another user.
7. Test all pricing modes and location permission/fallback paths.
8. Run Android and Web builds/tests on the exact branch head.

## 7. Verification commands

```bash
dart format .
flutter analyze
flutter test
flutter build apk --flavor=dev
flutter build web
```

Record command output and tested commit SHA. Do not copy earlier test results forward as proof of the latest branch.
