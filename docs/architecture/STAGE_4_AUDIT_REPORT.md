# Stage 4 Audit Report - Sync Reliability

Base: `phase-1` @ `9a5d6c0` (Stage 3 merged). Source-level audit; Flutter was not available, so nothing here was observed at runtime.

| # | Finding in Stage 3 code | Risk | Stage 4 change |
|---|---|---|---|
| 1 | `markSyncing` unconditional; no claim check | Two runs/tabs could process one entry | Guarded claim with lease; returns `false` if another live claim exists or entry is `conflict` |
| 2 | Queue status writes unguarded | Late failure/retry could reopen a `conflict` entry | `QueueTransitions` + `_notConflicted` guard on retry/failed/blocked |
| 3 | Only startup `resetSyncingToPending` | Worker dying mid-run left `syncing` forever while app stayed open | `resetStaleSyncing(lease)` at every run start |
| 4 | `nextRunnable` returned `failed` entries | Permanent failures retried automatically forever | `failed` only runs on manual sync |
| 5 | Every non-permission error retried; category fixed to `network`/`unknown` | Wrong diagnostics; auth errors burned attempts | `SyncErrorClassifier`: transient / permanent / pause-run; real category persisted |
| 6 | Parent wait used `markRetryLater` (spent attempts) and let child run after a *failed* parent | Child failed because of parent; incorrect order | Entries ordered by `dependencyRank`; `markBlocked` with `blockedBy`; no attempt spent; failed/conflicted parent blocks child; cycle detection |
| 7 | `alreadyExists` + differing data => `idConflict` | Lost ack followed by a local edit became a false conflict | `sentPayloads` history recognises own earlier write, then updates |
| 8 | Update with missing server record raised generic `dataConflict`; delete ignored server edits | Silent loss of another device's edit | `updateVsDelete`, `deleteVsUpdate`; conflict stores `remoteData` |
| 9 | `resolveConflict` only reset to pending, no auth, no remote state | `keep_server` did nothing; no role check | Real keep-local / keep-server / merge handling, `_requireWorkspace(writeType)` |
| 10 | No automatic retry after backoff on a device that stays online | Entry waits for next connectivity event | Single retry timer scheduled from next `nextAttemptAt` |
| 11 | Scope checked only at run start | Account switch mid-run | `_scopeIsCurrent` before every entry; entry/record workspace validated |

Verified unchanged: tombstones kept until `completeDelete`; `completeSync` revision check protects newer local edits; business ids and uIds untouched; no new database or store.
