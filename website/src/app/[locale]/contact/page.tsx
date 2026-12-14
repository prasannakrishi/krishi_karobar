import { getTranslations, setRequestLocale } from 'next-intl/server';

import { PageHero } from '@/components/PageHero';
import { PlaceholderNotice } from '@/components/PlaceholderNotice';
import { Section } from '@/components/Section';
import { buildMetadata } from '@/lib/metadata';

type Props = { params: Promise<{ locale: string }> };

export async function generateMetadata({ params }: Props) {
  const { locale } = await params;
  return buildMetadata({ locale, id: 'contact', namespace: 'contact' });
}

export default async function ContactPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);

  const t = await getTranslations('contact');
  const common = await getTranslations('common');

  return (
    <>
      <PageHero title={t('title')} subtitle={t('intro')} />
      <Section>
        <div className="max-w-2xl space-y-6">
          <PlaceholderNotice />
          <dl className="grid gap-4 text-body">
            {(['phone', 'email', 'address', 'hours'] as const).map((key) => (
              <div key={key}>
                <dt className="text-body-sm font-semibold text-text-secondary">{t(key)}</dt>
                <dd>{common('toBeProvided')}</dd>
              </div>
            ))}
          </dl>
          <p className="text-body-sm text-text-secondary">{t('noForm')}</p>
        </div>
      </Section>
    </>
  );
}
