/**
 * Targets are RTDB-style paths ("vehicles/abc123"). They come from the client,
 * so they are validated and normalized before any permission decision.
 */

const MAX_LENGTH = 512;
const MAX_SEGMENTS = 16;
// RTDB forbids . $ # [ ] / in keys; control characters are never legitimate.
// eslint-disable-next-line no-control-regex
const FORBIDDEN = /[.$#[\]\u0000-\u001f\u007f]/;

export class InvalidTargetError extends Error {
  constructor(message = 'invalid target') {
    super(message);
    this.name = 'InvalidTargetError';
  }
}

/** Returns the path segments, or throws InvalidTargetError. "" and "/" mean the root. */
export function parseTarget(target: string | undefined): string[] {
  if (target === undefined) return [];
  if (typeof target !== 'string' || target.length > MAX_LENGTH) throw new InvalidTargetError();

  const trimmed = target.replace(/^\/+|\/+$/g, '');
  if (trimmed === '') return [];

  const segments = trimmed.split('/');
  if (segments.length > MAX_SEGMENTS) throw new InvalidTargetError();

  for (const segment of segments) {
    if (segment === '' || FORBIDDEN.test(segment)) throw new InvalidTargetError();
  }

  return segments;
}

/** Canonical string form, used for typed confirmation and audit entries. */
export function normalizeTarget(target: string | undefined): string {
  return parseTarget(target).join('/');
}
