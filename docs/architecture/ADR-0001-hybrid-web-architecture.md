# ADR-0001: Hybrid web architecture and platform authorization

- Status: **Accepted** (project decisions of 2026-12-14)
- Scope: public website, User Portal, Enterprise Admin Portal, admin backend
- Not in scope: any deployment, hosting purchase or production data change

## Context

Krishi Karobar is an offline-first Flutter application (Android + Web) on
Firebase Auth (phone OTP) and Firebase Realtime Database (RTDB). We now need:

1. a public, bilingual, search-engine-friendly website;
2. a desktop-grade User Portal for existing business operations;
3. a separate Enterprise Admin Portal with centralized monitoring and
   controlled database management.

Flutter Web renders to a canvas, so its pages are poorly indexed by search
engines, which matters for the public website but not for authenticated
portals. The existing app has business roles (`super_admin`, `admin`, ...)
enforced by RTDB rules via `authUsers/{uid}/roles`. Those are **business**
roles inside one organization and are not suitable for platform operations.

## Decision

| Component | Technology | Host (planned) |
|---|---|---|
| Public website | Next.js (`website/`) | `krishikarobar.com` |
| User Portal | Existing Flutter Web | `app.krishikarobar.com` |
| Enterprise Admin Portal | Flutter Web, separate entry point | `admin.krishikarobar.com` |
| Admin backend | Firebase Cloud Functions (`functions/`) | `api.krishikarobar.com` if needed |
| Authentication | Existing Firebase phone auth (unchanged) | n/a |
| Business data | Existing RTDB (unchanged, not migrated) | n/a |
| Localization | next-intl (website) + Flutter gen-l10n | n/a |

Shared visual identity comes from one token file (`design/tokens.json`), see
`docs/design/DESIGN_SYSTEM.md`.

### Platform authorization

- Platform-level authorization uses **Firebase Auth custom claims**, in a
  single namespaced claim `platform` that is independent of every business
  role.
- Initial platform roles: `platform_super_admin`, `platform_admin`,
  `database_manager`, `auditor`, `support_operator`, `developer`.
- The business `admin` / `super_admin` roles are **never** treated as platform
  authorization, anywhere.
- Only a trusted server-side provisioning process assigns or revokes platform
  claims. There is no public endpoint for it, and a client can never modify
  its own claims.
- Every privileged operation is verified server-side (ID token + claims +
  resource/action/scope permission) on every request. Frontend route guards
  are a usability feature only.
- Privileged operations are recorded in an append-only, tamper-evident audit
  log.

Details: `ADMIN_BACKEND_SECURITY_DESIGN.md`.

## Consequences

Good:

- Public pages are indexable, fast and cheap to host statically.
- Authenticated portals reuse the existing Flutter controllers, models,
  `Authz`, offline storage and Firebase integration.
- Platform operations cannot be reached by promoting a business user.

Costs and risks:

- Two new deployables (website, functions) and a second toolchain (Node)
  next to Flutter.
- Custom claims propagate through ID tokens (up to ~1 hour); sensitive
  operations therefore re-check revocation and require a recent sign-in.
- Visual consistency across Next.js and Flutter relies on the generated token
  files and review discipline.
- The Flutter SDK is not available in the authoring environment, so Flutter
  parts are verified locally by the maintainer (`docs/design/FLUTTER_VERIFICATION.md`).

## Alternatives rejected

- **Flutter Web for the public site:** weak SEO, heavy first load.
- **Reuse business `admin` role for platform admin:** conflates tenant and
  platform authority; one promoted tenant user would gain platform power.
- **Direct privileged RTDB access from the admin client:** puts unrestricted
  access, and the only line of defence, in client code.
- **Migrating business data or auth:** unnecessary risk; explicitly excluded.

## Constraints in force

Emulator Suite only (no production, no development-project writes, no
deployment, no real credentials in Git); `main` and `phase-1` untouched;
Database Explorer write operations are not implemented until the authorization
and audit design has been reviewed and verified.
