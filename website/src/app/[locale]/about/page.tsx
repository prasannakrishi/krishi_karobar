import { getTranslations, setRequestLocale } from 'next-intl/server';

import { Card } from '@/components/Card';
import { PageHero } from '@/components/PageHero';
import { PlaceholderNotice } from '@/components/PlaceholderNotice';
import { Section } from '@/components/Section';
import { buildMetadata } from '@/lib/metadata';

type Props = { params: Promise<{ locale: string }> };

export async function generateMetadata({ params }: Props) {
  const { locale } = await params;
  return buildMetadata({ locale, id: 'about', namespace: 'about' });
}

export default async function AboutPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);

  const t = await getTranslations('about');
  const common = await getTranslations('common');

  return (
    <>
      <PageHero title={t('title')} subtitle={t('intro')} />
      <Section>
        <div className="grid gap-4 tablet:grid-cols-2">
          <Card title={t('mission.title')}>{t('mission.body')}</Card>
          <Card title={t('vision.title')}>{t('vision.body')}</Card>
        </div>
      </Section>
      <Section tone="tinted" title={t('company.title')}>
        <dl className="grid max-w-2xl gap-4 text-body">
          {(['legalName', 'registration', 'address'] as const).map((key) => (
            <div key={key}>
              <dt className="text-body-sm font-semibold text-text-secondary">{t(`company.${key}`)}</dt>
              <dd>{common('toBeProvided')}</dd>
            </div>
          ))}
        </dl>
        <div className="mt-6 max-w-2xl">
          <PlaceholderNotice />
        </div>
      </Section>
    </>
  );
}
