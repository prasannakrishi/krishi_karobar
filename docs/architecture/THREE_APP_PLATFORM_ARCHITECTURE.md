# Prasanna Krishi Platform — Three-App Architecture & Delivery Status

**Decision date:** 2026-12-15  
**Repository:** prasannakrishi/krishi_karobar  
**Reviewed baseline:** phase-1 @ f1eb5080ba213c7938f12ef215b36baa253bb521

## 1. Confirmed product direction

The existing Krishi Karobar Flutter project is the **Office User App**. Continue extending this repository; do not replace it with a newly scaffolded office application.

The wider Prasanna Krishi platform will have three separate client applications:

| Application | Primary users | Responsibility | Status |
|---|---|---|---|
| Krishi Karobar — Office User App | Office admin/manager, supervisor, operator and field staff | Internal operations, customers, vehicles, services, activities, expenses, payments, billing and reporting | Existing app; active development |
| Krishi Karobar — Customer App | Farmers and customers | Customer profile, service discovery/booking, orders, payments, notifications and future marketplace access | Planned; not implemented in this repository |
| PrasannaAgro — Central Admin App | Enterprise/platform administrators | Organization/branch governance, global user/role management, central configuration, approvals, consolidated reporting and platform oversight | Planned; not implemented in this repository |

**One platform, three apps, one shared business-data system.** The apps are separate user experiences, not three independent databases.

## 2. Shared platform target

Target architecture: centralized identity and authorization → shared trusted backend/business API → one centralized business database → three independently deployable clients.

Target shared domains include organizations/branches, users and roles, customers, vehicles, services, activities, pricing, orders/bookings, expenses, payments, approvals, notifications and audit history.

| Layer | Current Office User App | Platform target |
|---|---|---|
| Client | Flutter + GetX | Three separate client apps |
| Local data | Sembast; Web uses IndexedDB through sembast_web | Local-first storage where offline workflows require it |
| Remote identity | Firebase Authentication + business role checks | Shared identity and centralized role/organization authorization |
| Remote database | Firebase Realtime Database | Shared central business database behind controlled backend/API access |
| Business rules | Existing Flutter services/controllers plus RTDB rules | Trusted shared backend/business services |
| Sync | Sembast sync engine and Firebase RTDB gateway | Authenticated, scoped sync/API contract for all clients |

The centralized backend is a **target**, not a completed migration. Do not give clients unrestricted direct database access. Enforce authentication, role, organization/branch scope, validation and financial invariants at the trusted server boundary. Preserve Office App offline-first behavior during migration.

## 3. Implemented in the existing Office User App

This status is based on source/documentation review of the stated phase-1 baseline, not a fresh runtime test.

### Existing operational foundation
- Flutter + GetX application, authentication/session foundation, phone + OTP sign-in and role/permission checks.
- Web User Login/Admin Login request selector with backend role verification; selecting Admin Login does not grant a role and is not a separate Central Admin App.
- Organization-wide customer records and vehicle/service/user management.
- Activity creation and monitoring: start, pause, resume, stop/finalization and activity details.
- Manual Activity form uses vehicle-compatible service filtering consistent with Activity Monitor.
- Start/end location support through GPS and Google Maps/location selection where supported.
- Expenses, payments, allocations, billing/payment-slip views, discounts, paid/due balances and financial summaries.
- Standard time-based pricing.
- Trolly pricing: minimum amount + rate/km × distance; Haversine distance from coordinates and manual distance entry/override.
- Day Rent pricing: minimum amount + hourly rate × extra hours.
- Activity pricing snapshots and shared calculation helpers for Recent Activity.
- New-day recovery flow for existing active records.

### Offline/synchronization foundation
All five planned offline implementation stages are merged into phase-1:

| Stage | Scope | Status |
|---|---|---|
| 1 | Correctness and safety baseline | Implemented and merged |
| 2 | Workspace isolation, canonical keys and schema v3 migration | Implemented and merged |
| 3 | Repository boundary and cache projection | Implemented and merged |
| 4 | Queue reliability, leases, retries, dependencies and conflict lifecycle | Implemented and merged |
| 5 | Stable operation identity, remote idempotency and three-way merge | Implemented and merged |

Sembast is the only local business-record database; no Drift/SQLite migration is selected. Workspace identity is environment|ownerUserId; vehicle is a record-level scope/filter. Local records and queue changes are persisted transactionally. DataCacheService is the observable UI projection, not the authoritative local business database. Sync includes durable queue, adapters, dependency ordering, leases, retry/backoff, idempotency, tombstones and conflict handling. Adapters cover customers, activities, expenses, activity/expense locations, payments, users, vehicles, services and expense categories. Stage 5 includes stable operation IDs, remote _lastOpId verification and ThreeWayMerger.

**Implementation merged does not mean every screen and side effect is fully offline or production-verified.** Direct Firebase paths remain. Android/Web, multi-tab, cross-device, payment and lifecycle behavior still require end-to-end verification.

## 4. Remaining work and unverified areas

| Workstream | Current status | Remaining work |
|---|---|---|
| Office App core | Existing implementation | Regression and real-user workflow verification; defect closure |
| Offline coverage | Core stages 1–5 merged | Audit remaining direct Firebase business paths; migrate only when semantics are safe; Android/Web verification |
| Cross-device Monitor | Local patch integration exists | Verify pause/resume/stop, concurrent edits and live state across devices and Web tabs |
| Payments | Existing payment/settlement paths and local atomic repository work | Test allocations, old dues, duplicate retry, cancellation, reversal and remote reconciliation |
| Operator employee management | User/role foundation exists; full operator-specific module not established by this audit | Operator profile, employee code, supervisor/branch/machine assignments and lifecycle |
| Attendance/working hours | Proposed in Operator Operations Architecture; not confirmed implemented | Separate attendance from machine time; event-based verified working-hour calculation |
| Daily bonus | Proposed; not confirmed implemented | Versioned rules, eligibility, estimates, approval and ledger posting |
| Operator financial ledger | Existing payments/expenses do not prove the proposed complete ledger | Earnings, collections, company dues, advances, allocations, reversals and audit trail |
| Shared backend/API | Not implemented as a shared API for three clients | Domain contracts, server validation, identity mapping, authorization, migration and observability |
| Customer App | Not implemented in this repository | Customer onboarding, profiles, booking/order flows, payments and notifications |
| Central Admin App | Not implemented in this repository | Enterprise governance, global roles, configuration, approvals and consolidated reports |
| Cross-app data | Target only | Shared IDs/contracts, ownership, real-time updates, migration and security tests |
| KK-VAM / IoT | Separate future workstream | Device identity, telemetry ingestion, activity linkage, connectivity and device security |

The Operator Operations Architecture supplied on 2026-12-15 is a **design proposal** for assignments, attendance, event-based working hours, hours-based bonus and a financial ledger. Do not count these as completed because schemas and UI have been described.

## 5. Recommended delivery roadmap

### Stage A — Stabilize the Office User App
1. Use phase-1 as the integration baseline.
2. Run formatting, analyzer, tests, Android dev build and Web build on the exact head.
3. Verify activity, Trolly/Day Rent, manual Activity form, GPS fallback, payment and billing.
4. Complete offline/reconnect, sync conflict, deletion and multi-user regression tests.
5. Maintain a verified feature/gap matrix with exact commit and test evidence.

**Exit:** Office workflows are stable and offline capabilities are accurately verified.

### Stage B — Complete Office workforce operations
1. Audit existing user model and permissions.
2. Implement operator profiles and effective-dated supervisor/branch/machine assignments.
3. Implement attendance separately from activity/machine working time.
4. Implement event-based working-hours calculation.
5. Implement versioned bonus rules, estimates and approval.
6. Implement operator earnings/collection/due ledger with immutable posted transactions and reversal/adjustment flows.
7. Add role-based tests for every workflow.

### Stage C — Design and deliver the shared backend
Define canonical entities, IDs, ownership and organization/branch scope; authentication and API contracts; trusted business validation; offline sync/idempotency/conflict protocol; safe migration from current Firebase RTDB paths; audit, backup, monitoring and environment separation.

### Stage D — Build the Customer App
Implement onboarding, profile, service discovery, booking/request creation, order status, payment and notifications against the shared backend. Customer requests must appear in the Office App through shared entities and authorization.

### Stage E — Build the Central Admin App
Implement enterprise organizations/branches, global user/role governance, service/pricing configuration, approval policies, consolidated reports, audit and platform settings. Keep office-level operational administration distinct from platform-wide administration.

### Stage F — Integrations and scale
Add marketplace/bidding and quality/rate verification after operating rules are finalized. Integrate KK-VAM/IoT through a secured telemetry/device-management service.

## 6. Engineering and release controls

- Keep phase-1 behavior stable; prefer small, file-by-file changes.
- Preserve record id versus display uId semantics and existing UID generation.
- Customer ownership remains organization-wide; vehicle assignment belongs to Activity.
- Do not route authentication secrets through ordinary business-record sync adapters.
- Firebase RTDB rules remain authoritative until a reviewed backend migration replaces them.
- Do not generically delete posted financial transactions; use reversal/adjustment semantics.
- Never discard pending, failed, blocked, tombstoned or conflicted workspace data.
- Record exact branch, commit, commands, device/browser and results for every verification claim.

## 7. Verification boundary

Baseline reviewed: phase-1 @ f1eb5080ba213c7938f12ef215b36baa253bb521 (2026-12-15). This documentation update did not run Flutter, Firebase, Android-device or browser tests. No feature should be marked runtime-verified without fresh evidence from the exact commit.

Run in the configured development environment: flutter pub get, dart format ., flutter analyze, flutter test, flutter build apk --flavor=dev and flutter build web. Then manually verify online/offline/reconnect, Android restart, Web reload/multi-tab, cross-device activity updates, payments, conflicts, role denial and production flavor configuration.

## 8. Related documents

- [Office User App README](../../README.md)
- [Offline Sync Implementation Status](../../OFFLINE_SYNC_IMPLEMENTATION_STATUS.md)
- [Offline Architecture Audit](OFFLINE_ARCHITECTURE_AUDIT.md)
- [Offline Migration Plan](OFFLINE_MIGRATION_PLAN.md)
- [Offline Model Coverage Matrix](OFFLINE_MODEL_COVERAGE_MATRIX.md)
- [Offline Refactoring Blueprint](OFFLINE_REFACTORING_BLUEPRINT.md)
- [Record Sync Inventory](RECORD_SYNC_INVENTORY.md)
- [Record Sync Implementation Report](RECORD_SYNC_IMPLEMENTATION_REPORT.md)
- [Stage 5 Advanced Sync](STAGE_5_ADVANCED_SYNC.md)
