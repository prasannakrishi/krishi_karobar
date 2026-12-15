import { describe, expect, it } from 'vitest';
import { buildPlatformClaim, parsePlatformRoles, PLATFORM_ROLES } from './claims';
import { checkPermission, describeGrants, parseEnvironment } from './permissions';
import { evaluateConfirmation } from './confirmation';
import { parseTarget, InvalidTargetError } from './target';
import { AuthError, authenticate, parseBearer, type DecodedToken } from './verify';

const ok = (claims: Record<string, unknown>): ((t: string) => Promise<DecodedToken>) =>
  async () => ({ uid: 'u1', ...claims });

describe('claims', () => {
  it('ignores business roles and missing/malformed claims', () => {
    expect(parsePlatformRoles({ admin: true, roles: { admin: true } })).toEqual([]);
    expect(parsePlatformRoles({ platform: { v: 2, roles: ['platform_admin'] } })).toEqual([]);
    expect(parsePlatformRoles({ platform: { v: 1, roles: 'platform_admin' } })).toEqual([]);
    expect(parsePlatformRoles({ platform: ['platform_admin'] })).toEqual([]);
  });
  it('keeps known roles only, deduplicated', () => {
    expect(parsePlatformRoles({ platform: { v: 1, roles: ['auditor', 'auditor', 'root', 'admin'] } })).toEqual(['auditor']);
    expect(buildPlatformClaim(['auditor', 'auditor'])).toEqual({ v: 1, roles: ['auditor'] });
  });
});

describe('target validation', () => {
  it.each(['a/../b', '..', 'a//b', 'a/$x', 'a.b', 'a/[x]', 'a#b', 'a\u0000b', 'x/'.repeat(20)])('rejects %j', (t) => {
    expect(() => parseTarget(t)).toThrow(InvalidTargetError);
  });
  it('normalizes slashes and root', () => {
    expect(parseTarget('/vehicles/abc/')).toEqual(['vehicles', 'abc']);
    expect(parseTarget('')).toEqual([]);
    expect(parseTarget(undefined)).toEqual([]);
  });
});

describe('permission matrix', () => {
  const dev = 'development' as const;
  const prod = 'production' as const;

  it('denies without roles', () => {
    expect(checkPermission([], { resource: 'database', action: 'read' }, dev)).toMatchObject({ allowed: false });
  });
  it('treats unset/unknown APP_ENV as production', () => {
    expect(parseEnvironment(undefined)).toBe('production');
    expect(parseEnvironment('staging')).toBe('production');
    expect(parseEnvironment(' Development ')).toBe('development');
  });
  it('auditor and support are read-only', () => {
    expect(checkPermission(['auditor'], { resource: 'auditLogs', action: 'read' }, prod).allowed).toBe(true);
    expect(checkPermission(['auditor'], { resource: 'database', action: 'write', target: 'vehicles/1' }, prod).allowed).toBe(false);
    expect(checkPermission(['support_operator'], { resource: 'finance', action: 'read' }, prod).allowed).toBe(false);
  });
  it('developer reads database only outside production', () => {
    const req = { resource: 'database', action: 'read', target: 'vehicles' } as const;
    expect(checkPermission(['developer'], req, dev).allowed).toBe(true);
    expect(checkPermission(['developer'], req, prod).allowed).toBe(false);
  });
  it('even super admin cannot touch protected roots', () => {
    for (const action of ['read', 'write', 'delete', 'export'] as const) {
      expect(checkPermission(['platform_super_admin'], { resource: 'database', action, target: 'authUsers/u1/roles' }, dev)).toMatchObject({ allowed: false, code: 'protected-target' });
    }
    for (const action of ['write', 'delete'] as const) {
      expect(checkPermission(['platform_super_admin'], { resource: 'database', action, target: 'platform_audit_logs/1' }, dev).allowed).toBe(false);
      expect(checkPermission(['platform_super_admin'], { resource: 'configuration', action, target: 'platform_config/explorerWritesEnabled' }, dev).allowed).toBe(false);
    }
  });
  it('audit log is readable only via the auditLogs resource', () => {
    expect(checkPermission(['auditor'], { resource: 'auditLogs', action: 'read', target: 'platform_audit_logs' }, prod).allowed).toBe(true);
    expect(checkPermission(['database_manager'], { resource: 'database', action: 'read', target: 'platform_audit_logs' }, prod).allowed).toBe(false);
  });
  it('invalid targets are denied before any grant is considered', () => {
    expect(checkPermission(['platform_super_admin'], { resource: 'database', action: 'read', target: '../x' }, dev)).toMatchObject({ code: 'invalid-target' });
  });
  it('database_manager cannot delete or export', () => {
    expect(checkPermission(['database_manager'], { resource: 'database', action: 'delete', target: 'vehicles/1' }, dev).allowed).toBe(false);
    expect(checkPermission(['database_manager'], { resource: 'database', action: 'export', target: 'vehicles' }, dev).allowed).toBe(false);
  });
  it('every role is defined and describeGrants is sorted', () => {
    for (const role of PLATFORM_ROLES) expect(describeGrants([role], dev).length).toBeGreaterThan(0);
    const g = describeGrants(['auditor'], prod);
    expect(g).toEqual([...g].sort());
  });
});

describe('production confirmation', () => {
  const principal = { uid: 'u', roles: ['database_manager' as const], authTime: 1000 };
  const base = { env: 'production' as const, action: 'write' as const, target: 'vehicles/1', principal, writesEnabled: true, nowSeconds: 1100,
    envelope: { reason: 'fix a typo in plate', confirmTarget: 'vehicles/1' } };

  it('passes when every gate is satisfied', () => expect(evaluateConfirmation(base).ok).toBe(true));
  it('requires a reason even in development', () => {
    expect(evaluateConfirmation({ ...base, env: 'development', envelope: { reason: 'short' } })).toMatchObject({ ok: false, code: 'reason-required' });
    expect(evaluateConfirmation({ ...base, env: 'development', envelope: { reason: 'long enough reason' } }).ok).toBe(true);
  });
  it('blocks when kill switch is off', () => expect(evaluateConfirmation({ ...base, writesEnabled: false })).toMatchObject({ code: 'writes-disabled' }));
  it('blocks mismatched typed target', () => expect(evaluateConfirmation({ ...base, envelope: { ...base.envelope, confirmTarget: 'vehicles/2' } })).toMatchObject({ code: 'confirm-mismatch' }));
  it('blocks stale or unknown auth time', () => {
    expect(evaluateConfirmation({ ...base, nowSeconds: 1000 + 301 })).toMatchObject({ code: 'recent-auth-required' });
    expect(evaluateConfirmation({ ...base, principal: { ...principal, authTime: undefined } })).toMatchObject({ code: 'recent-auth-required' });
  });
  it('delete in production needs super admin', () => {
    expect(evaluateConfirmation({ ...base, action: 'delete' })).toMatchObject({ code: 'super-admin-required' });
    expect(evaluateConfirmation({ ...base, action: 'delete', principal: { ...principal, roles: ['platform_super_admin'] } }).ok).toBe(true);
  });
});

describe('authenticate', () => {
  it('rejects malformed headers', () => {
    for (const h of [undefined, '', 'Basic abc', 'Bearer', 'Bearer a b']) expect(() => parseBearer(h)).toThrow(AuthError);
  });
  it('401 when verification fails (invalid, expired, revoked)', async () => {
    const bad = async (): Promise<DecodedToken> => { throw new Error('revoked'); };
    await expect(authenticate('Bearer abc', bad)).rejects.toMatchObject({ status: 401 });
  });
  it('403 for a valid token with only the business admin role', async () => {
    await expect(authenticate('Bearer abc', ok({ admin: true, roles: { admin: true, super_admin: true } }))).rejects.toMatchObject({ status: 403 });
  });
  it('returns platform roles from verified claims', async () => {
    const p = await authenticate('Bearer abc', ok({ platform: { v: 1, roles: ['auditor'] }, auth_time: 5 }));
    expect(p).toEqual({ uid: 'u1', roles: ['auditor'], authTime: 5 });
  });
});
