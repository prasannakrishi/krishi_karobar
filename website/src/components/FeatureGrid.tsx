import { useTranslations } from 'next-intl';

import { FEATURES } from '@/config/site';

import { Card } from './Card';
import { StatusBadge } from './StatusBadge';

export function FeatureGrid({ ids }: { ids?: readonly string[] }) {
  const t = useTranslations('features.items');
  const items = ids
    ? FEATURES.filter((f) => ids.includes(f.id))
    : FEATURES;

  return (
    <ul className="grid gap-4 tablet:grid-cols-2 desktop:grid-cols-3">
      {items.map((f) => (
        <li key={f.id}>
          <Card title={t(`${f.id}.title`)} badge={<StatusBadge status={f.status} />}>
            {t(`${f.id}.description`)}
          </Card>
        </li>
      ))}
    </ul>
  );
}
