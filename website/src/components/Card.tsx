import type { ReactNode } from 'react';

export function Card({
  title,
  children,
  badge,
}: {
  title: string;
  children?: ReactNode;
  badge?: ReactNode;
}) {
  return (
    <article className="flex h-full flex-col rounded-lg border border-border-light bg-surface-light p-6">
      <div className="mb-2 flex items-start justify-between gap-3">
        <h3 className="text-title text-text-primary">{title}</h3>
        {badge}
      </div>
      <div className="text-body-sm text-text-secondary">{children}</div>
    </article>
  );
}
