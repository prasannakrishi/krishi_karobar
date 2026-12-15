import type { PlatformRole } from './claims';
import { InvalidTargetError, parseTarget } from './target';

export const RESOURCES = [
  'database',
  'organizations',
  'users',
  'vehicles',
  'activities',
  'finance',
  'sync',
  'auditLogs',
  'systemLogs',
  'security',
  'configuration',
] as const;

export const ACTIONS = ['read', 'write', 'delete', 'export'] as const;

export type Resource = (typeof RESOURCES)[number];
export type Action = (typeof ACTIONS)[number];
export type Environment = 'development' | 'production';

/** Anything other than an explicit "development" is production (most restrictive). */
export function parseEnvironment(value: string | undefined): Environment {
  return value?.trim().toLowerCase() === 'development' ? 'development' : 'production';
}

type Grant = {
  resource: Resource | '*';
  actions: readonly (Action | '*')[];
  /** "*" = everything, or a path prefix such as "vehicles/*". */
  scope: string;
  /** Grant only applies outside production. */
  nonProductionOnly?: true;
};

const READ_ONLY: readonly Action[] = ['read'];
const ALL: readonly (Action | '*')[] = ['*'];

/** Least-privilege role matrix. See docs/architecture/ADMIN_BACKEND_SECURITY_DESIGN.md section 5. */
export const ROLE_GRANTS: Record<PlatformRole, readonly Grant[]> = {
  platform_super_admin: [{ resource: '*', actions: ALL, scope: '*' }],

  platform_admin: [
    { resource: '*', actions: READ_ONLY, scope: '*' },
    ...(['organizations', 'users', 'vehicles', 'activities', 'configuration'] as const).map(
      (resource): Grant => ({ resource, actions: ['write', 'export'], scope: '*' }),
    ),
  ],

  database_manager: [{ resource: 'database', actions: ['read', 'write'], scope: '*' }],

  auditor: (['auditLogs', 'database', 'finance', 'security', 'sync', 'systemLogs'] as const).map(
    (resource): Grant => ({ resource, actions: READ_ONLY, scope: '*' }),
  ),

  support_operator: (['users', 'organizations', 'activities', 'vehicles', 'sync'] as const).map(
    (resource): Grant => ({ resource, actions: READ_ONLY, scope: '*' }),
  ),

  developer: [
    ...(['systemLogs', 'sync', 'configuration'] as const).map(
      (resource): Grant => ({ resource, actions: READ_ONLY, scope: '*' }),
    ),
    { resource: 'database', actions: READ_ONLY, scope: '*', nonProductionOnly: true },
  ],
};

/**
 * Roots that no explorer-style operation may touch, whatever the role:
 *  - authUsers: the business role mapping the RTDB rules rely on;
 *  - platform_audit_logs: readable only through the auditLogs endpoint, never writable;
 *  - platform_config: never writable through the API (e.g. the writes kill switch).
 */
const PROTECTED_ROOTS = {
  authUsers: 'all',
  platform_audit_logs: 'all',
  platform_config: 'mutations',
} as const;

export type PermissionRequest = { resource: Resource; action: Action; target?: string };

export type DenyCode = 'no-platform-role' | 'invalid-target' | 'protected-target' | 'not-granted';

export type Decision =
  | { allowed: true; via: PlatformRole }
  | { allowed: false; code: DenyCode; message: string };

const deny = (code: DenyCode, message: string): Decision => ({ allowed: false, code, message });

function scopeMatches(scope: string, segments: string[]): boolean {
  if (scope === '*') return true;

  const prefix = scope.replace(/\/\*$/, '').split('/');
  return prefix.length <= segments.length && prefix.every((part, i) => segments[i] === part);
}

function isProtected(request: PermissionRequest, segments: string[]): boolean {
  const root = segments[0];
  if (root === undefined) return false;

  const rule = PROTECTED_ROOTS[root as keyof typeof PROTECTED_ROOTS];
  if (rule === undefined) return false;

  // The dedicated audit endpoint may read the audit log.
  if (root === 'platform_audit_logs' && request.resource === 'auditLogs' && request.action === 'read') {
    return false;
  }

  return rule === 'all' || request.action === 'write' || request.action === 'delete' || request.action === 'export';
}

export function checkPermission(
  roles: readonly PlatformRole[],
  request: PermissionRequest,
  env: Environment,
): Decision {
  if (roles.length === 0) return deny('no-platform-role', 'No platform role.');

  let segments: string[];
  try {
    segments = parseTarget(request.target);
  } catch (error) {
    if (error instanceof InvalidTargetError) return deny('invalid-target', 'Invalid target.');
    throw error;
  }

  if (isProtected(request, segments)) {
    return deny('protected-target', 'This target is protected.');
  }

  for (const role of roles) {
    for (const grant of ROLE_GRANTS[role]) {
      if (grant.nonProductionOnly && env === 'production') continue;
      if (grant.resource !== '*' && grant.resource !== request.resource) continue;
      if (!grant.actions.includes('*') && !grant.actions.includes(request.action)) continue;
      if (!scopeMatches(grant.scope, segments)) continue;

      return { allowed: true, via: role };
    }
  }

  return deny('not-granted', 'Not permitted.');
}

/** Flattened "resource:action:scope" list for display (e.g. the admin UI). Advisory only. */
export function describeGrants(roles: readonly PlatformRole[], env: Environment): string[] {
  const out = new Set<string>();

  for (const role of roles) {
    for (const grant of ROLE_GRANTS[role]) {
      if (grant.nonProductionOnly && env === 'production') continue;
      for (const action of grant.actions) out.add(`${grant.resource}:${action}:${grant.scope}`);
    }
  }

  return [...out].sort();
}
