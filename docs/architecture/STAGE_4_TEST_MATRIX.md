# Stage 4 Test Matrix

All tests are in `test/offline/stage4_sync_reliability_test.dart` unless noted. **Execution status: NOT RUN** (no Flutter SDK in the authoring environment).

| Area | Test |
|---|---|
| Classification | permission permanent; timeout/unavailable transient; expired token pauses |
| Lifecycle | create syncs and keeps id; stable `opId`; live claim refused / stale reclaimed; conflict not reopenable; dead worker recovered |
| Retry | backoff then manual bypass; permission not auto-retried, manual retry works; retry limit keeps category; auth pause spends no attempt; offline writes nothing |
| Idempotency | lost ack recovers; lost ack + edit updates; foreign record => idConflict; repeated delete safe |
| Dependencies | failed parent blocks child, recovers after retry; parent-before-child order; independent entry unaffected |
| Conflicts | update/update keeps both versions; keep local; keep server explicit; delete-vs-update not deleted; update-vs-delete recreate on keep local; persists across engine restart |
| Integrity | failed delete keeps tombstone; other-workspace entries never synced; queue lookup is workspace scoped |
| Shutdown | dispose during in-flight write; write outliving the grace period leaves entry pending; repeated stop/dispose; stopped engine does not sync until restarted |
| Id collision | exactly one conflict with local and remote versions; repeated raise never duplicates; keep server retains local copy; conflicts workspace-scoped |
| Migration | pre-Stage-4 entry (no opId) loads and syncs; new fields round-trip |

Not covered by automated tests: Android/Web builds, real Firebase rules, multi-tab claim races on web, logout during an in-flight Firebase call (relies on per-entry scope check, reviewed by reading only).
Existing Stage 1-3 tests were reviewed for conflicts with changed behavior (`delete_sync_test`, `sync_recovery_test`, `dashboard_sync_records_test`) but were NOT RUN.
