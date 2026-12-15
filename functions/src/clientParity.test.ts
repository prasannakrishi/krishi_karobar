import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { PLATFORM_CLAIM_KEY, PLATFORM_CLAIM_VERSION, PLATFORM_ROLES } from './auth/claims';
import { ROLE_GRANTS, RESOURCES } from './auth/permissions';

/**
 * The Flutter Admin Portal keeps a copy of "which resources can each role
 * read" only to choose sidebar entries. This test keeps that copy honest by
 * comparing it with the server's matrix (production view).
 */
const dart = readFileSync(join(__dirname, '../../lib/portal/admin/platform_access.dart'), 'utf8');

function dartTable(): Record<string, string[]> {
  const block = /kPlatformReadableResources = \{([\s\S]*?)\n\};/.exec(dart)?.[1] ?? '';
  const out: Record<string, string[]> = {};
  for (const m of block.matchAll(/'(\w+)':\s*\[([^\]]*)\]/g)) {
    out[m[1]!] = [...m[2]!.matchAll(/'(\w+)'/g)].map((x) => x[1]!).sort();
  }
  return out;
}

function serverReadable(role: (typeof PLATFORM_ROLES)[number]): string[] {
  const set = new Set<string>();
  for (const g of ROLE_GRANTS[role]) {
    if (g.nonProductionOnly) continue;
    if (!g.actions.includes('read') && !g.actions.includes('*')) continue;
    for (const r of g.resource === '*' ? RESOURCES : [g.resource]) set.add(r);
  }
  return [...set].sort();
}

describe('Flutter client role table parity', () => {
  it('lists exactly the server platform roles', () => {
    const roles = /kPlatformRoles = \[([^\]]*)\]/.exec(dart)?.[1] ?? '';
    expect([...roles.matchAll(/'(\w+)'/g)].map((m) => m[1]).sort()).toEqual([...PLATFORM_ROLES].sort());
  });
  it('uses the same claim key and version', () => {
    expect(dart).toContain(`kPlatformClaimKey = '${PLATFORM_CLAIM_KEY}'`);
    expect(dart).toContain(`kPlatformClaimVersion = ${PLATFORM_CLAIM_VERSION}`);
  });
  it.each(PLATFORM_ROLES)('readable resources match for %s', (role) => {
    expect(dartTable()[role]).toEqual(serverReadable(role));
  });
  it('never references business roles for platform decisions', () => {
    const code = dart.replace(/\/\/.*$/gm, '');
    expect(code).not.toMatch(/(?<![a-z_])(super_)?admin'|loginUser|Authz|UserRoles/);
  });
});
