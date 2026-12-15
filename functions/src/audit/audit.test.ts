import { describe, expect, it } from 'vitest';
import { GENESIS_HASH, InMemoryAuditStore, verifyChain, type AuditInput } from './audit';

const input = (n: number): AuditInput => ({ actorUid: 'u', roles: ['auditor'], action: 'read', resource: 'database',
  target: `vehicles/${n}`, outcome: 'allowed', environment: 'development', requestId: `r${n}`, at: 1000 + n });

describe('audit chain', () => {
  it('links entries from genesis and verifies', async () => {
    const s = new InMemoryAuditStore();
    const a = await s.append(input(1)); const b = await s.append(input(2));
    expect(a.prevHash).toBe(GENESIS_HASH); expect(b.prevHash).toBe(a.hash); expect(b.seq).toBe(2);
    expect(verifyChain(await s.list())).toEqual({ valid: true });
  });
  it('detects edits, deletions and reordering', async () => {
    const s = new InMemoryAuditStore();
    for (const n of [1, 2, 3]) await s.append(input(n));
    const e = [...(await s.list())];
    expect(verifyChain([{ ...e[1]!, outcome: 'denied' }, e[2]!])).toMatchObject({ valid: false });
    expect(verifyChain([e[0]!, { ...e[1]!, actorUid: 'x' }, e[2]!])).toEqual({ valid: false, brokenAtSeq: 2 });
    expect(verifyChain([e[0]!, e[2]!])).toEqual({ valid: false, brokenAtSeq: 3 });
    expect(verifyChain([e[1]!, e[0]!, e[2]!]).valid).toBe(false);
  });
  it('entries are frozen and the store has no mutation API', async () => {
    const s = new InMemoryAuditStore();
    const a = await s.append(input(1));
    expect(Object.isFrozen((await s.list())[0])).toBe(true);
    expect(() => { (a as { hash: string }).hash = 'x'; }).toThrow(TypeError); // frozen in strict mode
    expect(Object.keys(Object.getPrototypeOf(s)).concat(Object.getOwnPropertyNames(Object.getPrototypeOf(s)))).not.toEqual(expect.arrayContaining(['update', 'delete', 'remove']));
  });
});
