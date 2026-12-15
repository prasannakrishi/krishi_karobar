import { describeGrants, parseEnvironment, type Environment } from '../auth/permissions';
import { AuthError, authenticate, type TokenVerifier } from '../auth/verify';

export type HttpLikeRequest = { method: string; headers: Record<string, string | string[] | undefined> };
export type HttpResult = { status: number; body: unknown };

function header(request: HttpLikeRequest, name: string): string | undefined {
  const value = request.headers[name];
  return Array.isArray(value) ? value[0] : value;
}

/**
 * GET-only, read-only identity check for the admin UI. It touches no database and
 * returns only the caller's own roles and advisory grants. Server-side checks on
 * every real operation remain authoritative.
 */
export async function whoAmI(
  request: HttpLikeRequest,
  verify: TokenVerifier,
  env: Environment = parseEnvironment(process.env.APP_ENV),
): Promise<HttpResult> {
  if (request.method !== 'GET') return { status: 405, body: { error: 'Method not allowed.' } };

  try {
    const principal = await authenticate(header(request, 'authorization'), verify);
    return {
      status: 200,
      body: { uid: principal.uid, roles: principal.roles, grants: describeGrants(principal.roles, env) },
    };
  } catch (error) {
    if (error instanceof AuthError) return { status: error.status, body: { error: error.message } };
    return { status: 500, body: { error: 'Internal error.' } };
  }
}
