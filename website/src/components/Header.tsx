import { useTranslations } from 'next-intl';

import { APP_URL, HEADER_NAV, pagePath } from '@/config/site';
import { Link } from '@/i18n/navigation';

import { ButtonLink } from './Button';
import { Container } from './Section';
import { LocaleSwitcher } from './LocaleSwitcher';
import { MobileMenu } from './MobileMenu';

export function Header() {
  const t = useTranslations();

  const items = HEADER_NAV.map((id) => ({
    href: pagePath(id),
    label: t(`nav.${id}`),
  }));

  return (
    <header className="sticky top-0 z-40 border-b border-border-light bg-surface-light">
      <Container>
        <div className="relative flex h-(--layout-header-height) items-center justify-between gap-4">
          <Link
            href="/"
            aria-label={t('common.homeLink')}
            className="flex items-center gap-2 text-title font-bold text-primary-dark"
          >
            <span aria-hidden="true" className="inline-block size-8 rounded-lg bg-primary" />
            {t('meta.siteName')}
          </Link>

          <nav aria-label={t('common.mainNavigation')} className="hidden desktop:block">
            <ul className="flex items-center gap-1">
              {items.map((item) => (
                <li key={item.href}>
                  <Link
                    href={item.href}
                    className="flex min-h-11 items-center rounded-lg px-3 text-body-sm font-medium text-text-primary hover:bg-primary-light"
                  >
                    {item.label}
                  </Link>
                </li>
              ))}
            </ul>
          </nav>

          <div className="flex items-center gap-2">
            <LocaleSwitcher />
            <div className="hidden items-center gap-2 desktop:flex">
              <ButtonLink href={APP_URL} external variant="secondary">
                {t('actions.login')}
              </ButtonLink>
              <ButtonLink href={pagePath('contact')}>{t('actions.getStarted')}</ButtonLink>
            </div>
            <MobileMenu
              items={items}
              loginHref={APP_URL}
              loginLabel={t('actions.login')}
              getStartedHref={pagePath('contact')}
              getStartedLabel={t('actions.getStarted')}
              openLabel={t('common.openMenu')}
              closeLabel={t('common.closeMenu')}
            />
          </div>
        </div>
      </Container>
    </header>
  );
}
