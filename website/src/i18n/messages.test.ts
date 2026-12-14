import { describe, expect, it } from 'vitest';

import en from '../../messages/en.json';
import ne from '../../messages/ne.json';
import {
  FAQ_ITEMS,
  FEATURES,
  HOW_STEPS,
  LEGAL_SECTIONS,
  PAGES,
  SERVICE_EXAMPLES,
} from '@/config/site';

type Tree = { [key: string]: string | Tree };

function flatten(tree: Tree, prefix = ''): Record<string, string> {
  return Object.entries(tree).reduce<Record<string, string>>((acc, [k, v]) => {
    const key = prefix ? `${prefix}.${k}` : k;
    return typeof v === 'string' ? { ...acc, [key]: v } : { ...acc, ...flatten(v, key) };
  }, {});
}

const flatEn = flatten(en as Tree);
const flatNe = flatten(ne as Tree);

const placeholders = (s: string) => [...s.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort();

// Identical in both languages on purpose.
const SAME_IN_BOTH = new Set<string>([]);

describe('English and Nepali catalogues', () => {
  it('define exactly the same keys', () => {
    expect(Object.keys(flatNe).sort()).toEqual(Object.keys(flatEn).sort());
  });

  it('have no empty messages', () => {
    for (const [k, v] of [...Object.entries(flatEn), ...Object.entries(flatNe)]) {
      expect(v.trim().length, k).toBeGreaterThan(0);
    }
  });

  it('use the same ICU placeholders', () => {
    for (const k of Object.keys(flatEn)) {
      expect(placeholders(flatNe[k]), k).toEqual(placeholders(flatEn[k]));
    }
  });

  it('are actually translated (Nepali contains Devanagari)', () => {
    for (const [k, v] of Object.entries(flatNe)) {
      if (SAME_IN_BOTH.has(k)) continue;
      expect(v, k).toMatch(/[ऀ-ॿ]/);
    }
  });
});

describe('every manifest id has copy in both languages', () => {
  const both = (key: string) => {
    expect(flatEn[key], `en ${key}`).toBeTruthy();
    expect(flatNe[key], `ne ${key}`).toBeTruthy();
  };

  it('pages', () => {
    for (const { id } of PAGES) both(`nav.${id}`);
    for (const id of ['home', 'about', 'services', 'features', 'howItWorks', 'contact', 'faq', 'download', 'privacyPolicy', 'terms', 'dataPolicy', 'supportPolicy']) {
      both(`${id}.metaTitle`);
    }
  });

  it('features', () => {
    for (const { id } of FEATURES) {
      both(`features.items.${id}.title`);
      both(`features.items.${id}.description`);
    }
  });

  it('services, steps, FAQ and legal sections', () => {
    for (const id of SERVICE_EXAMPLES) both(`services.items.${id}`);
    for (const id of HOW_STEPS) {
      both(`howItWorks.steps.${id}.title`);
      both(`howItWorks.steps.${id}.description`);
    }
    for (const id of FAQ_ITEMS) {
      both(`faq.items.${id}.q`);
      both(`faq.items.${id}.a`);
    }
    for (const [page, sections] of Object.entries(LEGAL_SECTIONS)) {
      for (const s of sections) both(`${page}.sections.${s}`);
    }
  });
});

describe('no invented business information', () => {
  const all = Object.entries(flatEn).concat(Object.entries(flatNe));

  it('contains no email addresses or phone numbers', () => {
    for (const [k, v] of all) {
      expect(v, k).not.toMatch(/[\w.+-]+@[\w-]+\.[\w.]+/);
      expect(v, k).not.toMatch(/\+?\d[\d\s-]{7,}\d/);
    }
  });

  it('contains no digits at all (no statistics or figures)', () => {
    for (const [k, v] of all) expect(v, k).not.toMatch(/[0-9०-९]/);
  });

  it('contains no testimonial or superlative marketing claims', () => {
    for (const [k, v] of Object.entries(flatEn)) {
      expect(v, k).not.toMatch(/\b(trusted by|award|#1|best-in-class|guarantee|testimonial)\b/i);
    }
  });

  it('keeps company details and legal bodies as visible placeholders', () => {
    expect(flatEn['common.toBeProvided']).toMatch(/to be provided/i);
    expect(flatEn['legal.sectionBody']).toBe(flatEn['common.toBeProvided']);
    expect(flatEn['legal.draftBanner']).toMatch(/not a legal document/i);
  });
});
