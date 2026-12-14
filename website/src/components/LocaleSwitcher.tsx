'use client';

import { useLocale, useTranslations } from 'next-intl';

import { Link, usePathname } from '@/i18n/navigation';

const LANGUAGES = [
  { locale: 'en', label: 'English' },
  { locale: 'ne', label: 'नेपाली' },
] as const;

/** Two plain links (no JS needed to navigate); the active one is marked. */
export function LocaleSwitcher() {
  const current = useLocale();
  const pathname = usePathname();
  const t = useTranslations('common');

  return (
    <nav aria-label={t('language')} className="flex items-center rounded-lg border border-border-light bg-surface-light text-body-sm">
      {LANGUAGES.map(({ locale, label }) => {
        const active = locale === current;

        return (
          <Link
            key={locale}
            href={pathname}
            locale={locale}
            lang={locale}
            hrefLang={locale}
            aria-current={active ? 'true' : undefined}
            className={`flex min-h-11 items-center px-3 first:rounded-l-lg last:rounded-r-lg ${
              active
                ? 'bg-primary font-semibold text-text-on-primary'
                : 'text-text-primary hover:bg-primary-light'
            }`}
          >
            {label}
          </Link>
        );
      })}
    </nav>
  );
}
