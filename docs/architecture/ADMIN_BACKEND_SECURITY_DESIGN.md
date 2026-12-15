# Admin backend security design (Cloud Functions)

Status: **revision 2: owner decisions applied, awaiting final review.**
Stage 6b (Database Explorer) is blocked until this revision is approved.
Revision 2 records the owner's decisions of 2026-12-15 (role matrix with
amendments, mandatory hard-deny list, soft/hard delete, audit anchor, App
Check, rate limits). The code in `functions/` still implements revision 1
primitives; the differences are listed in section 14 and are **not** changed
until this design is approved. Implementation: `functions/`.

## 1. Goals and non-goals

Goals

1. Only people holding a server-assigned platform role can use admin APIs.
2. Every request is authenticated and authorized on the server, every time.
3. Permissions are expressed as `resource : action : scope`, least privilege.
4. Every privileged operation leaves an append-only, tamper-evident record.
5. Production-impacting operations need extra confirmation.
6. Everything is testable with the Firebase Emulator Suite.

Non-goals (now): Database Explorer reads or writes, production access,
deployment, building App Check / rate-limit / anchor infrastructure (designed
here, not built).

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
- Revision 2 adds an optional `caps` array (for example `hardDelete`), assigned
  only by the provisioning procedure; unknown fields and capabilities are
  ignored (section 6.3).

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

## 5. Authorization model (approved baseline, revision 2)

Permission string: `resource:action:scope`.

- **resources:** `database`, `organizations`, `users`, `vehicles`, `activities`,
  `finance`, `sync`, `auditLogs`, `systemLogs`, `security`, `configuration`.
- **actions:** `read`, `write` (create/update), `softDelete`, `hardDelete`,
  `export`. Revision 1's single `delete` is split: `softDelete` is the
  ordinary delete; `hardDelete` is a separate capability (section 6.3).
- **scope:** `<environment>:<path-prefix>`, e.g. `development:*`,
  `production:vehicles/*`. Matching is by whole path segments after
  normalization; `..`, empty segments, `.`, `$`, `[`, `]`, `#` and control
  characters are rejected. **A bare `*` is never valid in production** (5.3).
- **environment:** `development` | `staging` | `production`. Unset or any
  other value is `production` (most restrictive).
- Access is evaluated on resource, action and scope together, never on role
  name alone. Unknown roles, resources, actions or scopes are denied.
- Business roles (`admin`, `super_admin`, ...) never grant any platform
  permission; platform decisions read only the verified `platform` claim.

### 5.1 Role matrix

| Role | Approved permissions |
|---|---|
| `platform_super_admin` | read / write / export across approved resources. `softDelete` by default. `hardDelete` only with the separate `hardDelete` capability (6.3). Bounded by the hard-deny list and the explorable-roots allowlist; **not** unrestricted database access. |
| `platform_admin` | read across approved resources; write and export only `organizations`, `users`, `vehicles`, `activities`, `configuration`. |
| `database_manager` | `database` read / write only within an explicitly authorized environment and scope. No `hardDelete`, no `export`. (`softDelete`: see open item 14.2.) |
| `auditor` | read-only: `auditLogs`, `database`, `finance`, `security`, `sync`, `systemLogs`. |
| `support_operator` | read-only: `users`, `organizations`, `activities`, `vehicles`, `sync`, **with sensitive fields masked** (5.4). |
| `developer` | read-only `systemLogs`, `sync`, `configuration` in `development` / `staging` only. **No production access of any kind** (database, configuration, logs, sync). |

"Approved resources" for the two top roles excludes the protected roots in
section 5.2 regardless of role.

### 5.2 Hard-deny list (mandatory, every role including `platform_super_admin`)

| Node / capability | Denied | Instead |
|---|---|---|
| `authUsers` | any direct read, write, delete or export through the Database Explorer | dedicated, authorized Firebase Auth admin operations (separately designed; none exist yet) |
| `platform_audit_logs` | generic writes, updates, deletes and generic export; records are append-only | read only through a dedicated authorized audit interface (`auditLogs:read`) |
| `platform_config` | generic writes, deletes, exports | dedicated backend operations for each configuration change; the security kill switch is never modifiable through generic explorer operations |
| platform role assignment | never a permission, never an endpoint | trusted provisioning procedures only (grant and revoke platform claims) |

Hard denies are evaluated before any grant, on the normalized path, so no
scope or role can override them. Hard delete additionally can never reach
authentication mappings, audit logs or protected configuration (6.3).

### 5.3 Production access policy

1. **Production write is denied by default.** It is allowed only when all
   hold: the role has an explicit `production:<scope>` grant; the scope is a
   concrete path prefix (no `*`); the writes kill switch is on; and the
   confirmation steps in section 6 pass.
2. **Production grants are explicit and scoped.** Production scopes are a
   reviewed allowlist in code (change = code review + deployment), not
   something a client or the explorer can edit.
3. **No role has unrestricted database access.** Even a super admin is limited
   by the hard-deny list, the explorable-roots allowlist (5.5), page-size and
   response-size caps, and rate limits (section 10).
4. **`developer` has no production access.** Role checks for `developer` ignore
   production scopes entirely.
5. Anything not explicitly granted is denied (fail closed).

### 5.4 Masking for `support_operator`

Responses to `support_operator` pass a server-side serializer that masks
sensitive fields by default (a field is masked unless on a reviewed
allowlist). The first masked-field list (phone numbers, addresses, national
IDs, payment amounts and references, GPS coordinates) is to be agreed with
the owner at the start of 6b. Masking is applied on the server; the client
never receives the original value.

### 5.5 Explorable roots allowlist (no unrestricted RTDB paths)

The explorer works from an allowlist of top-level roots, not a blocklist of
dangerous ones. Roots present in `firebase_rtdb.rules.json` today:
`activities`, `activity_locations`, `audit_logs`, `authUsers`, `customers`,
`expense_locations`, `expensecategories`, `expenses`, `notification_queue`,
`payments`, `sequences`, `services`, `users`, `vehicles`. Proposed mapping of
root -> resource (to confirm in 6b): `vehicles`->vehicles,
`activities`/`activity_locations`->activities, `customers`/`users`->users,
`payments`/`expenses`/`expense_locations`/`expensecategories`->finance,
`services`/`sequences`/`notification_queue`->database, `audit_logs` (the
business audit log)->auditLogs. `authUsers` is excluded entirely (5.2). A
root not on the list is unreachable until someone adds it deliberately.

## 6. Privileged operation envelope (future, writes not implemented)

```json
{ "operation": "database.write", "target": "vehicles/abc123",
  "reason": "Correct duplicated registration number (ticket 1234)",
  "confirm": "vehicles/abc123", "payload": { } }
```

Pipeline: authenticate -> App Check -> rate limit -> authorize -> production
confirmation -> validate payload and capture the *before* value -> dry-run
diff -> apply with a precondition (transaction / matching `updatedAt`) ->
audit result.

### 6.1 Production confirmation (`environment = production`)

1. `reason` of at least 10 characters (required in every environment);
2. `confirm` equals the normalized target exactly (typed confirmation);
3. `auth_time` within 5 minutes (fresh OTP sign-in);
4. the writes kill switch `platform_config/explorerWritesEnabled` is `true`
   (default off; changed only by a dedicated backend operation, never by the
   explorer);
5. the explicit scoped production grant from 5.3.

Fail closed: if the audit "started" entry cannot be appended, the operation
is refused.

### 6.2 Soft delete (the default delete)

- Requires `softDelete` permission, a reason and confirmation (6.1 in
  production).
- Does not remove the record. It marks it deleted and records who, when, why
  and the operation id, keeping the original data and every reference to it.
- The app already marks deletions with `isDeleted: true` (for example vehicles
  also get `status: inactive`), and local records carry `deletedAt`. The
  platform soft delete follows that convention plus a `platformDeletion`
  metadata object (`at`, `by`, `reason`, `operationId`), and a `restore`
  operation (a `write`) reverses it. The exact fields per collection are
  confirmed against the real schemas in 6b before any code is written.
- Existing business delete flows are **not** changed and are never silently
  turned into hard deletes.

### 6.3 Hard delete (separate privileged operation)

- Not part of the ordinary `delete`/`softDelete` permission. Needs the explicit
  `hardDelete` capability, carried as an additive field of the platform claim
  (`{"v":1,"roles":[...],"caps":["hardDelete"]}`; unknown fields ignored, the
  field is assigned only by the trusted provisioning procedure) and is intended
  for explicitly authorized `platform_super_admin` operations only.
- Needs everything in 6.1 **plus** a strong confirmation: a two-step flow
  (request returns a short-lived, single-use challenge bound to uid, target
  and before-hash; execute must echo it with the typed target), and a
  `reason` of at least 30 characters.
- Refused outright for authentication mappings, audit logs and protected
  configuration, and for any collection on a retention list (financial
  records such as `payments`, `expenses`, plus legal-retention data). The
  retention list is owner-approved in 6b and defaults to "retain".
- Always writes an audit record that stores the before-hash (not the value).

## 7. Audit log

- Location: a dedicated platform node (`platform_audit_logs`), separate from
  the business `audit_logs`. Client rules deny all reads and writes; only
  functions (Admin SDK) append, and reads go through the dedicated authorized
  audit interface.
- The code exposes **append only**: no update or delete API exists.
- Entry fields: `seq`, `at` (server time), `operationId`, `phase`
  (`started` | `succeeded` | `failed` | `denied`), `actor` (`uid`, platform
  roles, sign-in provider), `permission`, `target`, `reason`, `environment`,
  `beforeHash` / `afterHash` (hashes, not values), `requestId`, `prevHash`,
  `hash`. Denied attempts are logged as `denied` entries too.
- **Hash chain:** `hash = SHA-256(canonical entry including seq and
  prevHash)`; the first entry's `prevHash` is 64 zeros.

### 7.1 How verification detects tampering

`verifyChain` walks entries in order, recomputing each hash and checking
`seq` and `prevHash`:

| Tamper | Detected by |
|---|---|
| Entry modified | recomputed hash differs from the stored hash |
| Entry reordered | `seq` or `prevHash` link breaks at the first moved entry |
| Entry deleted from the middle | `seq` gap and `prevHash` mismatch at the next entry |
| Whole chain rewritten consistently (attacker recomputes every hash) | **not** detectable by the chain alone; caught by anchors below |
| Tail truncated (newest entries removed) | **not** detectable by the chain alone; caught by anchors up to the last anchor |

The chain is tamper-evident, not tamper-proof: the Admin SDK bypasses
database rules, so append-only is enforced by code and access control. The
anchor closes the remaining gaps.

### 7.2 Anchor architecture (approved)

- A **dedicated Cloud Storage bucket** holds chain-head anchors, separate from
  all other buckets. Bucket settings: uniform bucket-level access, public
  access prevention enforced, object versioning on, and a **retention policy**
  (period to be set by the owner; locking it is irreversible and is therefore
  a deliberate, separately approved step; nothing is locked by this work).
- **IAM, least privilege:** one dedicated service account (`audit-anchor-writer`)
  has create-only access (`storage.objects.create`, no delete, no overwrite);
  a separate verifier account has read/list only; no human and no
  general-purpose Functions service account may delete objects or change the
  retention policy; bucket-admin is held by a separate owner-controlled
  identity.
- **Anchor object:** `anchors/<chainId>/<seq zero-padded>.json` containing
  `{ chainId, seq, hash, at }`, written with `ifGenerationMatch=0`
  (create-only: an existing object can never be replaced). An anchor is
  written every N entries or T minutes, whichever comes first (proposed:
  100 entries / 10 minutes), and before any production privileged operation
  is acknowledged.
- **Anchor verification (`verifyAgainstAnchors`):** for every anchor, the
  chain must contain an entry at that `seq` with exactly that hash; the chain
  must be at least as long as the newest anchor. This detects modified,
  reordered, deleted and fully-rewritten history up to the newest anchor. A
  missing anchor object is itself an alarm (retention protection is what
  stops its deletion).
- **Remaining window:** entries newer than the newest anchor can be truncated
  undetected until the next anchor; the interval above bounds it, and anchoring
  before production operations closes it for those.
- Verification runs on a schedule and on demand through the audit interface;
  a failure raises an alert and sets the kill switch off via a dedicated
  backend path (never the explorer).
- Emulator/development uses an in-memory or local-file anchor store behind the
  same interface; no real bucket is created or touched by this work.

## 8. Database Explorer API (planned surface)

Read-only first: shallow list of children, get node (size-capped), bounded
search, pagination, breadcrumbs, JSON view. Targets pass the section-5
validator, the hard-deny list (5.2) and the roots allowlist (5.5); responses
are masked per 5.4 and never include `authUsers` data. Responses never include `authUsers` role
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
- `APP_ENV` (`development` | `staging` | `production`); anything else, or
  unset, is treated as **production** (most restrictive). Revision 1 code knows
  only `development` and `production` (section 15).

## 10. HTTP surface, App Check and rate limits

- Origins come from `ADMIN_ALLOWED_ORIGINS` (comma-separated, exact match, no
  wildcards). Unlisted origins get no CORS headers.
- Only `GET`/`POST`/`OPTIONS`; JSON only; request body size capped.

### 10.1 App Check (approved)

- **Production privileged endpoints enforce App Check**: the function verifies
  the `X-Firebase-AppCheck` token with the Admin SDK, with replay protection
  (`consume`) on mutating operations. Missing or invalid -> `401`.
- Whether enforcement applies is decided **only** by the deployment
  environment (`APP_ENV`, unknown = production), never by a header or a query
  parameter, so a caller cannot opt out.
- Development and the emulator use a debug provider / skip enforcement,
  controlled by the emulator environment, never in production.
- App Check proves the request comes from the genuine app; it is
  defence-in-depth and never replaces the ID-token and permission checks.

### 10.2 Rate limits (approved; server-side only)

- Enforced in the function, keyed by uid and by client IP, using a
  server-only counter store (a platform node no client rule can touch, updated
  in transactions). Client-side throttling is a convenience and is never
  relied on.
- **Fail closed:** if the limiter store is unavailable, privileged operations
  are refused.
- Rejected, denied and failed-auth requests count toward the limit.
- Proposed starting limits (owner to adjust): explorer reads 60/min/uid with a
  page size of at most 100 nodes and a response cap of about 1 MB; other
  reads 120/min/uid; mutations 10/min/uid; `hardDelete` 3/hour/uid;
  `platformWhoAmI` 30/min/uid; repeated authentication failures 10 per
  15 minutes per IP, then `429` with `Retry-After`.
- Edge protection (Cloud Armor or API Gateway) can be added in front for
  volumetric abuse; it complements, and does not replace, these limits.

## 11. Threat model (summary)

| Threat | Mitigation |
|---|---|
| Forged or stolen ID token | Signature + revocation check, short life, recent sign-in for sensitive ops |
| Client sets its own claims | Impossible client-side; claims only via Admin SDK provisioning |
| Business admin escalates to platform | Platform decisions read only the `platform` claim; test-enforced |
| Stale claims after revocation | Revoke refresh tokens + `checkRevoked`; fresh `auth_time` for writes |
| Path traversal / confused deputy via target | Segment validator, hard-deny list, scope matching on normalized path |
| Silent data change | Audit start entry required first; before/after hashes |
| Audit tampering | Hash chain; append-only code; retention-locked anchor bucket (7.2) |
| Accidental production change | Production write denied by default, scoped grants, reason, typed confirm, fresh auth, kill switch, soft delete as the default |
| Irreversible data loss | Hard delete is a separate capability with two-step challenge, retention list, audit |
| PII exposure to support staff | Server-side masking (5.4) |
| XSS in the JSON editor | Render as text only (UI stage); no HTML evaluation of data |
| Abuse / DoS / scraping | Size caps, App Check, server-side rate limits (section 10) |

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

## 13. Decisions recorded (2026-12-15)

| # | Topic | Decision |
|---|---|---|
| 1 | Role matrix | Approved with amendments (5.1) |
| 2 | Hard-deny list | Mandatory for every role (5.2) |
| 3 | `developer` in production | Denied; development/staging only |
| 4 | Delete semantics | Soft delete default; separate `hardDelete` capability (6.2, 6.3) |
| 5 | Audit anchor | Dedicated protected bucket, restricted IAM, retention (7.2) |
| 6 | App Check, rate limits | Enforce App Check in production; server-side rate limits (10) |

## 14. Open items for the final review

1. **Production scopes:** which concrete `production:<path>` grants, if any, do
   `platform_admin` and `database_manager` get at first? Proposal: none, so
   production stays read-only until a specific need is approved.
2. **`database_manager` and `softDelete`:** "no hard delete" was approved; I
   read it as allowing `softDelete` in the authorized scope only. Confirm.
3. **Staging:** `staging` is introduced as an environment between development
   and production. Confirm it exists as a separate Firebase project/emulator
   setup, or drop it.
4. **Masked-field list** for `support_operator` (5.4) and the **explorable
   roots mapping** (5.5).
5. **Retention list** for hard delete (6.3) and the **retention period** of the
   anchor bucket (7.2). Locking the bucket policy is irreversible and will
   not be done without separate approval.
6. Rate-limit numbers (10.2) and the anchor cadence (7.2).
7. Soft-delete field names per collection (6.2), checked against live schemas.

## 15. Implementation delta (code in `functions/` vs this revision)

Not changed yet, by instruction, until this revision is approved:

- actions: `delete` -> `softDelete` + `hardDelete`; `caps` field in claims;
- environments: add `staging`; scopes become `<environment>:<prefix>`; reject
  bare `*` in production; production grants allowlist;
- `developer`: remove production configuration (it currently reads
  `configuration` in production) and all other production access;
- `platform_super_admin`: remove blanket `*` grants in favour of approved
  resources, bounded by the roots allowlist;
- `support_operator`: masking serializer; `database_manager`: scoped grants;
- production confirmation: `delete`-needs-super-admin rule is replaced by the
  `hardDelete` capability and two-step challenge;
- new: App Check verification, server-side rate limiter, anchor store
  interface, `verifyAgainstAnchors`;
- the Flutter client role table (`kPlatformReadableResources`) and its parity
  test change with the matrix (`developer` loses `configuration`).

Until then the current tests describe revision 1 and must not be read as
verifying this revision.
