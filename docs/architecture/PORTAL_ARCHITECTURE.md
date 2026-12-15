# Flutter Web portals: architecture (Stage 4-5)

Three separate Flutter entry points share one codebase. `lib/main.dart` (the
Android/mobile app) is **unchanged**.

| Entry point | Purpose | Backend it talks to |
|---|---|---|
| `lib/main.dart` | Android/mobile app (as before) | existing dev/prod Firebase, RTDB, Sembast |
| `lib/main_user_portal.dart` | Web User Portal | same as mobile: existing auth, RTDB, Sembast, controllers |
| `lib/main_admin_portal.dart` | Web Enterprise Admin Portal | Firebase **Auth emulator** by default; no RTDB, no Sembast, no business services |

```
flutter run -d chrome -t lib/main_user_portal.dart
flutter run -d chrome -t lib/main_admin_portal.dart      # needs the Auth emulator (see below)
```

## Shared shell (`lib/portal/shared/`)

- `PortalDestination` (pure data: id, icon, label, optional builder, optional
  guard) with `visibleDestinations` / `resolveDestinationId` (unit tested).
- `PortalShell`: desktop >= 1100 labelled sidebar; tablet 600-1099 icon rail;
  mobile < 600 drawer. Breakpoints come from `UResponsive`, which mirrors
  `design/tokens.json`. A destination with no builder renders an honest
  "Planned" page (no sample data).

## User Portal (`lib/portal/user/`)

Sidebar sections and what each reuses (no business screen was re-implemented):

| Section | Screen reused | Visible when |
|---|---|---|
| Dashboard | `HomeScreen` | always |
| Activities | `ActivityScreen` | `activity.view` |
| Live monitor | `MonitorScreen` | `activity.view` |
| Activity Queue | planned (no screen exists) | always |
| Customers | `CustomerManagementScreen` | `customer.view` |
| Vehicles | `VehicleManagementScreen` | `vehicle.view` |
| Services | `ServiceManagementScreen` | `service.view` |
| Payments | `PaymentHistoryScreen` | always |
| Bills | planned | always |
| Expenses | planned | `expense.view` |
| Reports | planned | always |
| Sync Center | `SyncRecordsScreen` | always |
| Profile | `ProfileScreen` | always |
| Settings | `SettingsScreen` | always |

Authentication, session and authorization are the existing ones:
`SessionGate` (now accepts an optional `signedInBuilder`), `LoginController`
(new static `homeBuilder`, defaulting to `MainScreen`), `SessionService`,
`Authz`. Each reused screen still checks its own permission; hiding a
sidebar entry is never the only protection. Activity Details is reached from
inside Activities, as on mobile.

Known visual limitation: reused screens bring their own app bars and
backgrounds, so the portal shows a second title bar until they are adapted.

## Admin Portal (`lib/portal/admin/`)

```
AdminGate
  signed out          -> AdminSignInScreen (phone + OTP, web only)
  signed in, no claim -> AdminAccessDeniedScreen (sign-out button)
  signed in, claim    -> AdminPortalShell (own sidebar)
```

- Authorization is the namespaced `platform` custom claim only
  (`PlatformAccess.fromClaims`, fail closed). The business `admin` /
  `super_admin` roles, `UserRoles`, `Authz` and the business profile are
  never read; a parity test asserts the file contains none of them.
- Access is re-resolved on every sign-in with a forced ID-token refresh.
- If `--dart-define=ADMIN_API_BASE_URL=...` is set, the portal also calls the
  Cloud Function `platformWhoAmI`; the server's verified answer overrides the
  client claim (including granting less). Without it the portal uses the
  client claim check only; that is a UI gate, and every real operation is
  authorized by Cloud Functions regardless.
- Sidebar entries (12) show only if the role may **read** that resource
  (`kPlatformReadableResources`, kept in step with the server matrix by
  `functions/src/clientParity.test.ts`). Only the dashboard and a Database
  Explorer notice have screens. **No Database Explorer reads or writes exist.**
- Emulator-only by default: `USE_FIREBASE_EMULATOR` defaults to true. Turning
  it off additionally requires `ADMIN_ALLOW_REAL_FIREBASE=true`, otherwise the
  app refuses to start.
- Platform roles can only be granted by the emulator-only script
  `functions/scripts/provision-platform-claims.ts`. There is no endpoint and
  no UI for it.

### Admin Portal against the emulators (documentation only; not run here)

```
cd functions && npm run build
firebase emulators:start --project demo-krishi-karobar      # auth 9099, functions 5001
# create a user in the Auth emulator UI (http://127.0.0.1:4000), then:
FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099 GCLOUD_PROJECT=demo-krishi-karobar \
  npm run provision:emulator -- <uid> auditor
flutter run -d chrome -t lib/main_admin_portal.dart \
  --dart-define=ADMIN_API_BASE_URL=http://127.0.0.1:5001/demo-krishi-karobar/asia-south1
```

Note: `DefaultFirebaseOptions.currentPlatform` still names the real dev
project, but with the Auth emulator enabled no request reaches it. Use
`firebase emulators:start` only with `--project demo-krishi-karobar`.

## Fonts

Poppins (Latin) and Noto Sans Devanagari (Nepali) are bundled in
`assets/fonts` and declared in `pubspec.yaml`. Poppins itself contains
Devanagari glyphs, so for the Nepali locale the theme puts Noto first and
Poppins second; English stays Poppins first. The website uses Poppins for
Latin and self-hosted Noto Sans Devanagari for Devanagari.
