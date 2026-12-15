# Offline Sync Implementation Status

**Repository:** `prasannakrishi/krishi_karobar`  
**Branch reviewed:** `phase-1`  
**Reviewed commit:** `f1eb5080ba213c7938f12ef215b36baa253bb521`  
**Review date:** 2026-12-15  
**Architecture:** Sembast-only, schema v3

## Product boundary: Office User App

> **Decision (2026-12-15):** This repository is the **Krishi Karobar Office User App** and remains the continuation of the existing Flutter project. It is not being replaced by a new office application. The Customer App and separate Central Admin App are planned as distinct clients of the Prasanna Krishi platform's centralized backend and shared business database. Those two applications and the shared-backend/API migration are **not implemented in this repository yet**. Office-facing roles and workflows remain in this app; enterprise-wide platform administration belongs to the separate Admin App. The existing Web Admin Login selector is an authentication entry point, not evidence that a separate Central Admin App exists. Firebase Realtime Database remains the current remote data layer; do not describe the future centralized backend as already delivered.

## 1. Overall status

The five planned offline architecture stages (correctness baseline, workspace isolation, cache projection, sync reliability, and advanced sync/conflict handling) have been merged into `phase-1`. This means the **core offline/synchronization foundation is implemented**; it does not mean every feature has been proven fully offline or production-ready.

This document is a source/commit review. No Flutter command, device test, Web browser test, or live Firebase integration test was executed as part of this documentation update. Do not infer a passing build or test result from the presence of test files or merge commits.

## 2. Architecture decisions

- **Local database:** Sembast. No Drift/SQLite migration is planned.
- **Database naming:** `kk_offline_<environment>.db` on file-backed platforms; Web uses IndexedDB through `sembast_web`.
- **Workspace scope:** `environment|ownerUserId`. Auth UID remains separate for remote authorization. Vehicle is a record-level access/filter dimension, not part of workspace identity.
- **Schema:** v3 workspace-scoped keys. Key construction/parsing is centralized in `OfflineKeys`.
- **Authority:** Sembast owns local operational records; `DataCacheService` projects data into observable UI maps. Firebase RTDB remains the remote source and security boundary.
- **Write path:** local repository transaction first, durable queue entry alongside the record, then asynchronous remote synchronization.
- **Do not clear dirty workspaces:** pending, failed, blocked, syncing, tombstoned, or conflicted data must be preserved according to workspace lifecycle rules.

## 3. Implemented capabilities in phase-1

### Local storage and isolation
- Workspace-scoped operational records, sync queue, conflict records, reference snapshots, local sequences, and local deletion markers.
- Atomic v2-to-v3 key migration with validation, verification, quarantine of ambiguous rows, downgrade refusal, and pre-upgrade file backup where supported.
- Workspace/owner/environment checks and role/vehicle access guards.
- Sembast Web persistence through IndexedDB.

### Cache projection
- `DataCacheService` loads reference snapshots and overlays pending local records/tombstones.
- Pending local changes take precedence over reference snapshots; tombstones suppress stale remote/cache copies.
- Remote events are processed in order and guarded against stale session generations.
- Cache cleanup covers all observable collections, including expenses and expense categories.
- `refreshLocalProjection()` rebuilds the local projection without requiring a network read.

### Sync engine (Stages 4–5)
- Serialized processing with guarded claims/leases and stale-claim recovery.
- Transient/permanent/pause-run error classification, bounded retry/backoff, and scheduled retry while connectivity remains available.
- Parent dependency ordering and blocked-child handling.
- Stable operation IDs and remote `_lastOpId` verification for idempotent acknowledgement recovery.
- Tombstone-based deletion flow and retention until remote completion.
- Conflict types include update/update, update/delete, delete/update, and record-ID collision cases.
- `ThreeWayMerger` performs field-level merging for non-overlapping changes; overlapping edits require explicit resolution.
- Conflict resolution supports Keep Local, Keep Server, and Merge with workspace/role checks.
- Engine shutdown/disposal guards prevent notifier writes after disposal and recover interrupted work.
- Cross-tab coordination uses Sembast transaction/lease mechanisms; real-browser multi-tab behavior still needs verification.

### Registered business adapters
The standard adapter registry includes customers, activities, expenses, activity locations, expense locations, payments, users, vehicles, services, and expense categories. The `authUsers` authentication mapping is not a normal business-record adapter.

### Application integrations and recent updates
- Activity, expense, customer, location, and payment workflows include local persistence/projection paths; payment settlement integrity includes atomic local payment + activity balance changes in the implemented offline repository path.
- Activity Monitor pause/resume and field edits are routed through local repository patches for cross-device synchronization when the local activity record is present.
- Sync Records supports retry, conflict actions, and fallback cleanup for certain orphan/not-queued rows.
- Running/PAUSED/STOPPED activity state is represented in persistent status banners; the offline live-presence handoff uses a two-minute timeout.
- Activity scope for cache projection includes today, due, or live records; do not assume all historical records are cached.
- Customer data is organization-wide; vehicle assignment belongs to Activity.
- Expense UID allocation is handled by the dedicated offline sequence service; existing Activity UID generation is preserved.

## 4. Application features documented alongside offline work

- Trolly pricing: minimum amount + rate per km × distance; distance can be calculated from start/end coordinates using Haversine distance or entered manually.
- Day Rent pricing: minimum amount + rate per hour × extra hours.
- Standard services retain their existing time-based pricing path.
- Pricing type, minimum amount, and applicable quantity inputs are persisted as an Activity pricing snapshot. Recent Activity recalculation uses shared pricing helpers.
- Manual Activity creation now uses Monitor-like vehicle-compatible service filtering and includes GPS/Google Maps start/end location selection.
- Web login has User Login/Admin Login selection while preserving phone + OTP. Admin Login rechecks both the business profile role/permission and backend role mapping before session creation; selection alone never grants access.
- New-day handling provides a recovery path for existing running activities instead of repeatedly showing a warning without a way to resolve it.

## 5. Remaining limitations / verification work

1. **Full offline coverage:** audit all feature screens and side effects; some direct Firebase reads/writes remain outside the repository/sync engine.
2. **Cross-device Monitor behavior:** verify pause/resume/stop and live state from two real devices and two Web tabs, including simultaneous edits.
3. **Payment correctness:** test multiple allocations, old outstanding dues, cancellation/tombstone filtering, duplicate retry, rollback, and remote reconciliation.
4. **Delete semantics:** test synced and never-synced records, parent/child deletion, conflict cleanup, and the force-purge fallback. Payment deletion must remain blocked unless a deliberate reversal workflow exists.
5. **Reference data:** verify seeding/refresh for users, vehicles, services, expense categories, and customer records across login and workspace changes.
6. **Multi-tab and lifecycle:** verify claim races, tab closure, app force-stop, background/resume, reconnect, and logout during an in-flight request.
7. **Security:** verify role checks against RTDB rules, including Admin Login mismatch/denial cases and reauthentication for destructive sync-record actions.
8. **Android/Web parity:** verify Sembast file persistence and IndexedDB persistence across reload/restart.
9. **Pricing and locations:** test standard, Trolly, Day Rent, GPS-denied/manual-distance, missing coordinates, and Recent Activity recalculation.
10. **Release configuration:** explicitly select dev/prod flavors; production is configured as the default environment in the latest configuration commit.

## 6. Verification record

This documentation change reviewed GitHub source and commit history through `f1eb508`. It did **not** run:

```bash
dart format .
flutter analyze
flutter test
flutter build apk --flavor=dev
flutter build web
```

Run these in the configured Windows/Flutter development environment and record actual output. Add device/browser integration results separately. A previous commit's test result must not be presented as verification of the latest commit.

## 7. Next recommended work

1. Run formatting, analyzer, and the full test suite on the exact current `phase-1` head.
2. Execute Android and Web offline/online, multi-user, cross-device, payment, and pricing scenarios.
3. Fix any verified defects without broad auth/routing/storage rewrites.
4. Update this file with the exact tested commit and actual results after verification.
