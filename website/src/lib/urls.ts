import { PAGES, SITE_URL, type PageId } from '@/config/site';
import { routing } from '@/i18n/routing';

/** Absolute URL of a page in a locale. English has no prefix, Nepali has "/ne". */
export function localizedUrl(locale: string, id: PageId): string {
  const path = PAGES.find((p) => p.id === id)!.path;
  const prefix = locale === routing.defaultLocale ? '' : `/${locale}`;
  return `${SITE_URL}${prefix}${path}` || `${SITE_URL}/`;
}

/** hreflang map for every locale, plus x-default (English). */
export function alternateLanguages(id: PageId): Record<string, string> {
  return {
    ...Object.fromEntries(routing.locales.map((l) => [l, localizedUrl(l, id)])),
    'x-default': localizedUrl(routing.defaultLocale, id),
  };
}
