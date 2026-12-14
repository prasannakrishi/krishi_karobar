import type { MetadataRoute } from 'next';

import { PAGES } from '@/config/site';
import { routing } from '@/i18n/routing';
import { alternateLanguages, localizedUrl } from '@/lib/urls';

export default function sitemap(): MetadataRoute.Sitemap {
  return PAGES.flatMap(({ id }) =>
    routing.locales.map((locale) => ({
      url: localizedUrl(locale, id),
      changeFrequency: 'monthly' as const,
      priority: id === 'home' ? 1 : 0.7,
      alternates: { languages: alternateLanguages(id) },
    })),
  );
}
