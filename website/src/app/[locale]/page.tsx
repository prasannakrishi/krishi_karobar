import { getTranslations, setRequestLocale } from 'next-intl/server';

import { ButtonLink } from '@/components/Button';
import { Card } from '@/components/Card';
import { FeatureGrid } from '@/components/FeatureGrid';
import { PageHero } from '@/components/PageHero';
import { Section } from '@/components/Section';
import { APP_URL, HOME_HIGHLIGHTS, pagePath } from '@/config/site';
import { buildMetadata } from '@/lib/metadata';

type Props = { params: Promise<{ locale: string }> };

export async function generateMetadata({ params }: Props) {
  const { locale } = await params;
  return buildMetadata({ locale, id: 'home', namespace: 'home', descriptionKey: 'hero.subtitle' });
}

const MANAGE = ['people', 'vehicles', 'services', 'activities'] as const;

export default async function HomePage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);

  const t = await getTranslations('home');
  const actions = await getTranslations('actions');

  return (
    <>
      <PageHero large eyebrow={t('hero.eyebrow')} title={t('hero.title')} subtitle={t('hero.subtitle')}>
        <ButtonLink href={APP_URL} external variant="inverse">
          {actions('login')}
        </ButtonLink>
        <ButtonLink href={pagePath('contact')} variant="inverseOutline">
          {actions('getStarted')}
        </ButtonLink>
      </PageHero>

      <Section title={t('manage.title')} intro={t('manage.intro')}>
        <ul className="grid gap-4 tablet:grid-cols-2 desktop:grid-cols-4">
          {MANAGE.map((id) => (
            <li key={id}>
              <Card title={t(`manage.${id}`)}>{t(`manage.${id}Text`)}</Card>
            </li>
          ))}
        </ul>
      </Section>

      <Section tone="tinted" title={t('highlights.title')} intro={t('highlights.intro')}>
        <FeatureGrid ids={HOME_HIGHLIGHTS} />
        <div className="mt-8">
          <ButtonLink href={pagePath('features')} variant="secondary">
            {actions('seeFeatures')}
          </ButtonLink>
        </div>
      </Section>

      <Section title={t('offline.title')} intro={t('offline.body')} />

      <Section tone="tinted" title={t('cta.title')} intro={t('cta.body')}>
        <div className="flex flex-wrap gap-3">
          <ButtonLink href={APP_URL} external>
            {actions('login')}
          </ButtonLink>
          <ButtonLink href={pagePath('contact')} variant="secondary">
            {actions('getStarted')}
          </ButtonLink>
        </div>
      </Section>
    </>
  );
}
