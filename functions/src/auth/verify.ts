import { parsePlatformRoles, type PlatformRole } from './claims';

export type DecodedToken = Record<string, unknown> & { uid: string; auth_time?: number };

/** Injected so tests need no Firebase. Production wiring calls verifyIdToken(token, true). */
export type TokenVerifier = (token: string) => Promise<DecodedToken>;

export class AuthError extends Error {
  constructor(
    readonly status: 401 | 403,
    message: string,
  ) {
    super(message);
    this.name = 'AuthError';
  }
}

export type Principal = { uid: string; roles: PlatformRole[]; authTime: number | undefined };

export function parseBearer(header: string | undefined): string {
  const match = /^Bearer ([A-Za-z0-9._-]+)$/.exec(header ?? '');
  if (!match?.[1]) throw new AuthError(401, 'Missing or malformed credentials.');
  return match[1];
}

/**
 * Verifies the ID token (revocation checked by the injected verifier) and derives
 * platform roles from the VERIFIED claims only. Business roles ("admin" etc.) are
 * never consulted: a token without a platform claim has no platform access.
 */
export async function authenticate(
  authorization: string | undefined,
  verify: TokenVerifier,
): Promise<Principal> {
  const token = parseBearer(authorization);

  let decoded: DecodedToken;
  try {
    decoded = await verify(token);
  } catch {
    throw new AuthError(401, 'Invalid or expired credentials.');
  }

  const roles = parsePlatformRoles(decoded);
  if (roles.length === 0) throw new AuthError(403, 'Platform access required.');

  return {
    uid: decoded.uid,
    roles,
    authTime: typeof decoded.auth_time === 'number' ? decoded.auth_time : undefined,
  };
}
