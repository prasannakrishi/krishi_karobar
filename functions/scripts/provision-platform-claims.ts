/**
 * Emulator-only provisioning of platform claims. There is deliberately NO HTTP
 * endpoint for this. Usage:
 *   FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099 GCLOUD_PROJECT=demo-krishi-karobar \
 *     npm run provision:emulator -- <uid> <role>[,<role>...]
 *   ... -- <uid> none        # revoke all platform roles
 */
import { initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { buildPlatformClaim, isPlatformRole, PLATFORM_CLAIM_KEY, type PlatformRole } from '../src/auth/claims';

export const EMULATOR_PROJECT = 'demo-krishi-karobar';

export function assertEmulatorOnly(env: NodeJS.ProcessEnv): void {
  if (!env.FIREBASE_AUTH_EMULATOR_HOST) {
    throw new Error('Refusing to run: FIREBASE_AUTH_EMULATOR_HOST is not set (emulator only).');
  }
  if (env.GCLOUD_PROJECT !== EMULATOR_PROJECT) {
    throw new Error(`Refusing to run: GCLOUD_PROJECT must be ${EMULATOR_PROJECT}.`);
  }
  if (env.GOOGLE_APPLICATION_CREDENTIALS) {
    throw new Error('Refusing to run: unset GOOGLE_APPLICATION_CREDENTIALS (no real credentials).');
  }
}

export function parseRoles(arg: string): PlatformRole[] {
  if (arg === 'none') return [];
  const parts = arg.split(',').map((part) => part.trim());
  const invalid = parts.filter((part) => !isPlatformRole(part));
  if (invalid.length > 0) throw new Error(`Unknown platform role(s): ${invalid.join(', ')}`);
  return parts as PlatformRole[];
}

async function main(): Promise<void> {
  assertEmulatorOnly(process.env);
  const [uid, rolesArg] = process.argv.slice(2);
  if (!uid || !rolesArg) throw new Error('Usage: provision <uid> <role>[,<role>...]|none');

  const roles = parseRoles(rolesArg);
  initializeApp({ projectId: EMULATOR_PROJECT });
  const auth = getAuth();
  const existing = (await auth.getUser(uid)).customClaims ?? {};

  const next = { ...existing };
  if (roles.length === 0) delete next[PLATFORM_CLAIM_KEY];
  else next[PLATFORM_CLAIM_KEY] = buildPlatformClaim(roles);

  await auth.setCustomUserClaims(uid, next);
  if (roles.length === 0) await auth.revokeRefreshTokens(uid);
  console.log(`Updated platform roles for ${uid}: ${roles.join(',') || '(none)'}`);
}

if (require.main === module) {
  main().catch((error: unknown) => {
    console.error(error instanceof Error ? error.message : error);
    process.exit(1);
  });
}
