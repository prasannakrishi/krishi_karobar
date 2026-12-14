import createMiddleware from 'next-intl/middleware';

import { routing } from './i18n/routing';

// Locale negotiation and "/ne" prefixing (Next.js 16 "proxy", formerly middleware).
export default createMiddleware(routing);

export const config = {
  matcher: '/((?!api|_next|_vercel|.*\\..*).*)',
};
