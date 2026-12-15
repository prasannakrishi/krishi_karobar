# Offline Schema v3 — Workspace-Scoped Keys

**Current status:** Schema v3 is implemented and merged into `phase-1`.  
**Current baseline:** `f1eb5080ba213c7938f12ef215b36baa253bb521`  
**Architecture:** Sembast-only.

## Product boundary: Office User App

> **Decision (2026-12-15):** This repository is the **Krishi Karobar Office User App** and remains the continuation of the existing Flutter project. It is not being replaced by a new office application. The Customer App and separate Central Admin App are planned as distinct clients of the Prasanna Krishi platform's centralized backend and shared business database. Those two applications and the shared-backend/API migration are **not implemented in this repository yet**. Office-facing roles and workflows remain in this app; enterprise-wide platform administration belongs to the separate Admin App. The existing Web Admin Login selector is an authentication entry point, not evidence that a separate Central Admin App exists. Firebase Realtime Database remains the current remote data layer; do not describe the future centralized backend as already delivered.

## 1. Canonical key formats

| Store | Legacy key | Schema v3 key |
|---|---|---|
| `ops_records` | `entityType|recordId` | `environment|owner|entityType|recordId` |
| `sync_queue` | `entityType|recordId` | `environment|owner|entityType|recordId` |
| `ref_snapshot` | `type|recordId` | `environment|owner|type|recordId` |
| `sync_conflicts` | `conflictId` | `environment|owner|conflictId` |

Workspace ID is exactly `environment|ownerUserId` with two non-empty trimmed parts. Key construction and parsing must go through `lib/offline/core/offline_keys.dart`. Record IDs may contain separators only as allowed by the parser's final-segment handling.

## 2. Migration safety behavior

The v2-to-v3 migration:
1. Reads and plans rows before applying changes.
2. Re-keys a row only when its own workspace/type/id metadata is valid and the legacy key matches that metadata.
3. Moves malformed or ambiguous rows into `migration_quarantine` with original content and a reason.
4. Moves a record and its associated queue entry together or quarantines them together.
5. Verifies counts and moved/quarantined rows in the transaction; a failed verification rolls back the transaction.
6. Is idempotent and does not assign records to a workspace they did not identify.

## 3. Backup, downgrade, and recovery

- Migration refuses to open a database newer than the application schema.
- File-backed Android/desktop storage creates and verifies a pre-migration backup before upgrade; a backup failure blocks the upgrade.
- Restore is an explicit operation with the database closed; the replaced file is retained as a backup.
- Web IndexedDB does not use the file-copy backup path; transaction rollback is the migration safety mechanism.
- Quarantined rows retain their original value and reason and require a reviewed recovery step.

## 4. Workspace identity

`workspaceId = environment|ownerUserId`. Firebase Auth UID is separate and is used for remote authorization. Vehicle is not part of workspace identity.

## 5. Operational cautions

- Do not manually edit Sembast keys or bypass `OfflineKeys`.
- Do not downgrade the app to a version that cannot read the current schema.
- Preserve pre-migration backups and quarantine rows until reviewed.
- Confirm migration on a copy of a real device database before release.
- This document describes source behavior; it does not claim that a live device migration was executed during the 2026-12-15 documentation review.
