# Krishi Karobar public website

Next.js (App Router) + TypeScript + Tailwind CSS v4 + next-intl.
English at `/`, Nepali under `/ne`. Static generation for all 24 pages
(12 routes x 2 languages).

The User Portal and Admin Portal are **not** part of this app; they are
Flutter Web (`app.` and `admin.` subdomains). "Login" links to the User Portal
URL in `NEXT_PUBLIC_APP_URL`.

## Run

```bash
cd website
cp .env.example .env.local        # local URLs only; no secrets live here
npm install
npm run dev                       # http://localhost:3000
```

## Verify

```bash
npm run verify    # tokens check + lint + typecheck + tests + production build
npm start &       # then, with the server running:
npm run smoke     # HTTP-level checks of every page, locale routing, 404, sitemap
```

## Structure

| Path | Purpose |
|---|---|
| `messages/{en,ne}.json` | **All copy.** Components contain no user-facing text. |
| `src/config/site.ts` | Route, feature, FAQ and legal-section manifests. |
| `src/app/[locale]/*` | One folder per approved route. |
| `src/components/*` | Header, Footer, Button, Card, Section, PageHero, FeatureGrid, Faq, StatusBadge, PlaceholderNotice, LegalPage, LocaleSwitcher, MobileMenu. |
| `src/styles/tokens.css` | **Generated** from `../design/tokens.json`. Do not edit. |
| `src/proxy.ts` | Locale negotiation (Next.js 16 "proxy", formerly middleware). |

## Content rules

- No invented company data. Unknown facts (name, address, phone, email,
  registration, support hours, download link) render as a visible
  `[To be provided]` placeholder with a "Placeholder" notice.
- Legal pages contain headings only; their body is a placeholder and each page
  carries a "not a legal document" banner. Final text needs legal review.
- Features are labelled **Available** (verified in the Flutter app) or
  **Planned**, in text, not colour alone.
- Tests forbid digits/statistics, emails/phones and testimonial-style claims
  in the message catalogues.
- Nepali copy is machine-assisted drafting and **needs native-speaker review**.

## Not done / known limitations

- No deployment, hosting config or analytics. Nothing here talks to Firebase.
- No contact form (no support channel is defined yet).
- The footer year is fixed at build time.
- Static hosting must serve `/ne/*` and apply the proxy rules; the chosen host
  must support Next.js 16 (decision pending, no hosting cost incurred yet).
