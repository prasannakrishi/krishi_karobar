import { defineRouting } from 'next-intl/routing';

export const routing = defineRouting({
  locales: ['en', 'ne'],
  defaultLocale: 'en',
  // English at "/", Nepali under "/ne".
  localePrefix: 'as-needed',
});

export type Locale = (typeof routing.locales)[number];
