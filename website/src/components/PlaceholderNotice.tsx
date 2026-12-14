import { useTranslations } from 'next-intl';

/** Marks content that has not been supplied yet, so it is never mistaken for fact. */
export function PlaceholderNotice({ note }: { note?: string }) {
  const t = useTranslations('common');

  return (
    <p
      role="note"
      className="rounded-lg border border-secondary bg-secondary-light px-4 py-3 text-body-sm text-text-primary"
    >
      <strong className="font-semibold">{t('placeholder')}:</strong>{' '}
      {note ?? t('placeholderNote')}
    </p>
  );
}
