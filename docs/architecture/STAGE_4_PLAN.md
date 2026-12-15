# Stage 4 Plan — Full Sync Reliability

**Status:** Implemented and merged into `phase-1` (integration commit `cc45b800bb7e76e0c807eeb902aac058fd4da66f`, 2026-12-07).  
**Current baseline:** `phase-1` @ `f1eb5080ba213c7938f12ef215b36baa253bb521`.

## 1. Scope implemented

- Queue transition guards and guarded worker claims.
- Lease metadata and stale syncing recovery.
- Error classification and retry/backoff.
- Parent dependency ordering and blocked status.
- Lost-acknowledgement recovery.
- Conflict detection and role/workspace-checked resolution.
- Safe engine shutdown/disposal.

## 2. Main source areas

- `offline_constants.dart`: queue transitions, conflict types, error categories.
- `offline_models.dart`: queue and conflict metadata.
- `sync_queue_dao.dart`, `sync_conflict_dao.dart`: transactional queue/conflict operations.
- `local_record_repository.dart`: conflict raise/resolve and local record consistency.
- `sync_engine.dart`: claims, leases, retry, dependencies, conflict lifecycle, shutdown.
- `sync_error_classifier.dart`: transient/permanent/pause-run classification.
- `test/offline/stage4_sync_reliability_test.dart`: Stage 4 scenarios.

## 3. Schema compatibility

No new Sembast store was introduced for Stage 4. New queue/conflict metadata uses optional map fields so older rows can be decoded by the new code. Schema v3 remains the current key schema.

Stage 5 later extended operation idempotency and conflict merge behavior; see `STAGE_5_ADVANCED_SYNC.md`.

## 4. Constraints

Do not rewrite authentication, routing, `DataCacheService`, workspace key generation, model IDs/uIds, or adapters as part of unrelated Stage 4 fixes. Preserve existing business UID generation and payment deletion safeguards.
