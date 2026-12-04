# Offline Schema v3 — Workspace-Scoped Keys (Stage 2)

**Branch:** `feature/record-sync-completion` (from `d12d1ab`)
**Status:** Implemented, **not compiled or run** (no Flutter SDK was available when written). Run the checks at the end before merging.

## Key format

| Store | v2 key | v3 key |
|---|---|---|
| `ops_records` | `entityType|recordId` | `environment|owner|entityType|recordId` |
| `sync_queue` | `entityType|recordId` | `environment|owner|entityType|recordId` |
| `ref_snapshot` | `type|recordId` | `environment|owner|type|recordId` |
| `sync_conflicts` | `conflictId` | `environment|owner|conflictId` |

All keys are built and parsed only by `lib/offline/core/offline_keys.dart`. A workspace id is exactly `environment|owner` (two non-empty, trimmed parts). Only the last part of a key (the record id) may contain `|`.

## Migration (`OfflineSchema._v2ToV3`)

Runs in **one** Sembast transaction together with its own verification:

1. Read every row of the four stores and **plan** each one; nothing is written yet.
2. A row is re-keyed only when its **own** `workspaceId`, type and id are well formed and its old key matches them.
3. Otherwise the whole original row is copied to `migration_quarantine` (with source store, source key, reason, time) and removed from the live store. Reasons: `malformed-workspace`, `malformed-entity-type`, `malformed-record-id`, `malformed-conflict-id`, `key-mismatch`, `record-queue-mismatch`, `paired-record-quarantined`, `target-key-taken`.
4. A record and its queue entry always move or are quarantined **together**.
5. Verify per-store counts (`before − quarantined = after`) and that every moved or quarantined row exists; any mismatch throws and **rolls the whole transaction back**.

A row is never assigned to a workspace it did not name, and nothing is deleted. Running it again changes nothing.

## Downgrade and backup

* `OfflineSchema.migrate` refuses a database newer than the app (`offline-downgrade-refused`) and does not touch it.
* On Android/desktop, `local_database_factory_io.dart` copies the file to `<db>.pre-v3.bak` before the upgrade (`DatabaseBackup`). The copy is verified by size, is never overwritten, and if it fails the upgrade is refused.
* Restore (`DatabaseBackup.restore`, database closed): the current file is renamed to `<db>.replaced-<millis>.bak`, never deleted, and the backup is copied back. Only the pre-v3 app version can open that file.
* Web (IndexedDB) has no file backup; the migration's single-transaction rollback is the protection there.

## Recovering quarantined rows

`OfflineStorage.instance.quarantine.list()` returns each row with its full original value and reason. Nothing in the app deletes from this store, and workspace cleanup only removes rows by `workspaceId` from the four data stores. A quarantined row is put back only by a reviewed, explicit step once its workspace is known.

## Open decision

Quarantined rows are **not** counted by `WorkspaceCounts`, so they do not block logout. They are kept safely, but a user could log out while one exists. Decide whether they should count as unsynced.
