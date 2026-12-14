import { getTranslations } from 'next-intl/server';

import { ButtonLink } from '@/components/Button';
import { PageHero } from '@/components/PageHero';

export default async function NotFound() {
  const t = await getTranslations('notFound');

  return (
    <PageHero title={t('title')} subtitle={t('body')}>
      <ButtonLink href="/" variant="inverse">
        {t('back')}
      </ButtonLink>
    </PageHero>
  );
}
