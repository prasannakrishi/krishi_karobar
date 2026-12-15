import type { Environment } from './permissions';
import { normalizeTarget } from './target';
import type { Principal } from './verify';

export const MIN_REASON_LENGTH = 10;
export const RECENT_AUTH_SECONDS = 5 * 60;

export type MutationEnvelope = {
  reason?: unknown;
  confirmTarget?: unknown;
};

export type ConfirmationInput = {
  env: Environment;
  action: 'write' | 'delete';
  target: string;
  principal: Principal;
  envelope: MutationEnvelope;
  /** Value of platform_config/explorerWritesEnabled, read server-side. */
  writesEnabled: boolean;
  nowSeconds: number;
};

export type ConfirmationResult = { ok: true } | { ok: false; code: string; message: string };

const fail = (code: string, message: string): ConfirmationResult => ({ ok: false, code, message });

/**
 * Extra gate for privileged mutations. Development only needs a reason; production
 * needs the kill switch on, a typed target match, a fresh sign-in, and (for delete)
 * the super admin role.
 */
export function evaluateConfirmation(input: ConfirmationInput): ConfirmationResult {
  const reason = typeof input.envelope.reason === 'string' ? input.envelope.reason.trim() : '';
  if (reason.length < MIN_REASON_LENGTH) {
    return fail('reason-required', `A reason of at least ${MIN_REASON_LENGTH} characters is required.`);
  }

  if (input.env === 'development') return { ok: true };

  if (!input.writesEnabled) return fail('writes-disabled', 'Explorer writes are disabled.');

  const typed =
    typeof input.envelope.confirmTarget === 'string' ? normalizeTarget(input.envelope.confirmTarget) : null;
  if (typed === null || typed !== normalizeTarget(input.target)) {
    return fail('confirm-mismatch', 'Typed confirmation does not match the target.');
  }

  const { authTime } = input.principal;
  if (authTime === undefined || input.nowSeconds - authTime > RECENT_AUTH_SECONDS) {
    return fail('recent-auth-required', 'Sign in again to continue.');
  }

  if (input.action === 'delete' && !input.principal.roles.includes('platform_super_admin')) {
    return fail('super-admin-required', 'Only a platform super admin may delete in production.');
  }

  return { ok: true };
}
