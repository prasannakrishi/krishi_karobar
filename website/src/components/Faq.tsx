import { useTranslations } from 'next-intl';

import { FAQ_ITEMS } from '@/config/site';

/** Native <details>: keyboard accessible and works without JavaScript. */
export function Faq() {
  const t = useTranslations('faq.items');

  return (
    <div className="divide-y divide-border-light rounded-lg border border-border-light bg-surface-light">
      {FAQ_ITEMS.map((id) => (
        <details key={id} className="group px-5 py-4">
          <summary className="flex min-h-11 cursor-pointer list-none items-center justify-between gap-4 text-title text-text-primary">
            {t(`${id}.q`)}
            <span
              aria-hidden="true"
              className="text-primary transition-transform group-open:rotate-45"
            >
              +
            </span>
          </summary>
          <p className="mt-2 text-body text-text-secondary">{t(`${id}.a`)}</p>
        </details>
      ))}
    </div>
  );
}
