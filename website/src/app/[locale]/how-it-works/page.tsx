import { getTranslations, setRequestLocale } from 'next-intl/server';

import { PageHero } from '@/components/PageHero';
import { Section } from '@/components/Section';
import { HOW_STEPS } from '@/config/site';
import { buildMetadata } from '@/lib/metadata';

type Props = { params: Promise<{ locale: string }> };

export async function generateMetadata({ params }: Props) {
  const { locale } = await params;
  return buildMetadata({ locale, id: 'howItWorks', namespace: 'howItWorks' });
}

export default async function HowItWorksPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);

  const t = await getTranslations('howItWorks');

  return (
    <>
      <PageHero title={t('title')} subtitle={t('intro')} />
      <Section>
        <ol className="grid max-w-3xl gap-6">
          {HOW_STEPS.map((id, index) => (
            <li key={id} className="flex gap-4">
              <span
                aria-hidden="true"
                className="flex size-10 shrink-0 items-center justify-center rounded-full bg-primary text-title font-bold text-text-on-primary"
              >
                {index + 1}
              </span>
              <div>
                <h2 className="text-h4 text-text-primary">{t(`steps.${id}.title`)}</h2>
                <p className="mt-1 text-body text-text-secondary">{t(`steps.${id}.description`)}</p>
              </div>
            </li>
          ))}
        </ol>
      </Section>
    </>
  );
}
