import type { ReactNode } from 'react';

type Props = {
  title?: string;
  intro?: string;
  children?: ReactNode;
  tone?: 'default' | 'tinted';
  id?: string;
};

export function Container({ children }: { children: ReactNode }) {
  return (
    <div className="mx-auto w-full max-w-(--layout-content-max-width) px-4 tablet:px-6">
      {children}
    </div>
  );
}

export function Section({ title, intro, children, tone = 'default', id }: Props) {
  const bg = tone === 'tinted' ? 'bg-primary-light' : '';

  return (
    <section id={id} className={`py-12 tablet:py-16 ${bg}`}>
      <Container>
        {title && (
          <header className="mb-8 max-w-3xl">
            <h2 className="text-h2 text-text-primary">{title}</h2>
            {intro && <p className="mt-3 text-body text-text-secondary">{intro}</p>}
          </header>
        )}
        {children}
      </Container>
    </section>
  );
}
