import { useTranslations } from 'next-intl';

import type { FeatureStatus } from '@/config/site';

/**
 * Status is always readable text plus a symbol, never colour alone.
 */
export function StatusBadge({ status }: { status: FeatureStatus }) {
  const t = useTranslations('common');
  const available = status === 'available';

  return (
    <span
      className={`inline-flex shrink-0 items-center gap-1 rounded-full border px-2.5 py-0.5 text-caption font-medium ${
        available
          ? 'border-primary bg-primary-light text-primary-dark'
          : 'border-border-light bg-background-light text-text-secondary'
      }`}
    >
      <span aria-hidden="true">{available ? '✓' : '◷'}</span>
      {available ? t('statusAvailable') : t('statusPlanned')}
    </span>
  );
}
