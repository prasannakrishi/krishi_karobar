import type { ReactNode } from 'react';

import { Link } from '@/i18n/navigation';

type Variant = 'primary' | 'secondary' | 'inverse' | 'inverseOutline';

const base =
  'inline-flex min-h-11 items-center justify-center rounded-lg px-5 py-2.5 text-base font-semibold transition-colors';

const variants: Record<Variant, string> = {
  primary: 'bg-primary text-text-on-primary hover:bg-primary-dark',
  secondary:
    'border-2 border-primary bg-surface-light text-primary hover:bg-primary-light',
  inverse: 'bg-white text-primary-dark hover:bg-primary-light',
  inverseOutline: 'border-2 border-white text-white hover:bg-white/15',
};

type Props = {
  href: string;
  children: ReactNode;
  variant?: Variant;
  /** Link to another site/app: a plain anchor, no locale handling. */
  external?: boolean;
  className?: string;
};

export function ButtonLink({
  href,
  children,
  variant = 'primary',
  external = false,
  className = '',
}: Props) {
  const classes = `${base} ${variants[variant]} ${className}`;

  if (external) {
    return (
      <a href={href} className={classes}>
        {children}
      </a>
    );
  }

  return (
    <Link href={href} className={classes}>
      {children}
    </Link>
  );
}
