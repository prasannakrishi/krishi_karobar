import { getTranslations, setRequestLocale } from 'next-intl/server';

import { ButtonLink } from '@/components/Button';
import { Card } from '@/components/Card';
import { PageHero } from '@/components/PageHero';
import { PlaceholderNotice } from '@/components/PlaceholderNotice';
import { Section } from '@/components/Section';
import { APP_URL } from '@/config/site';
import { buildMetadata } from '@/lib/metadata';

type Props = { params: Promise<{ locale: string }> };

export async function generateMetadata({ params }: Props) {
  const { locale } = await params;
  return buildMetadata({ locale, id: 'download', namespace: 'download' });
}

export default async function DownloadPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);

  const t = await getTranslations('download');

  return (
    <>
      <PageHero title={t('title')} subtitle={t('intro')} />
      <Section>
        <div className="grid gap-4 tablet:grid-cols-2">
          <Card title={t('android.title')}>
            <p className="mb-4">{t('android.body')}</p>
            <PlaceholderNotice />
          </Card>
          <Card title={t('web.title')}>
            <p className="mb-4">{t('web.body')}</p>
            <ButtonLink href={APP_URL} external>
              {t('web.button')}
            </ButtonLink>
          </Card>
        </div>
      </Section>
    </>
  );
}
