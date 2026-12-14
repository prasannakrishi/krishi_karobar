/**
 * Site manifest: which pages, features and FAQ entries exist.
 * All human-readable copy lives in messages/{en,ne}.json, never here.
 */

export const SITE_URL = (
  process.env.NEXT_PUBLIC_SITE_URL ?? 'https://krishikarobar.com'
).replace(/\/$/, '');

/** User Portal (Flutter Web). Target of "Login". */
export const APP_URL = (
  process.env.NEXT_PUBLIC_APP_URL ?? 'https://app.krishikarobar.com'
).replace(/\/$/, '');

export const PAGES = [
  { id: 'home', path: '' },
  { id: 'about', path: '/about' },
  { id: 'services', path: '/services' },
  { id: 'features', path: '/features' },
  { id: 'howItWorks', path: '/how-it-works' },
  { id: 'contact', path: '/contact' },
  { id: 'faq', path: '/faq' },
  { id: 'download', path: '/download' },
  { id: 'privacyPolicy', path: '/privacy-policy' },
  { id: 'terms', path: '/terms' },
  { id: 'dataPolicy', path: '/data-policy' },
  { id: 'supportPolicy', path: '/support-policy' },
] as const;

export type PageId = (typeof PAGES)[number]['id'];

export const pagePath = (id: PageId): string =>
  PAGES.find((p) => p.id === id)!.path || '/';

export const HEADER_NAV: PageId[] = [
  'services',
  'features',
  'howItWorks',
  'about',
  'faq',
  'contact',
];

export const FOOTER_COMPANY: PageId[] = [
  'about',
  'services',
  'features',
  'howItWorks',
  'faq',
  'contact',
  'download',
];

export const FOOTER_LEGAL: PageId[] = [
  'privacyPolicy',
  'terms',
  'dataPolicy',
  'supportPolicy',
];

/**
 * "available" = verified present in the Flutter app today.
 * "planned"   = approved direction, not built yet. Shown with a text label.
 */
export type FeatureStatus = 'available' | 'planned';

export const FEATURES: { id: string; status: FeatureStatus }[] = [
  { id: 'people', status: 'available' },
  { id: 'customers', status: 'available' },
  { id: 'vehicles', status: 'available' },
  { id: 'services', status: 'available' },
  { id: 'activities', status: 'available' },
  { id: 'location', status: 'available' },
  { id: 'payments', status: 'available' },
  { id: 'slips', status: 'available' },
  { id: 'expenses', status: 'available' },
  { id: 'offline', status: 'available' },
  { id: 'roles', status: 'available' },
  { id: 'queue', status: 'planned' },
  { id: 'reports', status: 'planned' },
  { id: 'nepaliApp', status: 'planned' },
  { id: 'adminPortal', status: 'planned' },
];

/** Features highlighted on the homepage (subset of FEATURES). */
export const HOME_HIGHLIGHTS = [
  'activities',
  'payments',
  'offline',
  'roles',
] as const;

export const SERVICE_EXAMPLES = [
  'rotavator',
  'cultivator',
  'thresher',
  'landLeveler',
  'zeroTillSeeder',
  'trackHarvester',
  'tractor',
] as const;

export const HOW_STEPS = ['setup', 'record', 'collect', 'sync'] as const;

export const FAQ_ITEMS = [
  'what',
  'who',
  'login',
  'offline',
  'languages',
  'platforms',
  'start',
  'data',
] as const;

export const LEGAL_SECTIONS = {
  privacyPolicy: ['collection', 'use', 'sharing', 'retention', 'rights', 'contact'],
  terms: ['acceptance', 'accounts', 'acceptableUse', 'liability', 'changes', 'governingLaw'],
  dataPolicy: ['categories', 'storage', 'sync', 'access', 'export', 'deletion'],
  supportPolicy: ['channels', 'hours', 'response', 'scope', 'escalation'],
} as const;

export type LegalPageId = keyof typeof LEGAL_SECTIONS;
