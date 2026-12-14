'use client';

import { useEffect, useId, useState } from 'react';

import { Link, usePathname } from '@/i18n/navigation';

type Item = { href: string; label: string };

type Props = {
  items: Item[];
  loginHref: string;
  loginLabel: string;
  getStartedHref: string;
  getStartedLabel: string;
  openLabel: string;
  closeLabel: string;
};

/** Disclosure menu for tablet/mobile: button + list, Escape closes it. */
export function MobileMenu(props: Props) {
  // The menu is open only for the page it was opened on, so navigating
  // closes it without an effect.
  const pathname = usePathname();
  const [openedAt, setOpenedAt] = useState<string | null>(null);
  const open = openedAt === pathname;
  const panelId = useId();

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => e.key === 'Escape' && setOpenedAt(null);
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, [open]);

  return (
    <div className="desktop:hidden">
      <button
        type="button"
        aria-expanded={open}
        aria-controls={panelId}
        onClick={() => setOpenedAt(open ? null : pathname)}
        className="flex min-h-11 min-w-11 items-center justify-center rounded-lg border border-border-light bg-surface-light text-text-primary"
      >
        <span className="sr-only">{open ? props.closeLabel : props.openLabel}</span>
        <svg aria-hidden="true" width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round">
          {open ? (
            <path d="M6 6l12 12M18 6L6 18" />
          ) : (
            <path d="M4 7h16M4 12h16M4 17h16" />
          )}
        </svg>
      </button>

      <div
        id={panelId}
        hidden={!open}
        className="absolute inset-x-0 top-full border-b border-border-light bg-surface-light px-4 py-4 shadow-md"
      >
        <ul className="flex flex-col gap-1">
          {props.items.map((item) => (
            <li key={item.href}>
              <Link href={item.href} className="flex min-h-11 items-center rounded-lg px-3 text-body text-text-primary hover:bg-primary-light">
                {item.label}
              </Link>
            </li>
          ))}
        </ul>
        <div className="mt-4 flex flex-col gap-2">
          <a href={props.loginHref} className="flex min-h-11 items-center justify-center rounded-lg border-2 border-primary text-body font-semibold text-primary">
            {props.loginLabel}
          </a>
          <Link href={props.getStartedHref} className="flex min-h-11 items-center justify-center rounded-lg bg-primary text-body font-semibold text-text-on-primary">
            {props.getStartedLabel}
          </Link>
        </div>
      </div>
    </div>
  );
}
