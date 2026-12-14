import { existsSync } from 'node:fs';
import { join } from 'node:path';

import { describe, expect, it } from 'vitest';

import {
  FAQ_ITEMS,
  FEATURES,
  FOOTER_COMPANY,
  FOOTER_LEGAL,
  HEADER_NAV,
  HOW_STEPS,
  LEGAL_SECTIONS,
  PAGES,
  SERVICE_EXAMPLES,
} from '@/config/site';
import { routing } from '@/i18n/routing';
import { alternateLanguages, localizedUrl } from '@/lib/urls';

const APPROVED_PATHS = [
  '',
  '/about',
  '/services',
  '/features',
  '/how-it-works',
  '/contact',
  '/faq',
  '/download',
  '/privacy-policy',
  '/terms',
  '/data-policy',
  '/support-policy',
];

describe('route manifest', () => {
  it('contains exactly the approved public routes', () => {
    expect(PAGES.map((p) => p.path)).toEqual(APPROVED_PATHS);
  });

  it('has a page file for every route', () => {
    for (const { path } of PAGES) {
      const file = join(process.cwd(), 'src/app/[locale]', path, 'page.tsx');
      expect(existsSync(file), file).toBe(true);
    }
  });

  it('only links to pages that exist', () => {
    const ids = new Set(PAGES.map((p) => p.id));
    for (const id of [...HEADER_NAV, ...FOOTER_COMPANY, ...FOOTER_LEGAL]) {
      expect(ids.has(id), id).toBe(true);
    }
  });

  it('supports English (default, unprefixed) and Nepali', () => {
    expect(routing.locales).toEqual(['en', 'ne']);
    expect(routing.defaultLocale).toBe('en');
    expect(routing.localePrefix).toBe('as-needed');
  });

  it('marks every feature available or planned, and lists unbuilt ones as planned', () => {
    for (const f of FEATURES) expect(['available', 'planned']).toContain(f.status);
    const planned = FEATURES.filter((f) => f.status === 'planned').map((f) => f.id);
    expect(planned).toEqual(expect.arrayContaining(['reports', 'queue', 'adminPortal']));
  });
});

describe('localized URLs', () => {
  it('builds unprefixed English and /ne-prefixed Nepali URLs', () => {
    expect(localizedUrl('en', 'about')).toMatch(/\/about$/);
    expect(localizedUrl('en', 'about')).not.toMatch(/\/en\//);
    expect(localizedUrl('ne', 'about')).toMatch(/\/ne\/about$/);
    expect(localizedUrl('ne', 'home')).toMatch(/\/ne$/);
  });

  it('provides hreflang alternates for every locale and x-default', () => {
    const alt = alternateLanguages('faq');
    expect(Object.keys(alt).sort()).toEqual(['en', 'ne', 'x-default']);
    expect(alt['x-default']).toBe(alt.en);
  });
});

describe('content manifests are non-empty', () => {
  it('has content ids', () => {
    expect(HOW_STEPS.length).toBeGreaterThan(0);
    expect(FAQ_ITEMS.length).toBeGreaterThan(0);
    expect(SERVICE_EXAMPLES.length).toBeGreaterThan(0);
    expect(Object.keys(LEGAL_SECTIONS)).toHaveLength(4);
  });
});
