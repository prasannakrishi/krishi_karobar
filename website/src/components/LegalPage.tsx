import { getTranslations } from 'next-intl/server';

import { LEGAL_SECTIONS, type LegalPageId } from '@/config/site';

import { PageHero } from './PageHero';
import { PlaceholderNotice } from './PlaceholderNotice';
import { Container } from './Section';

/**
 * Structural placeholder for legal pages. It supplies headings only; the body
 * of each section is deliberately a "to be provided" marker so no policy
 * commitment is invented.
 */
export async function LegalPage({ id }: { id: LegalPageId }) {
  const t = await getTranslations(id);
  const legal = await getTranslations('legal');

  return (
    <>
      <PageHero title={t('title')} subtitle={t('intro')} />
      <Container>
        <div className="max-w-3xl py-10">
          <PlaceholderNotice note={legal('draftBanner')} />
          <p className="mt-4 text-body-sm text-text-secondary">{legal('lastUpdated')}</p>
          <div className="mt-8 space-y-8">
            {LEGAL_SECTIONS[id].map((section) => (
              <section key={section}>
                <h2 className="text-h4 text-text-primary">{t(`sections.${section}`)}</h2>
                <p className="mt-2 text-body text-text-secondary">{legal('sectionBody')}</p>
              </section>
            ))}
          </div>
        </div>
      </Container>
    </>
  );
}
