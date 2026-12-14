import { useTranslations } from 'next-intl';

import { FOOTER_COMPANY, FOOTER_LEGAL, pagePath } from '@/config/site';
import { Link } from '@/i18n/navigation';

import { Container } from './Section';

function LinkList({ ids, label }: { ids: string[]; label: string }) {
  const t = useTranslations('nav');

  return (
    <nav aria-label={label}>
      <h2 className="mb-3 text-body-sm font-semibold text-white">{label}</h2>
      <ul className="space-y-1">
        {ids.map((id) => (
          <li key={id}>
            <Link
              href={pagePath(id as Parameters<typeof pagePath>[0])}
              className="inline-flex min-h-11 items-center text-body-sm text-white underline-offset-4 hover:underline"
            >
              {t(id)}
            </Link>
          </li>
        ))}
      </ul>
    </nav>
  );
}

export function Footer() {
  const t = useTranslations();

  return (
    <footer className="on-dark mt-auto bg-forest-900 text-white">
      <Container>
        <div className="grid gap-8 py-12 tablet:grid-cols-3">
          <div>
            <p className="text-title font-bold">{t('meta.siteName')}</p>
            <p className="mt-2 text-body-sm">{t('footer.tagline')}</p>
          </div>
          <LinkList ids={FOOTER_COMPANY} label={t('footer.company')} />
          <LinkList ids={FOOTER_LEGAL} label={t('footer.legal')} />
        </div>
        <div className="border-t border-white/30 py-6 text-caption">
          <p>{t('footer.copyright', { year: new Date().getFullYear() })}</p>
          <p className="mt-1">{t('footer.placeholderNote')}</p>
        </div>
      </Container>
    </footer>
  );
}
