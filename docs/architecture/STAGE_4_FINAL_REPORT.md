# Stage 4 Final Report

Start commit: `9a5d6c0` (`phase-1`). Branch: `feature/stage-4-sync-reliability`. See git log for the final hash. `phase-1` was not modified or merged.

## Verification status
| Check | Result |
|---|---|
| `flutter test` | NOT RUN - no Flutter/Dart SDK, download blocked |
| `flutter analyze` | NOT RUN |
| `dart format --output=none --set-exit-if-changed .` | NOT RUN (long lines wrapped by hand) |
| Android debug APK | NOT RUN |
| Web build | NOT RUN |

Treat this branch as **unverified source**. It may contain compile errors.

## Behavior implemented
See `STAGE_4_AUDIT_REPORT.md` (findings and fixes) and `STAGE_4_PLAN.md` (files, migration). Idempotency: `opId` identity, `sentPayloads` lost-ack recovery, `createIfAbsent`, idempotent delete. Conflicts: update/update, delete/update, update/delete, id conflict, each persisting the server copy; resolution is role-checked.

## Defect fixes after first verification
1. **Engine disposal:** every notifier write goes through `_publish`, which skips writes once disposed. `stop()` and `dispose()` are idempotent, share `_settleActiveRun` (waits up to `shutdownGrace` for the entry being written, then releases its claim with `releaseClaim`), and `dispose()` disposes the notifiers only afterwards. A late result is still applied to the queue and record, never to a disposed notifier.
2. **Create id collision:** the conflict now also stores `localData` (the local version at detection), next to `remoteData`, so keep-server never removes the only copy. One conflict per record; repeated detection updates it.
3. **Test fixture:** workspace id `w` replaced by `dev|user-1` (the `environment|owner` format). No production validation changed; other Stage 4 fixtures use `dev|user-1` / `dev|user-2`.
4. **Formatting:** over-length code lines in the four named files were wrapped by hand. `dart format` itself was NOT RUN, so formatting is unconfirmed.

## Known limitations (not complete)
1. `opId` is stored on the queue entry but is not sent to or verified on Firebase.
2. Merge resolution currently behaves like keep local; there is no field-level merge.
3. The Sync Records UI does not show all retry/lease metadata (`blockedBy`, lease age, `sentPayloads`).
4. Web multi-tab concurrency is not verified; the claim logic relies on Sembast transactions and has no test with two real tabs.

## Commands to run locally
```
git fetch && git checkout feature/stage-4-sync-reliability
flutter pub get
dart format .
flutter analyze
flutter test test/offline
flutter test
flutter build apk --debug
flutter build web
```
