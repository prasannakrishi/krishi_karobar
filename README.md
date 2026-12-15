# Krishi Karobar

Krishi Karobar is a Flutter application for managing agricultural-service operations for Prasanna Aadhunik Krishi Kendra. It brings vehicle and service management, activity monitoring, customer records, expenses, payments, billing, and financial summaries into one application.

**Documentation baseline:** reviewed against `phase-1` commit `f1eb5080ba213c7938f12ef215b36baa253bb521` (2026-12-15). The repository default branch `main` may lag behind `phase-1`; use `phase-1` as the current integration baseline unless the project owner changes that policy.

## Product direction: three applications, one platform

The current Krishi Karobar Flutter project is the **Office User App**. Continue extending this codebase for office staff, supervisors, and field operators; do not replace it with a newly scaffolded app.

The wider Prasanna Krishi platform is planned as three separate client applications:

| Application | Intended users and responsibility | Delivery status |
|---|---|---|
| **Krishi Karobar — Office User App** | Office admin/manager, supervisor, operator and field operations; customers, vehicles, services, activities, expenses, payments and operational reporting | Existing repository; active development |
| **Krishi Karobar — Customer App** | Farmers and customers; profile, service discovery/booking, orders, payments and future marketplace workflows | Planned; not implemented here |
| **PrasannaAgro — Central Admin App** | Enterprise/platform administration, organization/branch governance, global configuration, approvals and consolidated reporting | Planned; not implemented here |

All three clients are intended to use one centralized identity, backend/business-rule layer and shared business database, with role- and organization-scoped access. The current repository still uses Firebase Authentication and Firebase Realtime Database; the future shared backend/API architecture has not yet been migrated or delivered. See [Three-App Platform Architecture](docs/architecture/THREE_APP_PLATFORM_ARCHITECTURE.md) for the implementation boundary, progress assessment and remaining roadmap.

## Current feature areas

### Operations
- Vehicle, service, driver, supervisor, and customer management.
- Activity Monitor with start, pause, resume, stop, reset/finalization, live status, and activity details.
- Manual activity creation with vehicle-compatible service filtering matching the Monitor's service list.
- Start/end location capture, GPS location retrieval, Google Maps location pickers, and map launching where supported.
- Recent Activity, customer search/autocomplete, expense records, and activity-location records.
- New-day recovery flow: when active records exist, users can review running activities and choose to continue or reject/stop the old activity rather than being trapped in a repeated warning dialog.

### Pricing and finance
- Standard time-based service pricing remains supported.
- Trolly pricing: minimum amount plus rate per kilometre; distance is calculated from start/end coordinates using Haversine distance where available, with a manual distance override supported by the pricing workflow.
- Day Rent pricing: minimum amount plus hourly rate multiplied by extra hours.
- Pricing type and calculation inputs are stored with the activity as a pricing snapshot; Recent Activity recalculation uses the shared `ServicePricing` calculation helpers.
- Discounts, paid/due balances, payment allocations, payment history, bill/payment-slip views, expenses, and Bikram Sambat reporting.

### Access and security
- Centralized role/permission checks through `AuthorizationService` / `Authz`.
- User and vehicle record-scope checks.
- Phone + OTP authentication. On Web, the login screen offers User Login and Admin Login selection; Admin Login is only a request and is verified against both the business user profile and the `authUsers/{uid}/roles` record before a session is created. It never grants a role. Android login UI remains unchanged.
- Firebase Realtime Database rules remain the authoritative server-side security boundary. Client-side checks do not replace RTDB rules.

## Technology stack

| Area | Technology |
|---|---|
| UI and application | Flutter, Dart |
| State management and navigation | GetX |
| Remote authentication and data | Firebase Authentication, Firebase Realtime Database |
| Local offline database | Sembast (`sembast`, `sembast_web`) |
| Web local persistence | IndexedDB through `sembast_web` |
| Connectivity | `connectivity_plus` |
| Local preferences/session support | GetStorage, SharedPreferences |
| Identifiers | UUID and existing application sequence services |
| Location | GPS/geolocator and Google Maps launching/pickers |
| Date handling | Nepali Utils, Nepali Date Picker, Intl |

## Offline and synchronization architecture

The project retains **Sembast only** for local business-record persistence. Drift/SQLite is not part of the selected architecture.

- Database file: `kk_offline_<environment>.db` on supported file-backed platforms; Web uses IndexedDB through `sembast_web`.
- Workspace identity: `environment|ownerUserId`. Firebase Auth UID is retained separately for remote authorization. Vehicle is a record attribute/access filter, not a workspace dimension.
- Schema v3 uses workspace-scoped composite keys generated and parsed by `OfflineKeys`.
- Sembast stores include workspace metadata, operational records, sync queue, conflicts, reference snapshots, local sequences, and local deletion markers.
- Business-record writes use `OfflineStorage` / `LocalRecordRepository`; the repository persists local record changes and queue state transactionally. `DataCacheService` is the in-memory GetX/Rx projection, not the authoritative business database.
- The serialized sync engine handles dependencies, claims/leases, retry/backoff, error classification, idempotency, tombstones, remote verification, and conflict retention/resolution.
- Stage 5 adds stable operation identity and remote `_lastOpId` verification, plus field-level three-way merge through `ThreeWayMerger` for non-overlapping changes.
- The standard adapter set covers customers, activities, expenses, activity/expense locations, payments, users, vehicles, services, and expense categories. `authUsers` credentials/mappings are not ordinary business-record sync entities.
- Cross-device Activity Monitor updates (including pause/resume and field patches) are routed through the local repository when a corresponding local record exists, alongside the existing remote update path.

**Important limitation:** This is a substantially integrated local-first architecture, not proof that every application screen and every side effect is fully offline. Some workflows still use direct Firebase calls, and reference-data freshness, payment workflows, delete semantics, and cross-platform lifecycle behavior must continue to be verified end-to-end. Do not advertise complete offline support without a current Android and Web test pass.

See the architecture documents under [docs/architecture](docs/architecture/) and [Offline Sync Implementation Status](OFFLINE_SYNC_IMPLEMENTATION_STATUS.md).

## Project structure

```text
lib/
├── common/       # Shared UI components
├── features/     # Authentication, activity, dashboard, payment, expense, settings
├── models/       # Business and user models
├── offline/
│   ├── core/     # Workspace scope, access policy, schema, database factories, keys
│   ├── data/     # Local records, queue, conflicts, reference snapshots
│   ├── sync/     # Sync engine, gateway, adapters, merger, error classification
│   └── uid/      # Offline sequence allocation and reconciliation
├── services/     # Firebase, cache, session, authorization, sequence, location
├── utils/        # Constants, helpers, themes, validation
└── widgets/      # Reusable application widgets
```

## Environments and local development

The Android project has separate `dev` and `prod` configurations. A December 14, 2026 configuration change makes production the default environment in the application/environment configuration. **Select the intended flavor explicitly** when developing or testing; do not assume an unqualified run uses the development Firebase project.

```bash
git clone https://github.com/prasannakrishi/krishi_karobar.git
cd krishi_karobar
git switch phase-1
flutter pub get
flutter run --flavor=dev
```

Use the matching Firebase configuration for the selected flavor. Before submitting changes, run:

```bash
dart format .
flutter analyze
flutter test
```

For changes affecting offline persistence, authentication, pricing, or location, also build and manually verify Android and Web. Record the exact commit and commands/results in the relevant implementation report.

## Documentation index

- [Three-App Platform Architecture](docs/architecture/THREE_APP_PLATFORM_ARCHITECTURE.md) — Office User App boundary, three-app target, progress and remaining roadmap.
- [Offline Sync Implementation Status](OFFLINE_SYNC_IMPLEMENTATION_STATUS.md) — current implementation, remaining gaps, and verification policy.
- [Offline Architecture Audit](docs/architecture/OFFLINE_ARCHITECTURE_AUDIT.md)
- [Offline Migration Plan](docs/architecture/OFFLINE_MIGRATION_PLAN.md)
- [Offline Model Coverage Matrix](docs/architecture/OFFLINE_MODEL_COVERAGE_MATRIX.md)
- [Offline Refactoring Blueprint](docs/architecture/OFFLINE_REFACTORING_BLUEPRINT.md)
- [Schema v3 Migration](docs/architecture/OFFLINE_SCHEMA_V3_MIGRATION.md)
- [Record Sync Inventory](docs/architecture/RECORD_SYNC_INVENTORY.md)
- [Record Sync Implementation Report](docs/architecture/RECORD_SYNC_IMPLEMENTATION_REPORT.md)
- [Stage 4 audit, plan, test matrix, and final report](docs/architecture/)
- [Stage 5 Advanced Sync](docs/architecture/STAGE_5_ADVANCED_SYNC.md)
- [Firebase Realtime Database rules](firebase_rtdb.rules.json)

## License

This application is maintained for Prasanna Aadhunik Krishi Kendra. It is not intended for public package distribution.
