# Admin backend security design (Cloud Functions)

Status: **design + verified primitives** (Stage 6a). No Database Explorer
operation exists yet; none that writes will be added until this document is
reviewed and approved. Implementation: `functions/`.

## 1. Goals and non-goals

Goals

1. Only people holding a server-assigned platform role can use admin APIs.
2. Every request is authenticated and authorized on the server, every time.
3. Permissions are expressed as `resource : action : scope`, least privilege.
4. Every privileged operation leaves an append-only, tamper-evident record.
5. Production-impacting operations need extra confirmation.
6. Everything is testable with the Firebase Emulator Suite.

Non-goals (now): Database Explorer reads or writes, production access,
deployment, App Check enforcement, rate-limit infrastructure.

## 2. Trust boundaries

```
 Browser (admin Flutter Web)          UNTRUSTED: can send anything
        |  HTTPS, Authorization: Bearer <Firebase ID token>
        v
 Cloud Function (functions/)          TRUSTED: the only place privileged logic runs
   1 authenticate  -> verifyIdToken(token, checkRevoked)
   2 authorize     -> platform claim -> resource:action:scope
   3 confirm       -> production safeguards, reason, fresh sign-in
   4 audit(start)  -> append-only entry (abort if it fails)
   5 execute       -> Admin SDK
   6 audit(result) -> append-only entry
        |  Admin SDK (service account, never leaves Google infrastructure)
        v
 RTDB                                 client rules deny all access to platform nodes
```

The admin client never holds a privileged credential and never talks to RTDB
for platform data. Firebase web config values are public identifiers, not
secrets, and grant no privilege.

## 3. Identity and token verification

- Sign-in stays Firebase phone auth (unchanged).
- Requests carry `Authorization: Bearer <ID token>`. Cookies are not used, so
  CSRF does not apply; origins are still allow-listed (section 10).
- The function calls `verifyIdToken(token, true)`: signature, audience,
  issuer, expiry **and revocation** are checked.
- Claims are read only from the verified token, never from the request body,
  headers or query.
- Failures map to fixed responses: no/malformed header or invalid token ->
  `401`; valid user without a platform role or without the permission ->
  `403`. Tokens are never logged.

## 4. Platform claims

Single namespaced custom claim, independent of business roles:

```json
{ "platform": { "v": 1, "roles": ["database_manager", "auditor"] } }
```

- Unknown roles, wrong types or an unknown version are ignored (fail closed:
  no roles).
- The business roles under `authUsers/{uid}/roles` and the profile roles in
  `users/{id}` are **never** read for platform decisions. A test asserts that a
  token with `admin: true` / business-looking claims gets no platform access.
- Claims size is limited by Firebase (1000 bytes); six short role names fit.

### Assignment and revocation

- Only a trusted server-side process can set claims
  (`functions/scripts/provision-platform-claims.ts`, Admin SDK, run by an
  operator). There is **no HTTP endpoint** for it. A client cannot modify its
  own claims: Firebase rejects client-side claim changes by design.
- The script refuses to run unless `FIREBASE_AUTH_EMULATOR_HOST` is set, so it
  cannot touch a real project by accident. Production provisioning needs its
  own reviewed operations procedure (out of scope; not implemented).
- Revoking = set an empty role list **and** `revokeRefreshTokens(uid)`.
- Propagation: an issued ID token carries old claims for up to ~1 hour.
  Therefore sensitive operations use `checkRevoked = true` and require
  `auth_time` within 5 minutes (re-authentication with a fresh OTP).

## 5. Authorization model

Permission string: `resource:action:scope`.

- **resources:** `database`, `organizations`, `users`, `vehicles`, `activities`,
  `finance`, `sync`, `auditLogs`, `systemLogs`, `security`, `configuration`.
- **actions:** `read`, `write` (create/update), `delete`, `export`.
- **scope:** `*` (all), or a path/namespace prefix such as `vehicles/*`.
  Matching is by whole path segments after normalization; `..`, empty
  segments, `.`, `$`, `[`, `]`, `#` and control characters are rejected, which
  blocks path-traversal-style targets.

Role grants (least privilege; `ro` = read only):

| Role | Grants |
|---|---|
| `platform_super_admin` | read/write/delete/export on all resources |
| `platform_admin` | read all; write organizations, users, vehicles, activities, configuration; export those |
| `database_manager` | `database` read + write on `*` (no delete) |
| `auditor` | read-only on auditLogs, database, finance, security, sync, systemLogs |
| `support_operator` | read-only on users, organizations, activities, vehicles, sync |
| `developer` | read-only on systemLogs, sync, configuration; `database` read **only when not production** |

Hard denies (apply to every role, including super admin, for write/delete via
the explorer): `authUsers` (business role mapping) and the platform audit and
config nodes. Business-role changes keep using the existing, audited
business flows.

Platform-role assignment is deliberately **not** a grantable permission.

## 6. Privileged operation envelope (future, writes not implemented)

```json
{ "operation": "database.write", "target": "vehicles/abc123",
  "reason": "Correct duplicated registration number (ticket 1234)",
  "confirm": "vehicles/abc123", "payload": { } }
```

Pipeline: authenticate -> authorize -> production confirmation -> validate
payload and capture the *before* value -> dry-run diff -> apply with a
precondition (transaction / matching `updatedAt`) -> audit result.

Production confirmation (`environment = production`, the default when unset):

1. `reason` of at least 10 characters;
2. `confirm` equals the target exactly (typed confirmation);
3. `auth_time` within 5 minutes;
4. `delete` additionally requires `platform_super_admin`;
5. writes are blocked entirely while the kill switch
   (`platform_config/explorerWritesEnabled`) is not `true`, default off.

Fail closed: if the audit "start" entry cannot be appended, the operation is
refused.

## 7. Audit log

- Location: a dedicated platform node (`platform_audit_logs`), separate from
  the business `audit_logs`. Client rules deny all reads and writes; only
  functions (Admin SDK) append, and reads go through an authorized `auditLogs:read`
  endpoint.
- The code exposes **append only**: no update or delete API exists.
- Entry fields: `seq`, `at` (server time), `operationId`, `phase`
  (`started` | `succeeded` | `failed` | `denied`), `actor` (`uid`, platform
  roles, sign-in provider), `permission`, `target`, `reason`, `environment`,
  `beforeHash` / `afterHash` (hashes, not values, so secrets are not copied
  into logs), `requestId`, `prevHash`, `hash`.
- **Tamper evidence:** `hash = SHA-256(canonical entry + prevHash)`, forming a
  chain; `verifyChain` detects edits, reordering and deletions in the middle.
- Honest limits: the Admin SDK bypasses rules, so append-only is enforced by
  code and access control, not by the database. A compromised function could
  write bad entries, and tail truncation is only detectable against an
  external anchor. Planned mitigation (needs approval): export the chain head
  periodically to write-once storage (bucket with retention lock).
- Denied attempts are logged as `denied` entries, too.

## 8. Database Explorer API (planned surface)

Read-only first: shallow list of children, get node (size-capped), bounded
search, pagination, breadcrumbs, JSON view. Targets pass the section-5
validator and the hard-deny list. Responses never include `authUsers` role
data. Writes (create/update/delete with before/after preview) come only after
this design is approved and the authorization and audit code is verified in
the emulator.

## 9. Secrets and environments

- No credentials, service-account keys or `.env` files are committed
  (`functions/.gitignore`; a test scans the tree for key material).
- Deployed functions use the project's default service account; no key file is
  ever downloaded.
- Local work uses the Emulator Suite with the demo project id
  `demo-krishi-karobar`. Demo projects cannot reach real Firebase resources.
- `APP_ENV` (`development` | `production`); anything else, or unset, is treated
  as **production** (most restrictive).

## 10. HTTP surface

- Origins come from `ADMIN_ALLOWED_ORIGINS` (comma-separated, exact match, no
  wildcards). Unlisted origins get no CORS headers.
- Only `GET`/`POST`/`OPTIONS`; JSON only; request body size capped.
- Planned, needs approval: Firebase App Check, per-user rate limiting.

## 11. Threat model (summary)

| Threat | Mitigation |
|---|---|
| Forged or stolen ID token | Signature + revocation check, short life, recent sign-in for sensitive ops |
| Client sets its own claims | Impossible client-side; claims only via Admin SDK provisioning |
| Business admin escalates to platform | Platform decisions read only the `platform` claim; test-enforced |
| Stale claims after revocation | Revoke refresh tokens + `checkRevoked`; fresh `auth_time` for writes |
| Path traversal / confused deputy via target | Segment validator, hard-deny list, scope matching on normalized path |
| Silent data change | Audit start entry required first; before/after hashes |
| Audit tampering | Hash chain; code is append-only; external anchor planned |
| Accidental production change | Reason, typed confirm, fresh auth, super-admin for delete, kill switch |
| XSS in the JSON editor | Render as text only (UI stage); no HTML evaluation of data |
| Abuse / DoS | Size caps now; App Check + rate limits planned |

## 12. Emulator-only testing

```bash
cd functions
npm install
npm run verify            # lint + typecheck + unit tests + build (no network)
# Emulator Suite (needs Java + firebase-tools; not run by the author):
npx firebase-tools@latest emulators:start --only auth,functions,database
```

Verified by the author in a sandbox without emulator binaries: all pure logic
(claims parsing, permission matrix, production confirmation, token
authentication with an injected verifier, audit hash chain, provisioning
validation) and the static emulator configuration. **Not** verified: running
the emulators, the Admin SDK `verifyIdToken` against the Auth emulator, and the
RTDB-backed audit store. These need a machine with Java and the Firebase CLI
and are the first items of Stage 6b.

## 13. Decisions needed before Stage 6b

1. Accept the role/permission matrix in section 5 (or amend it).
2. Hard-deny list for explorer writes (section 5).
3. `developer` may read production? (proposal: no).
4. Delete semantics: hard delete by super admin only, or soft delete.
5. Audit anchor: approve a retention-locked bucket export.
6. Approve App Check and the rate-limit plan.
