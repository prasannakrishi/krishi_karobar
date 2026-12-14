import { getTranslations, setRequestLocale } from 'next-intl/server';

import { Faq } from '@/components/Faq';
import { PageHero } from '@/components/PageHero';
import { Section } from '@/components/Section';
import { buildMetadata } from '@/lib/metadata';

type Props = { params: Promise<{ locale: string }> };

export async function generateMetadata({ params }: Props) {
  const { locale } = await params;
  return buildMetadata({ locale, id: 'faq', namespace: 'faq' });
}

export default async function FaqPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);

  const t = await getTranslations('faq');

  return (
    <>
      <PageHero title={t('title')} subtitle={t('intro')} />
      <Section>
        <div className="max-w-3xl">
          <Faq />
        </div>
      </Section>
    </>
  );
}
