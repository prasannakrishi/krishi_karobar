import type { Metadata } from 'next';
import { getTranslations } from 'next-intl/server';

import type { PageId } from '@/config/site';

import { alternateLanguages, localizedUrl } from './urls';

/**
 * Per-page SEO metadata: localized title/description, canonical URL and
 * hreflang alternates for every locale.
 */
export async function buildMetadata(args: {
  locale: string;
  id: PageId;
  namespace: string;
  descriptionKey?: string;
}): Promise<Metadata> {
  const { locale, id, namespace, descriptionKey = 'intro' } = args;

  const t = await getTranslations({ locale, namespace });
  const meta = await getTranslations({ locale, namespace: 'meta' });

  const title = t('metaTitle');
  const description = t.has(descriptionKey)
    ? t(descriptionKey)
    : meta('description');

  return {
    title,
    description,
    alternates: {
      canonical: localizedUrl(locale, id),
      languages: alternateLanguages(id),
    },
    openGraph: {
      type: 'website',
      siteName: meta('siteName'),
      title,
      description,
      url: localizedUrl(locale, id),
      locale: locale === 'ne' ? 'ne_NP' : 'en_US',
    },
  };
}
