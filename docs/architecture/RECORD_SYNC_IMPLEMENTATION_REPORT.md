# Record Sync Implementation Report — Current Status

**Repository:** `prasannakrishi/krishi_karobar`  
**Current integrated branch:** `phase-1`  
**Current baseline:** `f1eb5080ba213c7938f12ef215b36baa253bb521`  
**Updated:** 2026-12-15

## Product boundary: Office User App

> **Decision (2026-12-15):** This repository is the **Krishi Karobar Office User App** and remains the continuation of the existing Flutter project. It is not being replaced by a new office application. The Customer App and separate Central Admin App are planned as distinct clients of the Prasanna Krishi platform's centralized backend and shared business database. Those two applications and the shared-backend/API migration are **not implemented in this repository yet**. Office-facing roles and workflows remain in this app; enterprise-wide platform administration belongs to the separate Admin App. The existing Web Admin Login selector is an authentication entry point, not evidence that a separate Central Admin App exists. Firebase Realtime Database remains the current remote data layer; do not describe the future centralized backend as already delivered.

## 1. Report scope

This file supersedes the original feature-branch implementation snapshot. That snapshot described the initial adapter/delete work before the Stage 2–5 merges. The current `phase-1` baseline includes the later workspace isolation, projection, reliability, advanced sync, and application integration changes.

## 2. Current architecture

- Sembast-only local database; no Drift/SQLite.
- Workspace-scoped schema v3 keys built by `OfflineKeys`.
- `LocalRecordRepository` is the boundary for scoped local record operations and transactional record/queue changes.
- `DataCacheService` is the observable projection over snapshots and pending local records.
- `SyncEngine` processes the durable outbox through registered adapters and the Firebase remote gateway.
- `authUsers` is excluded from normal business-record sync.

## 3. Current adapter coverage

Customer, Activity, Expense, Activity Location, Expense Location, Payment, User, Vehicle, Service, and Expense Category adapters are registered. Entity path spellings must continue to canonicalize to the existing Firebase collection paths. Vehicle adapter payloads must not overwrite live driver/supervisor assignment fields.

## 4. Delete and financial integrity

- Tombstones and queued delete operations are processed by the sync engine.
- A never-synced local create can be removed locally without a remote delete.
- A record already present remotely must be deleted remotely and only then have its local tombstone/queue state completed.
- Conflicted records must not accidentally delete a different remote record sharing the same ID.
- Generic payment deletion is blocked to preserve payment allocation and settlement history. Do not relax this without an explicit reversal/adjustment business flow.
- Sync Records includes retry and conflict operations and a fallback path for certain orphan/not-queued records; destructive fallback behavior must be reviewed carefully and tested.

## 5. Stage 4 reliability additions

- Guarded queue claims and leases prevent concurrent workers from processing the same live entry.
- Stale `syncing` entries are recovered.
- Permanent, transient, and pause-run failures are classified separately.
- Retry/backoff and scheduled retry are used for eligible transient failures.
- Parent dependencies are ranked; failed/conflicted parents block dependent children without consuming retry attempts.
- Update/update, update/delete, delete/update, and ID-collision conflicts preserve local and remote versions.
- Engine stop/dispose handles in-flight work and prevents notifier writes after disposal.

## 6. Stage 5 advanced sync additions

- Stable `opId` is included in remote writes as `_lastOpId` and checked to recover lost acknowledgements without duplicate creates or false conflicts.
- `ThreeWayMerger` merges non-overlapping field changes across base/local/remote data.
- Overlapping changes require explicit Keep Local or Keep Server resolution.
- Sync Records supports Keep Local, Keep Server, Merge, and retry workflows with role/workspace checks.
- Cross-tab worker lease coordination is implemented; real-browser concurrency still requires validation.

## 7. Application-level integration since the original report

- Payment settlement path includes atomic local persistence of a payment and affected activity balances, retry-safe payment identity, and support for due activities beyond a small recent cache window.
- Activity Monitor pause/resume and field edits use `LocalRecordRepository.patchRecord` when the local record exists, while remote updates remain part of the integration.
- Cache/activity projection retains records that are today, have due balances, or are live.
- Offline activity state supports RUNNING, PAUSED, and STOPPED banners and live-presence timeout behavior.
- Trolly and Day Rent pricing are integrated into Monitor and Recent Activity calculations.
- Manual Activity form uses Monitor-compatible service filtering and GPS/map location pickers.

## 8. Verification

This report is updated from source history and merge commits. The 2026-12-15 documentation update did not execute Flutter analyze/tests/builds or live Firebase tests. Do not reuse the original report's NOT RUN result as the current code's test result, and do not claim current tests passed without running them on the exact current commit.

## 9. Required local verification

```bash
git switch phase-1
git pull
flutter pub get
dart format .
flutter analyze
flutter test
flutter build apk --flavor=dev
flutter build web
```

Also run manual online/offline, reconnect, payment, delete, conflict, cross-device Monitor, Web multi-tab, and production-flavor checks.
