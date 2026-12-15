import { describe, expect, it } from 'vitest';
import { whoAmI } from './handler';
import type { DecodedToken } from '../auth/verify';

const v = (claims: Record<string, unknown>) => async (): Promise<DecodedToken> => ({ uid: 'u1', ...claims });
const req = (method = 'GET', authorization: string | null = 'Bearer tok') => ({ method, headers: { authorization: authorization ?? undefined } });

describe('platformWhoAmI', () => {
  it('405 for non-GET', async () => expect((await whoAmI(req('POST'), v({}), 'development')).status).toBe(405));
  it('401 without credentials', async () => expect((await whoAmI(req('GET', null), v({}), 'development')).status).toBe(401));
  it('403 for business admin only', async () => expect((await whoAmI(req(), v({ admin: true }), 'development')).status).toBe(403));
  it('200 with roles and grants only', async () => {
    const r = await whoAmI(req(), v({ platform: { v: 1, roles: ['auditor'] } }), 'production');
    expect(r.status).toBe(200);
    expect(Object.keys(r.body as object).sort()).toEqual(['grants', 'roles', 'uid']);
  });
});
