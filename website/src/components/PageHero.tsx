import type { ReactNode } from 'react';

import { Container } from './Section';

/** Decorative rows of a field; purely visual, hidden from assistive tech. */
function FieldPattern() {
  return (
    <svg
      aria-hidden="true"
      className="pointer-events-none absolute inset-0 h-full w-full opacity-15"
      preserveAspectRatio="none"
      viewBox="0 0 800 400"
    >
      {Array.from({ length: 9 }).map((_, i) => (
        <path
          key={i}
          d={`M-20 ${380 - i * 38} Q 200 ${330 - i * 38} 400 ${370 - i * 38} T 820 ${350 - i * 38}`}
          fill="none"
          stroke="#81C784"
          strokeWidth="3"
        />
      ))}
    </svg>
  );
}

export function PageHero({
  eyebrow,
  title,
  subtitle,
  children,
  large = false,
}: {
  eyebrow?: string;
  title: string;
  subtitle?: string;
  children?: ReactNode;
  large?: boolean;
}) {
  return (
    <div className="on-dark relative isolate overflow-hidden bg-linear-to-br from-forest-900 to-primary text-white">
      <FieldPattern />
      <Container>
        <div className={`relative max-w-3xl ${large ? 'py-16 tablet:py-24' : 'py-12 tablet:py-16'}`}>
          {eyebrow && (
            <p className="mb-3 text-body-sm font-semibold tracking-wide uppercase">
              {eyebrow}
            </p>
          )}
          <h1 className={large ? 'text-h1 desktop:text-display' : 'text-h1'}>{title}</h1>
          {subtitle && <p className="mt-4 text-body desktop:text-title">{subtitle}</p>}
          {children && <div className="mt-8 flex flex-wrap gap-3">{children}</div>}
        </div>
      </Container>
    </div>
  );
}
