/**
 * Platform roles live in ONE namespaced custom claim, independent of the
 * business roles stored under authUsers/{uid}/roles and users/{id}.roles.
 * Nothing in this project reads those business roles.
 */

export const PLATFORM_ROLES = [
  'platform_super_admin',
  'platform_admin',
  'database_manager',
  'auditor',
  'support_operator',
  'developer',
] as const;

export type PlatformRole = (typeof PLATFORM_ROLES)[number];

export const PLATFORM_CLAIM_KEY = 'platform';
export const PLATFORM_CLAIM_VERSION = 1;

export type PlatformClaim = { v: typeof PLATFORM_CLAIM_VERSION; roles: PlatformRole[] };

export function isPlatformRole(value: unknown): value is PlatformRole {
  return typeof value === 'string' && (PLATFORM_ROLES as readonly string[]).includes(value);
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

/**
 * Reads platform roles from a VERIFIED decoded token. Anything unexpected
 * (missing claim, wrong version, wrong types) yields no roles; unknown role
 * names are ignored, never granted.
 */
export function parsePlatformRoles(decoded: Record<string, unknown>): PlatformRole[] {
  const claim = decoded[PLATFORM_CLAIM_KEY];

  if (!isRecord(claim) || claim.v !== PLATFORM_CLAIM_VERSION || !Array.isArray(claim.roles)) {
    return [];
  }

  return [...new Set(claim.roles.filter(isPlatformRole))];
}

export function buildPlatformClaim(roles: readonly PlatformRole[]): PlatformClaim {
  return { v: PLATFORM_CLAIM_VERSION, roles: [...new Set(roles)] };
}
