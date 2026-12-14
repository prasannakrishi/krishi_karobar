# Krishi Karobar Design System

Status: foundation (Stage 2a). Forest Green identity combining modern SaaS
layout with agricultural character. Applies to the public website (Next.js)
and the User / Admin portals (Flutter Web). The Android app is unchanged.

> The approved UI/UX specification is not stored in the repository. This
> document records only the baseline stated in the project decisions
> (Forest Green, English/Nepali, desktop/tablet/mobile). Do not treat anything
> beyond that as approved design.

## 1. One source of truth

`design/tokens.json` defines colours, the Forest Green scale, typography,
spacing, radii, breakpoints and layout constants. Two files are generated from
it and committed:

| Output | Consumer |
|---|---|
| `lib/design/design_tokens.g.dart` (`DesignTokens`) | Flutter (portals, new widgets) |
| `website/src/styles/tokens.css` (Tailwind `@theme` + `:root`) | Next.js website |

```bash
node design/generate.mjs           # regenerate after editing tokens.json
node design/generate.mjs --check   # fails if a generated file is stale
node --test design/tokens.test.mjs # drift, contrast and Android-parity checks
```

Never edit the generated files by hand.

### Android parity

The colour tokens equal the existing `UColors` values and the breakpoints equal
`UResponsive`. `design/tokens.test.mjs` (and `test/design/design_tokens_test.dart`
for Flutter) fail if they drift. The existing `UColors`, `USizes` and
`UAppTheme` are **not** replaced; new portal code should read `DesignTokens`,
and old code migrates only when it is touched for another reason.

## 2. Colour

Primary is Forest Green `#2E7D32` (`forest-800`), with `#1B5E20` for pressed /
dark surfaces and `#E8F5E9` for tinted backgrounds. Secondary is a harvest gold
and accent a teal. Neutral text and surfaces use slightly green-tinted greys.

Rules:

- Text pairs listed in `contrastPairs` must reach WCAG AA (4.5:1); the test
  suite enforces it.
- `warning` (`#ED9B18`) fails AA on white. Use it for fills, icons and borders,
  never for text on white.
- **Status is never colour alone.** Every status uses a text label and an
  icon in addition to colour (for example "Synced", "Pending sync", "Failed").

## 3. Typography

Poppins (the font the Flutter app already uses), with Noto Sans Devanagari as
fallback so Nepali text always renders. Scale: display 48, h1 32, h2 28,
h3 24, h4 20, title 18, body 16, body-sm 14, caption 12. Nepali (Devanagari)
needs slightly more line height than Latin; the website applies a locale
adjustment in CSS.

## 4. Spacing, radius, layout

4-point spacing scale (xs 4 ... xxxl 64) which lines up with Tailwind's default
4px unit (`p-1` = xs, `p-2` = sm, `p-4` = md, `p-6` = lg, `p-8` = xl). Radii
sm 4, md 8, lg 12, xl 20, pill. Content max width 1200, sidebar 264,
header 64.

## 5. Breakpoints

| Name | Width | Flutter | Tailwind |
|---|---|---|---|
| mobile | < 600 | default | default |
| tablet | 600 - 1099 | `UResponsive.isTablet` | `tablet:` |
| desktop | >= 1100 | `UResponsive.isDesktop` | `desktop:` |

Tailwind's default breakpoints are removed in `tokens.css`, so there is one
definition of tablet and desktop across both stacks.

## 6. Components

Website (Stage 3, `website/src/components`): `Header`, `Footer`,
`LocaleSwitcher`, `Button`, `Card`, `Section`, `PageHero`, `FeatureGrid`,
`Faq`, `PlaceholderNotice`, `LegalPage`.

Flutter portals (Stage 4-5) reuse what exists before adding anything:
`UResponsive`, `UDataTable`, `UDialog`, `UEmptyState`, `ULoading`, `UButton`,
`UTextField`, `USearchBar`, `UFilterChip`. New portal widgets (sidebar,
portal header, status chip, confirmation dialog) are added only when no
existing widget fits, and read `DesignTokens`.

## 7. Accessibility baseline

- AA contrast for text (tested), visible focus ring on every interactive
  element, minimum 44px touch target on mobile.
- Everything reachable and operable by keyboard; skip-to-content link on the
  website; semantic landmarks (`header`, `nav`, `main`, `footer`).
- Form fields have visible labels, not placeholders alone.
- Language is declared (`lang="en"` / `lang="ne"`) and every page is available
  in both locales.

## 8. Localization

Copy never lives in components. Website: `website/messages/{en,ne}.json`
(next-intl). Flutter: `lib/l10n/app_{en,ne}.arb` (gen-l10n). A test requires
both locales to contain identical keys. Nepali copy is machine-assisted
drafting and **needs review by a native speaker** before launch.
