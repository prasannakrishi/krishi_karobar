import { setRequestLocale } from 'next-intl/server';

import { LegalPage } from '@/components/LegalPage';
import { buildMetadata } from '@/lib/metadata';

type Props = { params: Promise<{ locale: string }> };

export async function generateMetadata({ params }: Props) {
  const { locale } = await params;
  return buildMetadata({ locale, id: 'privacyPolicy', namespace: 'privacyPolicy' });
}

export default async function Page({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);

  return <LegalPage id="privacyPolicy" />;
}
