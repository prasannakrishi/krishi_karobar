# Stage 4 Test Matrix

**Implementation status:** Stage 4 is merged into `phase-1`.  
**Test file:** `test/offline/stage4_sync_reliability_test.dart` (plus existing Stage 1–3 sync tests).  
**Current baseline:** `f1eb5080ba213c7938f12ef215b36baa253bb521`.

| Area | Required test |
|---|---|
| Classification | Permission failure permanent; timeout/unavailable transient; expired token pauses run |
| Lifecycle | Create sync keeps ID; live claim refused; stale claim reclaimed; conflict not reopened; dead worker recovered |
| Retry | Backoff then scheduled retry; manual retry bypass; permanent failure not auto-retried |
| Idempotency | Lost acknowledgement recovers; lost acknowledgement plus local edit updates; foreign record becomes ID conflict; repeated delete safe |
| Dependencies | Failed parent blocks child; child recovers after parent retry; independent entry unaffected |
| Conflicts | Update/update; Keep Local; Keep Server; delete/update; update/delete; conflict survives restart |
| Integrity | Failed delete keeps tombstone; other-workspace entries never sync |
| Shutdown | Dispose during in-flight write; late result safe; repeated stop/dispose; stopped engine does not restart unexpectedly |
| ID collision | Single conflict retains both local and remote copies; keep-server preserves local copy |
| Migration | Pre-Stage-4 rows without optional fields load; new fields round-trip |

## Stage 5 extension

Also test stable `opId` / remote `_lastOpId` acknowledgement verification, true three-way field merge, overlapping-field conflict fallback, Keep Local/Keep Server/Merge authorization, and Web multi-tab coordination.

## Verification caveat

This matrix is a test specification, not a test-result report. The 2026-12-15 documentation update did not run Flutter tests. Execute `flutter test test/offline` and the full `flutter test` suite on the exact current commit; verify Android/Web builds and real Firebase behavior separately.
