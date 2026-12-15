import { getApps, initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { onRequest } from 'firebase-functions/v2/https';
import { whoAmI } from './http/handler';
import type { DecodedToken } from './auth/verify';

if (getApps().length === 0) initializeApp();

/** Exact origins only; unset means no cross-origin access. */
const allowedOrigins = (process.env.ADMIN_ALLOWED_ORIGINS ?? '')
  .split(',')
  .map((origin) => origin.trim())
  .filter((origin) => origin !== '' && origin !== '*');

export const platformWhoAmI = onRequest({ cors: allowedOrigins, region: 'asia-south1' }, async (req, res) => {
  const result = await whoAmI(
    { method: req.method, headers: req.headers },
    (token) => getAuth().verifyIdToken(token, true) as Promise<DecodedToken>,
  );
  res.set('Cache-Control', 'no-store');
  res.status(result.status).json(result.body);
});
