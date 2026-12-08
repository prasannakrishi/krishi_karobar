# Stage 5 Architecture — Advanced Sync & Conflict Management

## Overview
Stage 5 introduces advanced synchronization reliability features to the Krishi Karobar local-first architecture:
1. **Remote Idempotency (`_lastOpId`)**: Stable `opId` verification on Firebase RTDB to recover from lost acknowledgements without duplicate creates or false conflict raising.
2. **Real Field-Level Three-Way Merge**: True automated field-level merging (`ThreeWayMerger`) between base, local, and remote versions for non-overlapping edits, with explicit resolution fallback for conflicting edits.
3. **Enhanced Sync Records UI**: Rich metadata display (retry counts, error categories, lease status) and support for manual retries and conflict resolutions (`Keep Local`, `Keep Server`, `Merge`).
4. **Multi-Tab Safety**: Cross-tab worker lease coordination over Sembast IndexedDB.
