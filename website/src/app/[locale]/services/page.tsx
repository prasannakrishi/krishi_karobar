import { getTranslations, setRequestLocale } from 'next-intl/server';

import { Card } from '@/components/Card';
import { PageHero } from '@/components/PageHero';
import { Section } from '@/components/Section';
import { SERVICE_EXAMPLES } from '@/config/site';
import { buildMetadata } from '@/lib/metadata';

type Props = { params: Promise<{ locale: string }> };

export async function generateMetadata({ params }: Props) {
  const { locale } = await params;
  return buildMetadata({ locale, id: 'services', namespace: 'services' });
}

export default async function ServicesPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);

  const t = await getTranslations('services');

  return (
    <>
      <PageHero title={t('title')} subtitle={t('intro')} />
      <Section title={t('examplesTitle')} intro={t('examplesNote')}>
        <ul className="grid gap-4 tablet:grid-cols-2 desktop:grid-cols-3">
          {SERVICE_EXAMPLES.map((id) => (
            <li key={id}>
              <Card title={t(`items.${id}`)} />
            </li>
          ))}
        </ul>
      </Section>
    </>
  );
}
