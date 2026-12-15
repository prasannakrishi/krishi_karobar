# Stage 4 Audit Report — Sync Reliability

**Status:** Stage 4 implementation is merged into `phase-1`.  
**Integration commit:** `cc45b800bb7e76e0c807eeb902aac058fd4da66f` (2026-12-07).  
**Current branch baseline:** `phase-1` @ `f1eb5080ba213c7938f12ef215b36baa253bb521`.  
**Updated:** 2026-12-15.

## 1. Audit findings and implemented corrections

| # | Earlier risk | Stage 4 behavior |
|---|---|---|
| 1 | Concurrent workers could claim the same queue entry | Guarded claim with lease; active claim prevents duplicate processing |
| 2 | Late status writes could reopen a conflict | Queue transition guards prevent retry/failed/blocked transitions from overriding conflict state |
| 3 | Worker interruption could leave entries syncing | Stale-lease recovery runs at sync start |
| 4 | Failed entries retried automatically forever | Permanent failures require manual retry |
| 5 | All non-permission errors were treated alike | Error classifier distinguishes transient, permanent, and pause-run failures |
| 6 | Children could proceed after parent failure | Dependency ranking and blockedBy prevent dependent writes until parent recovers |
| 7 | Lost acknowledgement could cause false ID conflict | Sent-payload history recognizes the operation's earlier write |
| 8 | Update/delete races could silently lose another device's changes | Explicit update-vs-delete and delete-vs-update conflict handling retains remote data |
| 9 | Conflict resolution only reset queue state | Keep Local / Keep Server paths are role/workspace checked |
| 10 | Online retry waited for another connectivity event | Backoff retry scheduling triggers when eligible |
| 11 | Account/workspace could change during a sync pass | Scope is rechecked before processing each entry |

## 2. Shutdown and ID-collision hardening

Follow-up Stage 4 fixes:
- Notifier publication is guarded after disposal.
- Stop/dispose is idempotent and settles or releases in-flight claims safely.
- ID-collision conflicts retain both local and remote copies.
- Conflict records are workspace-scoped.
- Tombstones remain until deletion completion.
- Existing model IDs/uIds and Activity UID generation remain unchanged.

## 3. Verification boundary

The Stage 4 source and tests were merged, but this audit does not claim a current runtime pass. Earlier branch reports explicitly recorded that Flutter/Dart commands were unavailable in the authoring environment. Re-run the full test suite and Android/Web builds on the current `phase-1` head before release.

## 4. Follow-up tests

- Simultaneous claims and stale lease recovery.
- Permanent vs transient vs pause-run error handling.
- Parent failure and recovery.
- Lost acknowledgement followed by local edit.
- Update/update, update/delete, delete/update, and ID collision.
- Stop/dispose during an in-flight remote write.
- Workspace switch/logout while a run is active.
- Real Web multi-tab races and real Firebase rule behavior.
