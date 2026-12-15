import { createHash } from 'node:crypto';

export const GENESIS_HASH = '0'.repeat(64);

export type AuditInput = {
  actorUid: string;
  roles: readonly string[];
  action: string;
  resource: string;
  target: string;
  outcome: 'allowed' | 'denied' | 'error';
  reason?: string;
  environment: 'development' | 'production';
  requestId: string;
  at: number;
};

export type AuditEntry = AuditInput & { seq: number; prevHash: string; hash: string };

/** Key-sorted JSON so the hash does not depend on property order. */
function canonical(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonical).join(',')}]`;
  if (value !== null && typeof value === 'object') {
    const entries = Object.entries(value as Record<string, unknown>)
      .filter(([, v]) => v !== undefined)
      .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
    return `{${entries.map(([k, v]) => `${JSON.stringify(k)}:${canonical(v)}`).join(',')}}`;
  }
  return JSON.stringify(value);
}

export function hashEntry(input: AuditInput, seq: number, prevHash: string): string {
  return createHash('sha256').update(canonical({ ...input, seq, prevHash })).digest('hex');
}

export function buildEntry(input: AuditInput, previous: AuditEntry | undefined): AuditEntry {
  const seq = previous ? previous.seq + 1 : 1;
  const prevHash = previous ? previous.hash : GENESIS_HASH;
  return { ...input, seq, prevHash, hash: hashEntry(input, seq, prevHash) };
}

export type ChainResult = { valid: true } | { valid: false; brokenAtSeq: number };

export function verifyChain(entries: readonly AuditEntry[]): ChainResult {
  let prevHash = GENESIS_HASH;
  let expectedSeq = 1;

  for (const entry of entries) {
    const { seq, prevHash: storedPrev, hash, ...rest } = entry;
    if (seq !== expectedSeq || storedPrev !== prevHash || hash !== hashEntry(rest, seq, prevHash)) {
      return { valid: false, brokenAtSeq: entry.seq };
    }
    prevHash = hash;
    expectedSeq += 1;
  }

  return { valid: true };
}

/** Append-only by construction: no update or delete method exists. */
export interface AuditStore {
  append(input: AuditInput): Promise<AuditEntry>;
  list(): Promise<readonly AuditEntry[]>;
}

/** In-memory store used by tests and emulator experiments. */
export class InMemoryAuditStore implements AuditStore {
  private readonly entries: AuditEntry[] = [];

  async append(input: AuditInput): Promise<AuditEntry> {
    const entry = buildEntry(input, this.entries.at(-1));
    this.entries.push(Object.freeze(entry));
    return entry;
  }

  async list(): Promise<readonly AuditEntry[]> {
    return [...this.entries];
  }
}
