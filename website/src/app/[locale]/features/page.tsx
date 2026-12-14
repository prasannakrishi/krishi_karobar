import { getTranslations, setRequestLocale } from 'next-intl/server';

import { FeatureGrid } from '@/components/FeatureGrid';
import { PageHero } from '@/components/PageHero';
import { Section } from '@/components/Section';
import { buildMetadata } from '@/lib/metadata';

type Props = { params: Promise<{ locale: string }> };

export async function generateMetadata({ params }: Props) {
  const { locale } = await params;
  return buildMetadata({ locale, id: 'features', namespace: 'features' });
}

export default async function FeaturesPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);

  const t = await getTranslations('features');

  return (
    <>
      <PageHero title={t('title')} subtitle={t('intro')} />
      <Section>
        <FeatureGrid />
      </Section>
    </>
  );
}
