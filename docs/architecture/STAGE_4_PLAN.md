# Stage 4 Plan - Full Sync Reliability (single integrated change)

Files changed: `offline_constants.dart` (transitions, new conflict types/category), `offline_models.dart` (queue + conflict fields), `sync_queue_dao.dart`, `sync_conflict_dao.dart`, `local_record_repository.dart` (raise/resolve conflict), `sync_engine.dart`, new `sync_error_classifier.dart`, new test `stage4_sync_reliability_test.dart`.

Not changed: authentication, routing, DataCacheService, OfflineKeys, id/uId generation, adapters, Sync Records UI code (it reads the same statuses).

Migration: none. New fields are optional map keys on existing Sembast rows (`opId`, `blockedBy`, `sentPayloads` on `sync_queue`; `remoteData`, `remoteUpdatedAt`, `remoteDeleted` on `sync_conflicts`). Schema version stays 3. Old rows load with null values; an older app version ignores the extra keys, so rollback is safe.
