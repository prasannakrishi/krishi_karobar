# Portal UI refinement: follow-up plan (not started)

Status: **plan only.** Per the owner, nothing here is implemented until the
local Flutter verification results for Stage 4-5 are available. Fixes for any
analyzer, test or build errors come first and only for errors actually reported.

## Goals

1. Remove duplicate app bars in the User Portal.
2. One consistent header and sidebar behavior in both portals.
3. Solid desktop / tablet / mobile layouts.
4. Consistent localization and typography.
5. Clear separation between the User Portal and the Admin Portal.

## Findings from the Stage 4-5 foundation

- Reused screens (`HomeScreen`, `ActivityScreen`, `SettingsScreen`, ...) wrap
  themselves in `UAppScaffold` with their own `AppBar` (`UAppBar`) and a
  gradient background, so inside `PortalShell` the page shows two title bars.
- The mobile app navigates with `Get.to` / `Get.offAll`; inside a portal the
  shell, not the Navigator, should own the current section.
- `PortalShell` selection is local state, so the browser URL does not change
  and deep links / refresh return to the first section.
- Several strings in reused screens are still hard-coded English.
- Header actions (language, logout) are duplicated by hand in each portal.

## Proposed work, in order

**A. Embedded mode for reused screens (fixes the duplicate bars).**
Add an inherited `PortalScope` (or `embedded` flag) that `UAppScaffold` and
`UAppBar` read: when present, `UAppBar` renders no bar (the shell header
already shows the title) and `UAppScaffold` skips the page background. Mobile
behavior is unchanged because the scope exists only under `PortalShell`.
Screens keep their own actions via a small `PortalActions` slot the shell
shows in its header. No business logic or controller changes.

**B. One header and sidebar contract.**
Extract a shared `PortalHeader` (title, breadcrumb slot, actions, language
menu, account menu) used by both portals; the sidebar keeps the three
breakpoints already built. Add keyboard navigation and focus order, visible
focus rings, and a skip-to-content target.

**C. URL-driven navigation (web).**
Give each destination a path (`/app/customers`, `/admin/audit-logs`) with
`Router`/GetX pages so refresh, back/forward and links work. Separate
route trees and guards per portal: User Portal keeps `SessionGate`; Admin
Portal keeps `AdminGate` and its guard is re-evaluated on every navigation.

**D. Responsive pass.**
Content max-width and gutters from tokens, tables become cards on mobile,
dialogs become full-screen sheets under 600 px, touch targets at least 44 px.
Verify at 360, 600, 1100 and 1440 px.

**E. Localization and typography pass.**
Migrate remaining hard-coded strings on portal-reachable screens to ARB keys,
check Nepali text for overflow with Noto Sans Devanagari (taller line height),
and align type scale and spacing with `design/tokens.json` so Flutter and the
website match.

**F. Portal separation.**
Distinct visual cues (Admin header accent and an environment badge), no shared
navigation state, no imports from `portal/user` into `portal/admin` and the
reverse (enforced by a small import-boundary test), separate build targets and
documented deployment paths (`app.` and `admin.` domains).

## Acceptance checks (to run locally)

- `flutter analyze` and `flutter test` clean; Android smoke run unchanged.
- No screen shows two title bars at 360, 800 or 1440 px.
- Refresh on any portal URL restores the same section; Admin deep link while
  signed out lands on sign-in and then on the requested section.
- Nepali and English render with the intended fonts on all sections.

## Risks

Touching `UAppScaffold` / `UAppBar` affects the Android app; step A must be a
no-op outside `PortalShell` and needs an Android regression run. URL routing
changes how the portal starts and needs the web server's rewrite rule
documented before any hosting decision.
