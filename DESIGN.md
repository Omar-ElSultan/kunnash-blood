# Kunnash Blood Architecture and Security Hardening

*   **Author:** Omar ElSultan / Antigravity Review
*   **Status:** Revised — Ready for Implementation
*   **Date:** 2026-12-29

--------------------------------------------------------------------------------

## Overview

Kunnash Blood (`عمر كناش` / `kunnash-blood`) is an offline-first Arabic (RTL) Android ledger application built with Flutter. Financial arithmetic and Last-Write-Wins (LWW) conflict resolution run through a native library compiled from **Blood v0.0.26** (a compiled systems language with effect and capability types) loaded via `dart:ffi` on `arm64-v8a`, exposing C ABI tag `kunnash_core_version == 100` (v1.0.0). On unsupported hosts such as `x86_64` emulators and desktop test runners, a **Dart fallback** mirrors each exported C ABI function so unit tests and emulators match native outputs. All monetary amounts are stored as integer **piasters** (minor currency units equal to `1/100` of a major unit, valid range `1` to `99,999,999,999`).

Local contacts, transactions, and sync metadata live in SQLite via `LocalDatabase` (`sqflite`). Three data-protection paths are supported:
1.  A self-hosted HTTP and SQLite sync server ([`blood_server/`](blood_server/)) using `bsqlite` (Blood's native SQLite engine package).
2.  Google Drive `appDataFolder` sync (an account-scoped hidden folder inaccessible to other apps or Drive's visible file browser).
3.  A Google-account-independent local JSON backup and restore flow via Android's Storage Access Framework (SAF).

This revised design addresses code and architecture review findings across synchronization, security, performance, and controller decoupling, incorporating all 31 action items from the consolidated EGM design review. Repository usage and security notes live in [README.md](README.md) and [SECURITY.md](SECURITY.md).

## The Problem

The current codebase implements customer and supplier ledgers, WhatsApp statement sharing, Google Drive sync, and local JSON backup, but the review identified concrete defects across four areas.

### Synchronization and Data Integrity

*   **Clock-skew data loss on Blood Server sync:** [`android_app/lib/data/sync_service.dart`](android_app/lib/data/sync_service.dart) selects outgoing rows by comparing the device clock against `server_time_ms`, and [`android_app/lib/state/ledger_controller.dart`](android_app/lib/state/ledger_controller.dart) marks rows synced up to the local sync-start timestamp. A lagging device clock skips local records created before the prior server timestamp, and an edit saved while a sync is in flight can fall before the cutoff and be marked synced prematurely.
*   **LWW inversion under clock skew and missed backdated edits:** [`blood_server/store.blood`](blood_server/store.blood) filters pulls by client-supplied `updated_at_ms` rather than a monotonic server sequence number, so a backdated offline edit from Device A is skipped by Device B. In addition, raw lagging wall-clock timestamps can lose against older edits with a higher skewed clock during LWW conflict resolution.
*   **Silent server drops and coupled media failure:** `blood_server/store.blood` silently skips invalid incoming rows while returning HTTP `200`, allowing clients to clear dirty flags for rejected records. On the client, `SyncService.syncAll` masks failed image uploads as `ok: true`, and failing a single photo upload under a binary `ok` flag would otherwise block committing accepted record updates and advancing the pull cursor.
*   **Google Drive duplicate files, overwrites, and dead restore flag:** [`android_app/lib/data/google_drive_sync.dart`](android_app/lib/data/google_drive_sync.dart) downloads a single shared file (`kunnash_ledger_v1.json`) and unconditionally PATCHes it without concurrency protection. Two uninitialized devices both create files with the same name, shadowing one another, and concurrent updates overwrite each other. A check-then-PATCH revision guard would still suffer a non-atomic time-of-check-to-time-of-use (TOCTOU) race. The `forceDownloadAll` parameter does not change pull or image-fetch behavior.
*   **Incomplete unsynced badge and debounce starvation:** [`android_app/lib/data/local_db.dart`](android_app/lib/data/local_db.dart) (`getUnsyncedCount`) returns the record count when non-zero instead of summing dirty contacts/transactions and pending image uploads. Continuous writes reset the 3-minute auto-sync debounce timer indefinitely without a maximum wait cap.
*   **Non-atomic multi-row mutations, resurrection, and orphan media:** `LedgerController.deleteContact` tombstones a contact and its transactions in separate SQLite statements. [`android_app/lib/data/local_backup_service.dart`](android_app/lib/data/local_backup_service.dart) clears SQLite before inserting backup rows and writing images outside a transaction; a crash or invalid image leaves the database wiped, and a full replace without tombstones lets cloud sync resurrect deleted records. Deleted or replaced contact avatars and transaction photo notes remain in `note_images/`, `list_active_txs` returns transactions whose parent contact is tombstoned, and temporary receipts in `shared_receipts/` are never pruned.

### Security

*   **Path traversal via untrusted asset IDs:** `LocalDatabase.saveDownloadedImage` constructs filesystem paths from unvalidated `imageId` strings, and `saveLocalImageCopy` lacks asset-ID validation. Crafted backup JSON or compromised server responses containing traversal segments can write files outside `note_images/`.
*   **Untrusted local path injection:** `Contact.fromJson` and `LedgerTransaction.fromJson` in [`android_app/lib/models/ledger_models.dart`](android_app/lib/models/ledger_models.dart) delegate directly to `fromDbMap`, accepting remote `avatar_image_path`, `image_path`, and `synced` values.
*   **Fail-open `blood_server`, CORS, and SQLite error leakage:** [`blood_server/main.blood`](blood_server/main.blood) binds all interfaces (`0.0.0.0`) with zero authentication, emits wildcard CORS headers with five unused `OPTIONS` preflight routes despite having no web client, and returns raw `bsqlite` error strings in HTTP `500` responses.
*   **Global cleartext HTTP and Android Auto Backup exposure:** [`android_app/android/app/src/main/AndroidManifest.xml`](android_app/android/app/src/main/AndroidManifest.xml) enables `android:usesCleartextTraffic="true"` globally and omits `android:allowBackup="false"` and data-extraction rules. Server bearer tokens stored in plaintext `SharedPreferences` would otherwise be eligible for OS backup/device transfer.
*   **Release signing, broad `FileProvider`, and uncapped SAF imports:** [`android_app/android/app/build.gradle.kts`](android_app/android/app/build.gradle.kts) signs release APKs with the debug key. [`android_app/android/app/src/main/res/xml/file_paths.xml`](android_app/android/app/src/main/res/xml/file_paths.xml) exposes root `.` for both cache and internal files. [`MainActivity.kt`](android_app/android/app/src/main/kotlin/com/kunnash/kunnash_blood/MainActivity.kt) copies arbitrarily large SAF input streams into `cacheDir` without size enforcement or path containment checks on share intents.

### Performance

*   **Dual-state server mirror and full-table rewrites:** `blood_server/store.blood` holds a mutable in-memory mirror alongside SQLite, rewrites every row on every `/api/sync` call under a global mutex, runs quadratic merge and summary loops, and would risk memory/disk split-brain if in-memory mutations occurred before commit.
*   **Double full-table load on client reload:** `LedgerController.reload` calls `LocalDatabase.buildSummaries` twice (customers, then suppliers), loading all contacts and all transactions into Dart memory each time.
*   **Synchronous disk I/O during Flutter rendering:** Synchronous file-existence checks execute inside widget build paths in [`android_app/lib/ui/contact_detail_screen.dart`](android_app/lib/ui/contact_detail_screen.dart), [`android_app/lib/ui/contact_avatar.dart`](android_app/lib/ui/contact_avatar.dart), and [`android_app/lib/ui/add_transaction_sheet.dart`](android_app/lib/ui/add_transaction_sheet.dart).
*   **Google Drive N+1 lookups and unconditional uploads:** `google_drive_sync.dart` queries Drive per image upload and download and re-uploads the full snapshot even when zero local records are dirty.
*   **Main-thread SAF copies and in-memory backup inflation:** `MainActivity.kt` copies SAF streams on the UI thread inside `onActivityResult` (risking ANRs). `LocalBackupService.buildPayload` encodes every active image as base64 inside one Dart JSON string, inflating heap usage `3x` to `6x` the file size on budget Android devices.

### Architecture and Code Quality

*   **Tightly coupled `LedgerController` (647 lines):** Direct references to `LocalDatabase.instance`, `SyncService`, `GoogleDriveSyncService`, `LocalBackupService`, and `SharedPreferences` force [`android_app/test/kunnash_test.dart`](android_app/test/kunnash_test.dart) to subclass the controller (`_FakeLedgerController`), bypassing real orchestration, persistence, and sync paths.
*   **Duplicated media sync, missing parity fixtures, and dead calls:** Image upload/download loops are duplicated across `sync_service.dart` and `google_drive_sync.dart` (silently marking missing local files as uploaded). Validation and LWW logic are duplicated across `blood_core`, `blood_server`, and `blood_engine.dart` without a shared test fixture. Both sync services contain unused `BloodEngine.instance.engineVersion;` statements.
*   **UI lifecycle bugs, fragile status styling, and contradictory Arabic copy:** `home_screen.dart` (`_showAddContactDialog`) and `contact_detail_screen.dart` (`_editContact`) allocate `TextEditingController` instances without calling `dispose()`. `home_screen.dart` selects green vs. red sync-banner styling by checking substrings (`'بنجاح'` — "successfully" and `'تمت'` — "completed") inside error/status text. [`android_app/lib/ui/whatsapp_receipt_sheet.dart`](android_app/lib/ui/whatsapp_receipt_sheet.dart) renders contradictory Arabic receivable text (`'المتبقي عليك (لك عندنا)'` — "remaining on you (owed to you with us)") that disagrees with the caption (`'المطلوب منكم'` — "required from you"). `contact_detail_screen.dart` silently drops `_dialPhone` failures.

## Goals

*   Prevent clock-skew skipped pushes, missed backdated pulls, and LWW inversions by combining dirty-flag sync-state selection, a bounded Hybrid Logical Clock (HLC) watermark stored inside `updated_at_ms`, a monotonic server `sync_seq` cursor, and a persistent `store_epoch` identifier.
*   Prevent lost updates and duplicate-file shadowing on Google Drive by storing per-device ledger files (`kunnash_device_<deviceId>.json`, treating `kunnash_ledger_v1.json` as read-only legacy seed) and merging via commutative LWW.
*   Return explicit accepted and rejected record IDs from `blood_server` and split client sync outcomes into record completion vs. media failure so accepted text records and cursors commit even when an image upload fails.
*   Harden client and server boundaries: validate asset IDs against path traversal, strip untrusted local paths on external deserialization, default `blood_server` to loopback-only bind requiring `KUNNASH_AUTH_TOKEN` for non-loopback binds, remove wildcard CORS and unused preflight routes, require HTTPS for non-loopback Android endpoints, disable Android Auto Backup and extract-rules leakage for tokens/DBs, scope `FileProvider` directories, cap backups symmetrically at `20 MiB`, stage full-replace image restores before committing SQLite, and support `key.properties` release signing (failing fast in CI).
*   Make contact cascade deletion, single-transaction tombstoning, and full-replace backup restoration atomic in SQLite, converting omitted local rows to tombstones on replace so cloud sync does not resurrect deleted data.
*   Use SQLite WAL as the sole source of truth on `blood_server`, run one aggregate summary query on the client, remove synchronous file-existence checks from Flutter build methods, move SAF stream copies onto a background single-thread executor, and cap auto-sync debounce starvation at 10 minutes.
*   Decouple `LedgerController` through four narrow Hexagonal I/O ports (`LedgerRepository`, `BloodServerSyncPort`, `GoogleDriveSyncPort`, `BackupGateway`), share one media-sync helper across both sync providers, add a shared cross-target parity fixture, fix sheet controller disposal and banner styling, and align Arabic receivable/payable receipt labels.

## Non-Goals

*   Converting Kunnash Blood into a multi-tenant hosted SaaS product with user accounts or billing.
*   Adding iOS, web browser, or desktop client builds (therefore CORS/preflight support is not required).
*   Supporting plain HTTP over LAN Wi-Fi in Android release builds (deprecated; release builds require HTTPS for non-loopback hosts, while local development uses loopback hosts `10.0.2.2`, `127.0.0.1`, `localhost`, or `adb reverse`).
*   Replacing the native Blood v0.0.26 core (`libkunnash_core.so`) or changing its C ABI contract (`kunnash_core_version == 100`).
*   Breaking existing SQLite v3 client databases or existing v1 JSON backups (`kunnash_ledger_v1.json`).
*   Removing or gating the Google-account-independent local JSON backup and restore workflow.
*   Adding Android `WorkManager` background scheduling (note: foreground timers stop when the app is swiped away or killed; OS **Force stop** halts even `WorkManager` jobs until the user reopens the app).

## Open Questions

None. All five architectural forks (server storage model, Drive file layout, clock-skew conflict ordering, LAN HTTP policy, and backup format/cap) are decided below under **Alternatives Considered**.

## Critical User Journeys (CUJs)

### CUJ 1: Offline Transaction Entry and Clock-Skew-Safe Sync

*   **Given:** Device A's system clock lags 10 minutes behind `blood_server` and Device B's last sync. Both devices already store contacts and transactions.
*   **When:** A merchant records a transaction with a transaction photo note offline on Device A, edits another transaction while a sync request is in flight, and later syncs Device A followed by Device B.
*   **Then:** Device A stamps local mutations with a monotonic HLC watermark, pushes every dirty contact and transaction regardless of wall-clock lag, commits accepted record IDs and marks synced only the transmitted `(id, updated_at_ms)` versions, leaves the in-flight edit marked unsynced for the next cycle, uploads the attached photo note (or reports media failure without discarding accepted record progress), and Device B pulls Device A's records and photo via `sync_seq` without losing prior rows.

### CUJ 2: Validated Local Backup Export, Share, and Atomic Restore

*   **Given:** A merchant exports a local backup JSON containing contacts, transactions, contact avatars, and transaction photo notes, or imports a corrupted, malicious, or oversized file from another app.
*   **When:** The merchant exports/shares the backup (via `shared_backups/`) or imports a file through Android's file picker choosing either **Smart Merge** (LWW merge retaining newer local or remote rows) or **Replace**.
*   **Then:** Backups exceeding `20 MiB` are rejected on both export and import. Malformed JSON, non-object list items, invalid transaction amounts, disallowed MIME types, or traversal asset IDs are rejected before touching SQLite. Valid replace imports stage and verify all incoming images before committing SQLite atomically, convert omitted prior records into tombstones so cloud sync does not resurrect them, keep the prior database intact on failure, strip untrusted local paths, and prune stale temporary files from `shared_backups/`, `shared_receipts/`, and `.staging/`.

### CUJ 3: Smooth Browsing and Clear Arabic WhatsApp Statement Sharing

*   **Given:** A merchant manages `5,000` transactions across `200` contacts with contact avatars and transaction photo notes.
*   **When:** The merchant switches between `دفتر العملاء` ("Customers Ledger") and `دفتر الموردين` ("Suppliers Ledger"), scrolls contact history, and taps `إرسال إلى واتساب (صورة كشف الحساب)` ("Send to WhatsApp (Account Statement Image)").
*   **Then:** Summaries load from one aggregate SQLite query, scrolling executes zero synchronous filesystem existence checks on the UI thread, generated PNG receipts live under `shared_receipts/`, and both the PNG card and WhatsApp text caption use unambiguous matching Arabic labels: `'المطلوب سداده'` ("Amount Due") when receivable, `'رصيد لكم لدينا'` ("Credit Balance") when payable, and `'الحساب متصفي'` ("Account Settled") when zero.

### CUJ 4: Authenticated Self-Hosted Blood Server Sync

*   **Given:** A merchant starts `blood_server` on loopback (`127.0.0.1`) for local testing or with `KUNNASH_BIND_ALL=1` and `KUNNASH_AUTH_TOKEN` set behind an HTTPS reverse proxy, and configures the Android app with the HTTPS URL and bearer token.
*   **When:** An unauthenticated client calls `POST /api/sync`, `GET /api/contacts`, `GET /api/transactions`, `POST /api/uploads/{id}`, or `GET /api/uploads/{id}`, or calls `GET /api/health`, or an authenticated client syncs while a storage failure occurs.
*   **Then:** `GET /api/health` returns HTTP `200` publicly; unauthenticated calls to the five protected endpoints return HTTP `401`; non-loopback startup without `KUNNASH_AUTH_TOKEN` (or explicit opt-in) exits with code `1`; storage errors log internally and return generic HTTP `500` text; responses omit wildcard CORS headers; and Android blocks non-loopback cleartext HTTP requests.

### CUJ 5: Multi-Device Google Drive Sync with Split Media Outcome

*   **Given:** Two Android devices (`dev_a` and `dev_b`) sign into the same Google account using `appDataFolder`, alongside a legacy `kunnash_ledger_v1.json` snapshot.
*   **When:** Both devices sync concurrently while Device A has a new transaction whose photo upload fails due to a transient error.
*   **Then:** Each device runs one paginated Drive listing, reads and LWW-merges all `kunnash_device_*.json` files plus legacy `kunnash_ledger_v1.json` without shadowing or overwriting the other device's file, skips uploading its own device file when zero local records are dirty and the file already exists, commits accepted text records while keeping the failed photo pending for retry, and exposes the media error without marking the photo uploaded.

## Technical Plan (Architecture)

The design applies **Hexagonal Architecture (Ports and Adapters)** with strict **Domain-Driven** boundary validation and four narrow I/O ports.

### Component Layout and Data Flow

```text
+-------------------------------------------------------------------+
|                   Flutter UI Layer (Arabic RTL)                   |
|  HomeScreen | ContactDetailScreen | SettingsScreen | Sheets/Avatar|
|   (async image fallbacks; typed status; disposed controllers)     |
+---------------------------------+---------------------------------+
                                  | observes / commands
                                  v
+-------------------------------------------------------------------+
|              Application Layer (LedgerController)                 |
|   - Bounded HLC clock    - 3m debounce / 10m max-wait auto-sync   |
|   - SharedPreferences    - Startup cleanup of temp/staging dirs   |
+-----+--------------+------------------+-------------------+-------+
      |              |                  |                   |
      v              v                  v                   v
+-----------+ +-------------+ +--------------------+ +--------------+
|BloodEngine| | LedgerRepo  | | BloodServerSync &  | |BackupGateway |
|(dart:ffi +| |   (Port)    | | GoogleDriveSync    | |   (Port)     |
| Dart fb)  | |             | |     (Ports)        | |              |
+-----+-----+ +------+------+ +---------+----------+ +------+-------+
      |              |                  |                   |
      |              v            +-----+-----+             v
      |       +-------------+ +-------+  +---------+ +--------------+
      |       |LocalDatabase| |SyncSvc|  |GDriveSvc| |LocalBackup + |
      |       |(v4 WAL, idx,| |       |  |         | |MainActivity  |
      |       |  GROUP BY)  | +---+---+  +----+----+ |(Exec, 20 MiB)|
      |       +-------------+     |           |      +--------------+
      |                           +-----+-----+
      |                          MediaSyncHelper
      |                           |           |
      |                           v           v
      |                 +----------------+ +------------------------+
      |                 | blood_server   | | Google Drive           |
      |                 | (SQLite WAL,   | | appDataFolder          |
      |                 | sync_seq,auth, | | (list once,            |
      |                 | 127.0.0.1 dflt)| | per-device JSON)       |
      |                 +----------------+ +------------------------+
      +--> libkunnash_core.so (arm64-v8a, C ABI v100)
```

### Key Architectural Changes

1.  **Domain Boundary and Asset Validation:**
    *   External JSON deserialization strips local filesystem paths, forces unsynced state, verifies non-empty string identifiers and valid ledger/direction enums, and validates every non-empty asset ID against the shared ASCII identifier policy on both Dart and `blood_server`.
    *   A shared cross-target fixture verifies amount bounds, LWW tie-breaking (tombstone precedence), and asset-ID validation consistently across Blood core, `blood_server`, and Dart.
2.  **Dirty-Flag Sync, Bounded HLC, and Monotonic Server Sequence:**
    *   Clients assign monotonic HLC timestamps bounded against excessive future wall-clock jumps, push rows flagged unsynced rather than querying by clock range, and clear dirty flags only for accepted `(id, updated_at_ms)` versions.
    *   `blood_server` drops its mutable RAM mirror and uses SQLite WAL as the single source of truth. Every mutation advances a persistent `sync_seq` counter inside an immediate transaction paired with a persistent `store_epoch` token so clients detect server database resets.
    *   Both sync providers delegate image upload/download orchestration to a shared `MediaSyncHelper`, separating record sync commit from media failure reporting and removing silent completion on missing local files.
3.  **Per-Device Google Drive Files:**
    *   Each device writes only to its own `kunnash_device_<deviceId>.json` file in `appDataFolder`, lists the folder once per sync with pagination, merges all device files plus any legacy `kunnash_ledger_v1.json` read-only seed, and skips uploads when clean.
4.  **Fail-Closed Security and Android Platform Controls:**
    *   `blood_server` binds loopback by default, refuses non-loopback startup without a bearer token (unless explicitly opted in), authenticates all non-health endpoints with constant-time comparison, omits wildcard CORS and unused preflight routes, and logs storage errors internally without leaking database text.
    *   Android denies non-loopback cleartext traffic, disables OS Auto Backup and cloud/device data extraction for database and preferences, narrows `FileProvider` to `shared_receipts/` and `shared_backups/`, verifies share-intent paths stay inside those subdirectories, caps backup payloads symmetrically at `20 MiB`, moves SAF copies to a hoisted background executor, and supports `key.properties` release signing (failing fast when CI requires release keys).
5.  **Atomic Local Operations, Single-Pass Summaries, and UI Hygiene:**
    *   Contact cascade deletion, single-transaction tombstoning, and replace-mode backup imports execute atomically in SQLite; replace imports stage and validate all images before opening the write transaction and tombstone omitted prior rows to avoid cloud resurrection.
    *   Summary totals aggregate inside one SQLite query, widget builds use asynchronous image error fallbacks instead of synchronous existence checks, sheet forms own and dispose their text controllers inside stateful widgets, banner styling uses typed booleans, and Arabic receipt labels match across PNG and text caption.

## Alternatives Considered

| Fork | Alternative Rejected / Deferred | Pros | Cons | Decision & Rationale |
| --- | --- | --- | --- | --- |
| 1. Sync Engine | Managed sync engine / CRDT (Firestore / PowerSync) | Offloads cursors, queuing, and conflict rules | Recurring billing violates zero-billing rule; breaks self-hosted offline server | **Rejected.** Dirty flags + bounded HLC + `sync_seq` + LWW tombstones satisfy single-user requirements with zero cloud cost. |
| 2. App Architecture | Full layered Clean Architecture with per-operation Use Cases | Strict single-responsibility class per action | 20+ indirection classes for ~15 CRUD operations | **Rejected.** Four narrow I/O ports injected into `LedgerController` provide direct testability without class sprawl. |
| 3. DB Encryption | SQLCipher full-database encryption | Application-managed key independent of OS lock state | Binary size, cross-ABI build risk, permanent data loss on forgotten passphrase, v3 migration risk | **Deferred.** Android File-Based Encryption (FBE) is mandatory on Android 10+ (API 29+); optional passphrase-encrypted `.kunnash.enc` backups are listed under Future Improvements. |
| 4. Server Storage | Dual-state RAM mirror + incremental SQLite writes | Fast in-memory reads | Memory/disk split-brain on rollback, restart cursor reset, quadratic scans, memory growth | **Rejected.** SQLite WAL via `bsqlite` is the sole source of truth, making transactions atomic across process restarts. |
| 5. Drive Concurrency | Single shared file with check-then-PATCH revision check | One file in `appDataFolder` | Non-atomic TOCTOU race; fresh devices create duplicate filenames that shadow each other | **Rejected.** Per-device JSON files (`kunnash_device_<deviceId>.json`) merged via commutative LWW eliminate races and shadowing. |
| 6. Clock Skew | Raw wall-clock `updated_at_ms` with cursor-only fix | Zero timestamp logic | Lagging devices lose newer causal edits under LWW | **Rejected.** Bounded HLC watermark encoded in existing `updated_at_ms` preserves causal ordering with zero C ABI or schema change. |
| 7. Backup Format | Streamed v2 `.kunnash.zip` via Android `java.util.zip` | Handles large photo archives without base64 heap spike | Dual-format parser and native archive scope inside this hardening pass | **Deferred.** Symmetric `20 MiB` cap on existing v1 JSON prevents budget-device OOM while keeping v1 compatibility; streamed ZIP is listed under Future Improvements. |
| 8. Token Storage | `flutter_secure_storage` (Android Keystore) | Hardware-backed encryption of bearer token | Extra native plugin and Keystore-invalidation recovery paths | **Deferred.** App-private storage plus `android:allowBackup="false"` and `dataExtractionRules` prevents backup leakage; Keystore plugin is listed under Future Improvements. |

---

## Non-Functional Requirements

*   **Security & Privacy:** Non-empty asset IDs must match the shared ASCII identifier policy on both client and server. Remote JSON deserializers must never populate local paths or synced flags. Android release builds deny non-loopback cleartext HTTP, disable Auto Backup and device-transfer extraction, and rely on Android FBE (mandatory on Android 10+ / API 29+) for storage at rest. Exported and imported v1 backups are capped symmetrically at `20 MiB`. Self-hosted servers refuse non-loopback binding unless `KUNNASH_AUTH_TOKEN` is set (or explicit unauthenticated opt-in is enabled) and require upstream TLS termination in production. No signing keys or secrets are committed.
*   **Performance & Latency:** Baseline target is a mid-range `arm64-v8a` Android device holding `5,000` transactions across `200` contacts. Aggregated summary reload must complete in under `50 ms` via indexed SQLite grouping. Contact and transaction scrolling must run zero synchronous filesystem existence checks on the Flutter UI thread, targeting under `16 ms` per frame. Google Drive sync executes one paginated listing pass per cycle rather than per-image lookup queries.
*   **Rollout & Rollback:**
    *   *Client SQLite v3 to v4:* Additive index creation (plus dropping the redundant single-column `idx_tx_contact` index covered by the `(contact_id, deleted)` prefix). Because `sqflite` throws on version downgrade (`v4 -> v3`) when `onDowngrade` is unset, rolling back the Android APK requires uninstalling and restoring from a local JSON backup (or shipping a forward fix). Export a local JSON backup before upgrading.
    *   *Blood Server:* Copy `blood_server/data/kunnash.db` before upgrading. Schema migration adds `sync_seq`, `meta`, `store_epoch`, and backfills existing rows inside one immediate transaction. Rolling back to the prior server binary drops bearer authentication and `sync_seq` enforcement, so rollback must remain restricted to loopback or behind a protected reverse proxy until patched.
    *   *Backup Compatibility:* Existing v1 JSON files (`kunnash_ledger_v1.json`) under `20 MiB` remain readable without migration.

---

## Risks & Mitigations

| Risk | Impact | Mitigation |
| --- | --- | --- |
| `bsqlite` WAL reaches its 262,144-frame cap (1 GiB at 4 KiB pages) or uncheckpointed WAL grows | Write failure (`Error.ResourceLimit`) and disk bloat | Keep transactions brief, close gracefully on shutdown so `bsqlite` checkpoints, and document periodic full WAL checkpoint maintenance. |
| Google Drive API rate limits or accumulation of orphaned `kunnash_device_*.json` files | Temporary `429` sync failures or slower listing | Paginate one listing call per sync, skip uploads when clean, and retain per-device files compactly (only one file per active install). |
| TLS reverse-proxy setup burden for non-technical self-hosted merchants | Higher initial setup effort than plain LAN HTTP | Default users to Google Drive `appDataFolder` sync; document Caddy/Nginx TLS setup and `adb reverse` for local testing in [README.md](README.md). |
| `20 MiB` symmetric backup cap blocks heavy-photo merchants | Export/import rejected above cap | Show a clear Arabic size message directing users to prune old photos or use Drive sync; track streamed `.kunnash.zip` under Future Improvements. |
| Client APK rollback (`v4 -> v3`) fails to open upgraded SQLite DB | App startup crash after downgrade | Require exporting a verified local backup prior to upgrades and document forward-fix or clean-reinstall recovery. |
| `blood_server` rollback drops bearer authentication and `sync_seq` | Unauthenticated exposure and stale client cursors | Back up `kunnash.db` before upgrades, restrict rolled-back servers to loopback, and rely on `store_epoch` to force safe re-sync when upgraded again. |
| Release built locally without `key.properties` falls back to debug key | APK signed with debug keystore instead of production key | Emit a Gradle warning locally and fail fast with `GradleException` when `CI=true` or `KUNNASH_REQUIRE_RELEASE_SIGNING=1`. |
| App is force-stopped by user or OS before 3-minute timer fires | Pending changes wait until next app launch | Bounded 10-minute max-wait ensures continuous foreground editing syncs; unsynced badge persists across restarts; `WorkManager` tracked under Future Improvements. |

## Code Review Checklist Summary

| Category | Status in Current Codebase | Key Findings Addressed |
| --- | --- | --- |
| **Functionality & Sync** | Needs fixes | Clock-skew push/pull and LWW inversion, silent server drops, coupled media failure, Drive duplicate-file shadowing and overwrites, dead `forceDownloadAll`, `getUnsyncedCount` mismatch, debounce starvation, non-atomic delete/restore, resurrection on replace, contradictory Arabic receipt text. |
| **Security** | Critical gaps | Asset-ID path traversal, remote `fromJson` path injection, fail-open `blood_server` + wildcard CORS + SQLite error leakage, global cleartext HTTP, missing `allowBackup="false"` / `dataExtractionRules`, root `FileProvider`, unvalidated share paths, uncapped SAF import, debug release signing. |
| **Performance** | Needs fixes | Server RAM mirror + full-table rewrite + quadratic loops, client double full-table load, UI-thread `existsSync()`, Drive N+1 lookups, UI-thread SAF copies, in-memory base64 backup inflation (`3x–6x` heap). |
| **Code Quality & Architecture** | Needs refactor | Tightly coupled `LedgerController`, `_FakeLedgerController` test workaround, duplicated media-sync loops, missing cross-target parity fixture, dead `engineVersion;` calls, undisposed `TextEditingController`s, substring banner styling, unguarded `_dialPhone`. |
| **Tests** | Partial (18 Flutter + 8 Blood passing) | Missing real `LedgerController` orchestration, real SQLite tests, HLC clock skew, in-flight edits, path traversal, Drive multi-device merge, server auth/`sync_seq`/`store_epoch`, and UI regression tests. |
| **Documentation** | Updates required post-hardening | [README.md](README.md) and [SECURITY.md](SECURITY.md) require updates for HTTPS-only remote policy, `KUNNASH_AUTH_TOKEN`, `KUNNASH_BIND_ALL`, `KUNNASH_ALLOW_UNAUTHENTICATED`, `key.properties`, `allowBackup="false"`, `20 MiB` backup cap, and `LocalDatabase` naming. |

--------------------------------------------------------------------------------

## Future Improvements

*   **Background Sync After Swipe-Away:** Add Android `WorkManager` constrained periodic sync so edits flush even if the merchant swipes the app from recents (note: OS **Force stop** still suspends `WorkManager` until relaunch).
*   **Encrypted Portable Backups:** Offer an optional passphrase-encrypted `.kunnash.enc` archive (AES-256-GCM with Argon2id/PBKDF2) aligned with Alternative 3 for safer sharing over messaging apps.
*   **Streamed v2 ZIP Backups:** Add a streamed `.kunnash.zip` format (`manifest.json` plus raw image entries via Android `java.util.zip`) to lift the `20 MiB` JSON ceiling without heap inflation.
*   **Hardware-Backed Token Storage:** Move `kunnash_server_auth_token` from app-private `SharedPreferences` to Android Keystore via `flutter_secure_storage` with explicit Keystore-reset error handling.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

All file paths below are relative to `kunnash-blood/`. No application file outside this boundary may be modified without updating this plan. Note: `android_app/lib/core/blood_engine.dart` is NOT modified; all C ABI contracts stay frozen at `kunnash_core_version == 100`.

### Target Scope & File Boundary

| Phase | File Path | Action |
| --- | --- | --- |
| 1 | `android_app/lib/models/ledger_models.dart` | Modify |
| 1 | `android_app/lib/data/local_db.dart` | Modify |
| 1 | `android_app/lib/data/local_backup_service.dart` | Modify |
| 1 | `android_app/android/app/src/main/kotlin/com/kunnash/kunnash_blood/MainActivity.kt` | Modify |
| 1 | `android_app/android/app/src/main/res/xml/file_paths.xml` | Modify |
| 1 | `android_app/android/app/src/main/res/xml/network_security_config.xml` | Create |
| 1 | `android_app/android/app/src/main/res/xml/data_extraction_rules.xml` | Create |
| 1 | `android_app/android/app/src/main/AndroidManifest.xml` | Modify |
| 1 | `android_app/android/app/build.gradle.kts` | Modify |
| 2 | `blood_server/store.blood` | Modify |
| 2 | `blood_server/main.blood` | Modify |
| 2 | `android_app/lib/data/media_sync_helper.dart` | Create |
| 2 | `android_app/lib/data/sync_service.dart` | Modify |
| 2 | `android_app/lib/data/google_drive_sync.dart` | Modify |
| 2 | `android_app/lib/data/local_db.dart` | Modify (Phase 2 additions) |
| 3 | `android_app/lib/domain/ports.dart` | Create |
| 3 | `android_app/lib/state/ledger_controller.dart` | Modify |
| 3 | `android_app/lib/ui/home_screen.dart` | Modify |
| 3 | `android_app/lib/ui/contact_detail_screen.dart` | Modify |
| 3 | `android_app/lib/ui/contact_avatar.dart` | Modify |
| 3 | `android_app/lib/ui/add_transaction_sheet.dart` | Modify |
| 3 | `android_app/lib/ui/whatsapp_receipt_sheet.dart` | Modify |
| 3 | `android_app/lib/ui/settings_screen.dart` | Modify |
| 4 | `fixtures/core_parity.json` | Create |
| 4 | `android_app/pubspec.yaml` | Modify |
| 4 | `android_app/test/kunnash_test.dart` | Modify |
| 4 | `android_app/test/security_sync_test.dart` | Create |
| 4 | `blood_server/store_tests.blood` | Modify |
| 4 | `README.md` | Modify |
| 4 | `SECURITY.md` | Modify |

---

### Phase 1: Security and Data Integrity Hardening

#### 1. `android_app/lib/models/ledger_models.dart` (Modify)

*   Add top-level asset identifier validator:
    ```dart
    final RegExp _safeAssetIdRegex = RegExp(r'^[A-Za-z0-9_-]{1,96}$');
    bool isSafeAssetId(String id) => _safeAssetIdRegex.hasMatch(id);
    ```
*   Add `Contact.fromRemoteJson(Map<String, dynamic> m)` and have `Contact.fromJson(Map<String, dynamic> m)` delegate to `Contact.fromRemoteJson(m)`:
    *   Require `m['id']` to be a `String` with `trim().isNotEmpty` (throw `FormatException('Invalid contact id')` otherwise).
    *   Require `m['ledger_type']` (when present) to be `'customer'` or `'supplier'` (throw `FormatException('Invalid ledger_type')` otherwise).
    *   Validate `avatar_image_id`: must be `String` (default `''` if null); if non-empty and `!isSafeAssetId(avatarImageId)`, throw `FormatException('Invalid avatar_image_id')`.
    *   Force `avatarImagePath: ''` and `synced: false`.
*   Add `LedgerTransaction.fromRemoteJson(Map<String, dynamic> m)` and have `LedgerTransaction.fromJson(Map<String, dynamic> m)` delegate to `LedgerTransaction.fromRemoteJson(m)`:
    *   Require `m['id']` and `m['contact_id']` to be `String` values with `trim().isNotEmpty` (throw `FormatException` otherwise).
    *   Require `m['direction']` (when present) to be `'gave'` or `'took'` (throw `FormatException('Invalid direction')` otherwise).
    *   Validate `image_id`: must be `String` (default `''` if null); if non-empty and `!isSafeAssetId(imageId)`, throw `FormatException('Invalid image_id')`.
    *   Force `imagePath: ''` and `synced: false`.
*   Document constants in doc comments: `amountPiasters` valid range is `1..=99_999_999_999`; `balanceStatus` returns `1` (receivable / `لك`), `-1` (payable / `عليك`), or `0` (settled / `متصفي`).

#### 2. `android_app/lib/data/local_db.dart` (Modify)

*   Add `@visibleForTesting LocalDatabase.forTesting(Database db, {required String imagesDir})` constructor assigning `_db = db` and `_imagesDirOverride = imagesDir` so unit tests run real SQLite queries and migrations without `path_provider`.
*   Add `onOpen: (db) async { if (db.path != ':memory:' && db.path.isNotEmpty) { await db.execute('PRAGMA journal_mode=WAL'); } }` to `openDatabase`.
*   Bump SQLite schema version from `3` to `4`.
    *   In `onCreate`, omit the single-column `idx_tx_contact` and create:
        *   `CREATE INDEX IF NOT EXISTS idx_tx_contact_deleted ON transactions(contact_id, deleted)`
        *   `CREATE INDEX IF NOT EXISTS idx_tx_synced ON transactions(synced)`
        *   `CREATE INDEX IF NOT EXISTS idx_contacts_ledger_deleted ON contacts(ledger_type, deleted)`
        *   `CREATE INDEX IF NOT EXISTS idx_contacts_synced ON contacts(synced)`
    *   In `onUpgrade` (when `oldVersion < 4`), drop the redundant single-column index (`DROP INDEX IF EXISTS idx_tx_contact`) and create the same four indexes (`idx_tx_contact_deleted` covers `contact_id` queries as its leftmost prefix).
*   In `saveLocalImageCopy(String imageId, String sourcePath)`:
    *   Guard with `if (!isSafeAssetId(imageId)) throw ArgumentError.value(imageId, 'imageId', 'Unsafe image ID');`.
    *   Verify `p.normalize(destPath).startsWith('${p.normalize(dir)}${p.separator}')`.
*   In `saveDownloadedImage(String imageId, String mime, String dataB64, {bool markAsUploaded = true})`:
    *   Guard with `if (!isSafeAssetId(imageId)) throw ArgumentError.value(imageId, 'imageId', 'Unsafe image ID');`.
    *   Compute `ext` (`.png`, `.webp`, or `.jpg`) and `destPath = p.join(dir, '$imageId$ext')`. Verify lexically normalized `p.normalize(destPath).startsWith('${p.normalize(dir)}${p.separator}')`.
    *   Decode base64 and write file with `flush: true`, then execute all three DB writes (`UPDATE transactions`, `UPDATE contacts`, `INSERT OR REPLACE INTO pending_uploads`) inside one `await db.transaction(...)`.
*   Update `getUnsyncedCount()` to return `contactsCnt + txsCnt + pendingImgs` (one unsynced transaction with an unuploaded photo contributes `2` to the badge until both record and image finish syncing).
*   Add sync-state query and commit methods:
    *   `Future<List<Contact>> getUnsyncedContacts()` (`WHERE synced = 0`).
    *   `Future<List<LedgerTransaction>> getUnsyncedTransactions()` (`WHERE synced = 0`).
    *   `Future<void> markRecordsSynced({required Map<String, int> contactVersions, required Map<String, int> txVersions})`: one `db.transaction` running `UPDATE contacts SET synced = 1 WHERE id = ? AND updated_at_ms = ?` and `UPDATE transactions SET synced = 1 WHERE id = ? AND updated_at_ms = ?` so edits saved while sync is in flight stay `synced = 0`.
    *   `Future<void> deletePendingUpload(String imageId)`: removes a dangling `pending_uploads` row when no active contact or transaction references it.
    *   `Future<bool> isImageReferencedByActiveRecord(String imageId)`: checks `contacts(avatar_image_id, deleted = 0)` and `transactions(image_id, deleted = 0)`.
    *   Remove dead methods replaced by dirty-flag sync and atomic restore: `getContactsUpdatedSince`, `getTransactionsUpdatedSince`, `markSyncedUpTo`, and `clearAllData`.
*   Add atomic mutation and orphan-cleanup methods:
    *   `Future<List<String>> deleteContactCascade(Contact contact, int nowMs)`: inside `db.transaction`, collect the contact's `avatar_image_id`/`avatar_image_path` and every non-deleted transaction's `image_id`/`image_path` for `contact_id = contact.id`; execute `UPDATE contacts SET deleted = 1, avatar_image_id = '', avatar_image_path = '', updated_at_ms = ?, synced = 0 WHERE id = ?` and `UPDATE transactions SET deleted = 1, image_id = '', image_path = '', updated_at_ms = ?, synced = 0 WHERE contact_id = ? AND deleted = 0`; delete `pending_uploads` rows where `uploaded = 0` for those image IDs; return candidate old file paths.
    *   `Future<List<String>> tombstoneTransaction(LedgerTransaction tx, int nowMs)`: inside `db.transaction`, collect `tx.imageId`/`tx.imagePath`; execute `UPDATE transactions SET deleted = 1, image_id = '', image_path = '', updated_at_ms = ?, synced = 0 WHERE id = ?`; delete matching `pending_uploads` row where `uploaded = 0`; return candidate old file paths.
    *   `Future<List<String>> replaceAllFromBackup({required List<Contact> contacts, required List<LedgerTransaction> transactions, required Map<String, ({String destPath, String mime})> stagedImages, required int tombstoneNowMs})`: inside one `db.transaction`:
        1. Collect all previous `avatar_image_path` and `image_path` values.
        2. Build incoming ID sets (`incomingContactIds`, `incomingTxIds`). Convert any existing non-deleted contact/transaction whose ID is absent from the backup into a tombstone (`UPDATE ... SET deleted = 1, avatar_image_id/image_id = '', avatar_image_path/image_path = '', updated_at_ms = ?, synced = 0 WHERE id = ?`) so cloud sync does not resurrect replaced rows.
        3. Delete all rows from `pending_uploads`.
        4. Upsert every incoming contact and transaction (`INSERT OR REPLACE`) with `synced = 0`, stripping untrusted paths and setting `avatar_image_path` / `image_path` from `stagedImages[imageId]?.destPath ?? ''`.
        5. Insert `pending_uploads(image_id, local_path, mime, uploaded)` with `uploaded = 0` for each entry in `stagedImages`.
        6. Return previous paths not present in surviving rows.
    *   `Future<void> cleanupUnreferencedImages(Iterable<String> candidatePaths)`: after DB commit, delete any candidate file whose lexically normalized path lies inside `p.normalize(imagesDirPath) + p.separator` and is unreferenced by `contacts.avatar_image_path`, `transactions.image_path`, and `pending_uploads.local_path`.

#### 3. `android_app/lib/data/local_backup_service.dart` (Modify)

*   Add `import '../core/blood_engine.dart';`.
*   Define `static const int maxBackupBytes = 20 * 1024 * 1024;` (`20 MiB`).
*   Enforce `maxBackupBytes` symmetrically:
    *   Export (`saveToDevice` and `shareBackup`): check `utf8.encode(jsonStr).length > maxBackupBytes` before writing; throw `const FormatException('حجم النسخة الاحتياطية يتجاوز الحد المسموح (20 ميجابايت)')`.
    *   Import (`pickAndParseBackupFile`): check `await tempFile.length() > maxBackupBytes` before `readAsString()`.
    *   Direct parsing (`BackupPayload.parse`): check `utf8.encode(rawJson).length > maxBackupBytes`.
*   In `BackupPayload.parse(String rawJson)`:
    *   Reject non-`Map` elements inside `contacts`, `transactions`, or `images` with `FormatException` (do not skip invalid items).
    *   Validate every `BackupImageEntry`: require `isSafeAssetId(entry.id)`, non-empty `dataB64`, and `mime` in `const {'image/jpeg', 'image/png', 'image/webp'}`.
    *   Decode contacts via `Contact.fromRemoteJson` and transactions via `LedgerTransaction.fromRemoteJson`.
    *   Reject non-deleted transactions failing `BloodEngine.instance.validateAmount(tx.amountPiasters)` with `FormatException`.
    *   Keep backward compatibility when optional `images` or `settings` keys are absent (e.g., legacy `kunnash_ledger_v1.json`).
*   Add `Future<Directory> _backupsTempDir()` returning `<tempDir>/shared_backups/` (creating if missing) and write both `saveToDevice` and `shareBackup` temporary files there.
*   In `importPayload(BackupPayload payload, {required BackupImportMode mode, required int tombstoneNowMs})`:
    *   For `BackupImportMode.replace`:
        1. Create `<imagesDir>/.staging/<restoreId>/` (UUID). Base64-decode and write every image entry into that staging directory before touching SQLite. If any decode or write fails, delete `.staging/<restoreId>/` and rethrow.
        2. Build `stagedImages` mapping each `imageId` to its final `destPath` (`<imagesDir>/<imageId><ext>`) and `mime`.
        3. Commit `_db.replaceAllFromBackup(...)` inside one SQLite transaction.
        4. Move staged files into `<imagesDir>/`, delete `.staging/<restoreId>/`, and invoke `_db.cleanupUnreferencedImages(removedPaths)`.
    *   For `BackupImportMode.merge`: LWW-merge contacts and transactions with `markAsSynced: false`, then decode and save images via `_db.saveDownloadedImage(..., markAsUploaded: false)`.
*   Temp-file lifecycle (separate bullets):
    *   `saveToDevice` deletes its temp JSON file inside `finally`.
    *   Add public `Future<void> cleanupStaleTempFiles()` deleting files older than 24 hours in both `<tempDir>/shared_backups/` and `<tempDir>/shared_receipts/`, plus subdirectories older than 1 hour in `<imagesDir>/.staging/`.

#### 4. `android_app/android/app/src/main/kotlin/com/kunnash/kunnash_blood/MainActivity.kt` (Modify)

*   Add `import java.util.concurrent.Executors`.
*   Add companion constants and process-scoped executor (do not shut down in `onDestroy()` so screen rotation does not abort active SAF copies):
    ```kotlin
    companion object {
        private const val MAX_IMPORT_BYTES: Long = 20L * 1024L * 1024L
        private val ioExecutor = Executors.newSingleThreadExecutor()
    }
    ```
*   In `onActivityResult` for `reqCreateBackup`: capture `val appCtx = applicationContext`, execute stream copy and `queryDisplayName(uri)` on `ioExecutor`, then post `res.success`/`res.error` via `runOnUiThread` guarded by `if (!isFinishing && !isDestroyed)`.
*   In `onActivityResult` for `reqOpenBackup`: capture `val appCtx = applicationContext`, call `val backupsDir = File(appCtx.cacheDir, "shared_backups").apply { mkdirs() }`, copy into `File(backupsDir, "kunnash_import_${System.currentTimeMillis()}.json")` on `ioExecutor` using an `8 KiB` buffer loop tracking `totalBytes`. When `totalBytes > MAX_IMPORT_BYTES`, close streams, delete the partial file, and post `res.error("FILE_TOO_LARGE", "Backup file exceeds 20 MiB limit", null)` guarded by `if (!isFinishing && !isDestroyed)`.
*   Path containment checks:
    *   In `shareBackupFile`: verify `file.canonicalPath.startsWith(File(cacheDir, "shared_backups").canonicalPath + File.separator)`.
    *   In `shareImage`: verify `file.canonicalPath.startsWith(File(cacheDir, "shared_receipts").canonicalPath + File.separator)`.
*   Retain `super.onActivityResult(requestCode, resultCode, data)` for unrelated request codes.

#### 5. `android_app/android/app/src/main/res/xml/file_paths.xml` (Modify)

*   Replace root `.` entries and remove `<files-path>`:
    ```xml
    <?xml version="1.0" encoding="utf-8"?>
    <paths>
        <cache-path name="shared_receipts" path="shared_receipts/" />
        <cache-path name="shared_backups" path="shared_backups/" />
    </paths>
    ```

#### 6. `android_app/android/app/src/main/res/xml/network_security_config.xml` (Create)

*   Deny cleartext by default; allow cleartext only on local development loopback hosts:
    ```xml
    <?xml version="1.0" encoding="utf-8"?>
    <network-security-config>
        <base-config cleartextTrafficPermitted="false" />
        <domain-config cleartextTrafficPermitted="true">
            <domain includeSubdomains="false">10.0.2.2</domain>
            <domain includeSubdomains="false">127.0.0.1</domain>
            <domain includeSubdomains="false">localhost</domain>
        </domain-config>
    </network-security-config>
    ```

#### 7. `android_app/android/app/src/main/res/xml/data_extraction_rules.xml` (Create)

*   Exclude app databases and `SharedPreferences` from cloud backup and device transfer on Android 12+ (API 31+):
    ```xml
    <?xml version="1.0" encoding="utf-8"?>
    <data-extraction-rules>
        <cloud-backup>
            <exclude domain="database" path="." />
            <exclude domain="sharedpref" path="." />
        </cloud-backup>
        <device-transfer>
            <exclude domain="database" path="." />
            <exclude domain="sharedpref" path="." />
        </device-transfer>
    </data-extraction-rules>
    ```

#### 8. `android_app/android/app/src/main/AndroidManifest.xml` (Modify)

*   Remove `android:usesCleartextTraffic="true"` from `<application>`.
*   Add to `<application>`:
    *   `android:networkSecurityConfig="@xml/network_security_config"`
    *   `android:allowBackup="false"`
    *   `android:fullBackupContent="false"`
    *   `android:dataExtractionRules="@xml/data_extraction_rules"`

#### 9. `android_app/android/app/build.gradle.kts` (Modify)

*   Import `java.io.FileInputStream`, `java.util.Properties`, and `org.gradle.api.GradleException`.
*   Check `val keystorePropsFile = rootProject.file("key.properties")`:
    *   When present: load properties; require non-blank `storeFile`, `storePassword`, `keyAlias`, `keyPassword`; resolve `val resolvedStore = rootProject.file(storeFilePath)`; throw `GradleException` if any key is missing/blank or `!resolvedStore.exists()`. Create `signingConfigs.create("release")` and assign it in `buildTypes.release`.
    *   When absent: if `System.getenv("CI") == "true" || System.getenv("KUNNASH_REQUIRE_RELEASE_SIGNING") == "1"`, throw `GradleException("Release signing key.properties is required")`; otherwise use `signingConfigs.getByName("debug")` and emit `logger.warn("Using debug signing for release build (key.properties not found)")`.

---

### Phase 2: Sync Protocol and Performance Optimization

All Blood v0.0.26 APIs below (`http.Request.bearer`, `http.LOOPBACK`, `http.ANY_ADDR`, `std.crypto.ct_eq`, `bsqlite.Database.set_busy_timeout`, `bsqlite.Database.transaction_immediate`, `PRAGMA journal_mode=WAL`, `PRAGMA table_info`, `ALTER TABLE ... ADD COLUMN`, `std.sys.Random.bytes`, and `std.sys.Stdio.eprintln`) were verified against the installed toolchain in WSL Ubuntu.

#### 1. `blood_server/store.blood` (Modify)

*   Remove `StoreState.contacts` and `StoreState.transactions` RAM mirrors. Replace `StoreState` with:
    ```blood
    pub struct StoreConfig {
        pub db_path: str
        pub uploads_dir: str
    }
    ```
    (wrapped in `std.sync.Shared<std.sync.Mutex<StoreConfig>>` in `main.blood` to serialize writes).
*   Add `pub sync_seq: i64 = 0` to `Contact` and `LedgerTx`.
*   Update sync wire structs:
    *   `SyncRequest`: add `pub since_seq: i64 = 0` (retain `pub since_ms: i64 = 0` for v1 client fallback).
    *   `SyncResponse`: `server_time_ms: i64`, `server_seq: i64`, `store_epoch: str`, `contacts: Vec<Contact>`, `transactions: Vec<LedgerTx>`, `applied_contacts: i64`, `applied_transactions: i64`, `accepted_contact_ids: Vec<str>`, `accepted_tx_ids: Vec<str>`, `rejected_contact_ids: Vec<str>`, `rejected_tx_ids: Vec<str>`.
*   Add `pub fn open_db(db_path: str) -> bsqlite.Database needs { std.sys.Fs } fails { bsqlite.Error }`:
    *   Calls `bsqlite.Database.open_rw(db_path)?`.
    *   Calls `bsqlite.Database.set_busy_timeout(mut db, std.time.millis(5000))`.
    *   Executes `let _ = db.exec("PRAGMA journal_mode=WAL;")?`.
*   Update `pub fn ensure_schema(mut db: bsqlite.Database) needs { std.sys.Fs, std.sys.Random } fails { bsqlite.Error, std.os.Errno }`:
    1. Create `contacts`, `transactions` (including `sync_seq INTEGER NOT NULL DEFAULT 0`), and `meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)`.
    2. Query `db.query("PRAGMA table_info(contacts)")?` and `db.query("PRAGMA table_info(transactions)")?`; if column name `"sync_seq"` is absent, execute `ALTER TABLE contacts ADD COLUMN sync_seq INTEGER NOT NULL DEFAULT 0` / `ALTER TABLE transactions ADD COLUMN sync_seq INTEGER NOT NULL DEFAULT 0`.
    3. After `ALTER TABLE`, execute `CREATE INDEX IF NOT EXISTS idx_contacts_seq ON contacts(sync_seq)` and `CREATE INDEX IF NOT EXISTS idx_tx_seq ON transactions(sync_seq)`.
    4. Inside `db.transaction_immediate(...)`:
        *   If `meta('store_epoch')` is missing, generate `16` bytes via `std.sys.Random.bytes(16)?`, encode as 32 lowercase hex characters, and insert `('store_epoch', epoch)`.
        *   Read `meta('last_seq')` (default `0` if missing).
        *   Backfill any `contacts` or `transactions` rows where `sync_seq = 0`, ordered by `updated_at_ms ASC, id ASC`, assigning monotonic `last_seq + 1..N`.
        *   Persist `('last_seq', show(last_seq))` via `INSERT OR REPLACE INTO meta`.
*   Implement `pub fn merge_sync_db(mut db: bsqlite.Database, req: SyncRequest, now_ms: i64) -> SyncResponse needs { std.sys.Fs } fails { bsqlite.Error }`:
    *   Execute inside `db.transaction_immediate(...)` so any error rolls back atomically (zero split-brain).
    *   Read `last_seq` and `store_epoch` from `meta`.
    *   For each incoming contact: validate `!inc.id.trim().is_empty()`, `inc.ledger_type == "customer" || inc.ledger_type == "supplier"`, and `inc.avatar_image_id.is_empty() || is_safe_upload_id(inc.avatar_image_id)`. Invalid rows push `inc.id` to `rejected_contact_ids` and continue. Valid rows query `SELECT updated_at_ms, deleted FROM contacts WHERE id = ?`, apply `lww_winner`, and on insert or `winner == 2` increment `last_seq`, execute parameterized upsert with `sync_seq = last_seq`, increment `applied_contacts`, and push `inc.id` to `accepted_contact_ids`. When valid and superseded by an equal or newer server row, also push `inc.id` to `accepted_contact_ids` so the client clears its dirty flag after pulling the newer server row.
    *   Apply the equivalent validation and upsert loop for incoming transactions (requiring `!inc.id.trim().is_empty()`, `!inc.contact_id.trim().is_empty()`, `inc.direction == "gave" || inc.direction == "took"`, `inc.image_id.is_empty() || is_safe_upload_id(inc.image_id)`, and `inc.deleted || is_valid_amount(inc.amount_piasters)`).
    *   Persist updated `meta('last_seq')`.
    *   Query pull deltas via `contacts_since_seq_db(mut db, req.since_seq, req.since_ms)` and `txs_since_seq_db(mut db, req.since_seq, req.since_ms)`:
        *   If `since_seq > 0`: `WHERE sync_seq > ? ORDER BY sync_seq ASC`.
        *   Else if `since_ms > 0`: `WHERE updated_at_ms > ? ORDER BY sync_seq ASC`.
        *   Else: return all rows ordered by `sync_seq ASC`.
*   Replace `build_contact_views` with `pub fn build_contact_views_db(mut db: bsqlite.Database) -> Vec<ContactView> needs { std.sys.Fs } fails { bsqlite.Error }` using one SQL `LEFT JOIN transactions t ON t.contact_id = c.id AND t.deleted = 0 WHERE c.deleted = 0 GROUP BY c.id`.
*   Replace `list_active_txs` with `pub fn list_active_txs_db(mut db: bsqlite.Database, contact_filter: str) -> Vec<LedgerTx> needs { std.sys.Fs } fails { bsqlite.Error }` joining `INNER JOIN contacts c ON c.id = t.contact_id AND c.deleted = 0 WHERE t.deleted = 0` (plus `AND t.contact_id = ?` when `contact_filter` is non-empty).

#### 2. `blood_server/main.blood` (Modify)

*   Remove `add_cors`, all `Access-Control-*` headers, and all five `OPTIONS` routes (`91..=95`).
*   Read startup environment variables:
    *   `KUNNASH_AUTH_TOKEN` (default `""`).
    *   `KUNNASH_BIND_ALL` (`"1"` binds `http.ANY_ADDR`; otherwise binds `http.LOOPBACK`).
    *   `KUNNASH_ALLOW_UNAUTHENTICATED` (must equal `"1"` to allow `KUNNASH_BIND_ALL=1` with an empty `KUNNASH_AUTH_TOKEN`; otherwise call `std.sys.Stdio.eprintln(...)` and return exit code `1`).
*   Add helper `priv fn is_authorized(req: http.Request, expected_token: str) -> bool`: returns `true` if `expected_token.is_empty()`; otherwise checks `if req.bearer() is .Some(tok) { std.crypto.ct_eq(std.bytes.of_str(tok).view_of(), std.bytes.of_str(expected_token).view_of()) } else { false }`.
*   Change layer signature to `priv layer KunnashApp(store_lock: std.sync.Shared<std.sync.Mutex<StoreConfig>>, auth_token: str): http.App needs { std.sys.Fs, std.sys.Clock, std.sys.Random, std.sys.Stdio }`.
*   Check `is_authorized(req, auth_token)` before handling `POST /api/sync`, `GET /api/contacts`, `GET /api/transactions`, `POST /api/uploads/{id}`, and `GET /api/uploads/{id}`; return HTTP `401` JSON error (`"unauthorized"`) on failure. Keep `GET /api/health` public.
*   Initialize schema once at startup via `open_db` + `ensure_schema`.
*   In `POST /api/sync`, `GET /api/contacts`, and `GET /api/transactions`: log `bsqlite.error_text(e)` via `std.sys.Stdio.eprintln(...)` and return `json_err(500, "internal storage error")`.
*   In `POST /api/uploads/{id}`: reject `up_req.data_b64.len() > 12 * 1024 * 1024` (~9 MiB decoded, below `http.Config { max_body: 16 * 1024 * 1024 }`) with HTTP `413` JSON error; log file write errors to `std.sys.Stdio.eprintln(...)` and return HTTP `500` `"internal storage error"`.

#### 3. `android_app/lib/data/media_sync_helper.dart` (Create)

*   Define `MediaSyncOutcome` (`uploadedImages`, `downloadedImages`, `failedImageUploads`, `mediaError`).
*   Define `Future<MediaSyncOutcome> syncMediaAttachments(...)`:
    *   Accepts `LocalDatabase db`, `Future<bool> Function(String imageId, String mime, List<int> bytes) upload`, `Future<({String mime, String dataB64})?> Function(String imageId) download`, and `bool forceDownloadMissing`.
    *   Upload loop: wrap each item in `try/catch`. When the local file is missing, check `await db.isImageReferencedByActiveRecord(imageId)`: if active, increment `failedImageUploads` (never mark `uploaded = 1`); if unreferenced, call `await db.deletePendingUpload(imageId)`. When upload returns `true`, call `await db.markImageUploaded(imageId)` and increment `uploadedImages`; otherwise increment `failedImageUploads`.
    *   Download loop: collect `image_id` from active transactions whose parent contact is active (`deleted = 0`) and `avatar_image_id` from active contacts whenever local path is empty or file is missing (or `forceDownloadMissing && !await File(path).exists()`). Check `if (!isSafeAssetId(imageId)) continue;` before calling `download(imageId)`. Wrap each download/save in `try/catch`, accumulating `failedImageUploads`/`mediaError` without aborting remaining files.

#### 4. `android_app/lib/data/sync_service.dart` (Modify)

*   Expand `SyncResult`:
    *   `recordsOk` (`bool`), `ok` (`recordsOk && failedImageUploads == 0 && mediaError == null`), `failedImageUploads` (`int`), `mediaError` (`String?`), `serverSeq` (`int`), `serverEpoch` (`String`), `serverEpochChanged` (`bool`), `maxRemoteUpdatedAtMs` (`int`), `syncedContactVersions` (`Map<String, int>`), `syncedTxVersions` (`Map<String, int>`).
*   Add `int sinceSeq = 0` and `String authToken = ''` to `SyncClient.pushAndPull`; add `String authToken = ''` to `SyncClient.uploadImage` and `SyncClient.downloadImage`. Trim `authToken`; attach `'Authorization': 'Bearer $trimmed'` only when non-empty.
*   Add `int lastSyncSeq = 0`, `String authToken = ''`, and `String expectedServerEpoch = ''` to `SyncService.syncAll`:
    1. Load outgoing rows via `_db.getUnsyncedContacts()` and `_db.getUnsyncedTransactions()` and capture `pushedContactVersions` / `pushedTxVersions` (`id -> updatedAtMs`).
    2. Call `_client.pushAndPull(...)`. Parse `server_time_ms` (fallback `DateTime.now().millisecondsSinceEpoch`), `server_seq` (default `0`), `store_epoch` (default `''`), `accepted_contact_ids`, `accepted_tx_ids`, and decode remote rows via `Contact.fromRemoteJson` / `LedgerTransaction.fromRemoteJson`. Track `maxRemoteUpdatedAtMs`.
    3. Compute `serverEpochChanged = expectedServerEpoch.isNotEmpty && serverEpoch.isNotEmpty && expectedServerEpoch != serverEpoch`. If changed, return `recordsOk: false, ok: false, serverEpoch: serverEpoch, serverEpochChanged: true` without advancing cursors or clearing dirty flags so `LedgerController` resets `lastSyncSeq = 0` and re-syncs once.
    4. Merge pulled rows into SQLite. Build `syncedContactVersions` and `syncedTxVersions` containing only IDs listed in `accepted_contact_ids` / `accepted_tx_ids` (falling back to all pushed IDs only if a legacy server omits both keys).
    5. Run `syncMediaAttachments(...)` with `_client.uploadImage` and `_client.downloadImage`. Return `recordsOk: true` with `syncedContactVersions`, `syncedTxVersions`, `serverSeq`, and `serverEpoch` even if `failedImageUploads > 0`, setting `ok: false` and `mediaError` when media fails.
*   Remove the unused `BloodEngine.instance.engineVersion;` statement.

#### 5. `android_app/lib/data/google_drive_sync.dart` (Modify)

*   Add `class DriveFileMeta { const DriveFileMeta({required this.id, required this.name, this.modifiedTime}); }`.
*   Add `static String deviceLedgerFileName(String deviceId)`: validate `isSafeAssetId(deviceId)` (throw `ArgumentError` if unsafe) and return `'kunnash_device_$deviceId.json'`.
*   Add `Future<List<DriveFileMeta>> listAppDataFiles(Map<String, String> authHeaders)`: paginate `GET https://www.googleapis.com/drive/v3/files` with unencoded query map `{'spaces': 'appDataFolder', 'q': 'trashed = false', 'fields': 'nextPageToken,files(id,name,modifiedTime)', 'pageSize': '100'}` (adding `pageToken` when non-empty).
*   Keep `upsertJsonFile` returning `Future<String>` so existing callers and tests remain compatible.
*   Add optional `Future<Map<String, String>?> Function()? authHeadersProvider` constructor parameter on `GoogleDriveSyncService` for unit testing without mocking `GoogleSignIn`.
*   Update `GoogleDriveSyncService.syncAll({required String deviceId, required int lastSyncMs, bool forceDownloadAll = false})`:
    1. Obtain `authHeaders` from `authHeadersProvider` (if supplied) or `_googleSignIn`.
    2. Call `listAppDataFiles(authHeaders)` once and group entries by filename (`Map<String, List<DriveFileMeta>>`).
    3. Download and LWW-merge every file matching `kunnash_device_*.json` (skipping the device's own file unless `forceDownloadAll` or local contact table is empty) plus every legacy `kunnash_ledger_v1.json` file (read-only seed). Parse rows via `Contact.fromRemoteJson` / `LedgerTransaction.fromRemoteJson` and track `maxRemoteUpdatedAtMs`.
    4. Load dirty local contacts/transactions (`pushedContactVersions`, `pushedTxVersions`). Let `ownFileName = GoogleDriveClient.deviceLedgerFileName(deviceId)`. Upload `ownFileName` only if dirty records exist or `filesByName[ownFileName]` is empty (when updating, pick the most recently modified `DriveFileMeta.id`).
    5. Run `syncMediaAttachments(...)` using `filesByName` (zero per-image `findFileId` calls; `forceDownloadMissing: forceDownloadAll`).
    6. Return `SyncResult` with split `recordsOk`, `failedImageUploads`, `mediaError`, `maxRemoteUpdatedAtMs`, `syncedContactVersions`, and `syncedTxVersions`.
*   Remove the unused `BloodEngine.instance.engineVersion;` statement.

#### 6. `android_app/lib/data/local_db.dart` (Phase 2 Additions)

*   Implement `Future<Map<LedgerType, List<ContactSummary>>> buildAllSummaries()`:
    ```sql
    SELECT
      c.id, c.ledger_type, c.name, c.phone, c.created_at_ms, c.updated_at_ms,
      c.deleted, c.avatar_preset, c.avatar_image_id, c.avatar_image_path, c.synced,
      COALESCE(SUM(CASE WHEN t.direction = 'gave' THEN t.amount_piasters ELSE 0 END), 0) AS total_given,
      COALESCE(SUM(CASE WHEN t.direction = 'took' THEN t.amount_piasters ELSE 0 END), 0) AS total_received,
      COUNT(t.id) AS tx_count,
      COALESCE(MAX(NULLIF(t.occurred_at_ms, 0)), c.updated_at_ms) AS last_activity_ms,
      MAX(CASE WHEN t.id IS NOT NULL AND t.synced = 0 THEN 1 ELSE 0 END) AS has_unsynced_tx
    FROM contacts c
    LEFT JOIN transactions t ON t.contact_id = c.id AND t.deleted = 0
    WHERE c.deleted = 0
    GROUP BY c.id
    ```
*   Pre-initialize `final grouped = <LedgerType, List<ContactSummary>>{LedgerType.customer: [], LedgerType.supplier: []};`.
*   Compute `netBalance = BloodEngine.instance.computeBalance(given, recv)` and `balanceStatus = BloodEngine.instance.balanceStatus(netBalance)` per row, sort both lists by `lastActivityMs` descending, and return `grouped`.
*   Keep `Future<List<ContactSummary>> buildSummaries(LedgerType type)` delegating to `(await buildAllSummaries())[type] ?? const []`.

---

### Phase 3: Hexagonal Ports, Controller Decoupling, and UI Fixes

#### 1. `android_app/lib/domain/ports.dart` (Create)

Define complete interfaces and default concrete wrappers inside `ports.dart` (leaving `blood_engine.dart` untouched and using `SharedPreferences.setMockInitialValues` directly in tests):

```dart
import '../data/google_drive_sync.dart';
import '../data/local_backup_service.dart';
import '../data/local_db.dart';
import '../data/sync_service.dart';
import '../models/ledger_models.dart';

abstract interface class LedgerRepository {
  Future<Map<LedgerType, List<ContactSummary>>> buildAllSummaries();
  Future<int> getUnsyncedCount();
  Future<List<LedgerTransaction>> getTransactionsForContact(String contactId);
  Future<void> upsertContact(Contact contact);
  Future<List<String>> deleteContactCascade(Contact contact, int nowMs);
  Future<void> upsertTransaction(LedgerTransaction tx);
  Future<List<String>> tombstoneTransaction(LedgerTransaction tx, int nowMs);
  Future<String> saveLocalImageCopy(String imageId, String sourcePath);
  Future<void> markRecordsSynced({
    required Map<String, int> contactVersions,
    required Map<String, int> txVersions,
  });
  Future<void> cleanupUnreferencedImages(Iterable<String> candidatePaths);
}

abstract interface class BloodServerSyncPort {
  Future<bool> testConnection(String serverUrl);
  Future<SyncResult> syncAll({
    required String serverUrl,
    required String deviceId,
    required int lastSyncMs,
    required int lastSyncSeq,
    required String authToken,
    required String expectedServerEpoch,
  });
}

abstract interface class GoogleDriveSyncPort {
  GoogleAccountInfo? get currentAccount;
  Future<GoogleAccountInfo?> signIn();
  Future<GoogleAccountInfo?> signInSilently();
  Future<void> signOut();
  Future<SyncResult> syncAll({
    required String deviceId,
    required int lastSyncMs,
    bool forceDownloadAll = false,
  });
}

abstract interface class BackupGateway {
  Future<BackupExportResult> saveToDevice({
    required String deviceId,
    required String businessName,
    required String currency,
  });
  Future<BackupExportResult> shareBackup({
    required String deviceId,
    required String businessName,
    required String currency,
  });
  Future<BackupPayload?> pickAndParseBackupFile();
  Future<BackupImportResult> importPayload(
    BackupPayload payload, {
    required BackupImportMode mode,
    required int tombstoneNowMs,
  });
  Future<void> cleanupStaleTempFiles();
}
```

Include concrete default adapter classes in `ports.dart`: `LocalDatabaseRepository(LocalDatabase db)`, `DefaultBloodServerSyncPort(SyncService service)`, `DefaultGoogleDriveSyncPort(GoogleDriveSyncService service)`, and `DefaultBackupGateway(LocalBackupService service)`.

#### 2. `android_app/lib/state/ledger_controller.dart` (Modify)

*   Constructor accepts optional `LedgerRepository? repo`, `BloodServerSyncPort? bloodServerSync`, `GoogleDriveSyncPort? googleDriveSync`, `BackupGateway? backupGateway`, `Duration autoSyncDelay = defaultAutoSyncDelay`, and `Duration maxAutoSyncWait = const Duration(minutes: 10)`.
*   Add preference keys and state getters:
    *   `_prefLastSyncSeq = 'kunnash_last_sync_seq'` (`int _lastSyncSeq = 0`, `int get lastSyncSeq`)
    *   `_prefServerEpoch = 'kunnash_server_epoch'` (`String _serverEpoch = ''`, `String get serverEpoch`)
    *   `_prefServerAuthToken = 'kunnash_server_auth_token'` (`String _serverAuthToken = ''`, `String get serverAuthToken`)
    *   `_prefHlcWatermarkMs = 'kunnash_hlc_watermark_ms'` (`int _hlcWatermarkMs = 0`)
*   Add `int _nextHlcMs()` computing `wallMs = DateTime.now().millisecondsSinceEpoch`, advancing `next = math.max(wallMs, _hlcWatermarkMs + 1)` clamped to `math.min(next, wallMs + 86_400_000)`, and persisting `_prefHlcWatermarkMs` asynchronously.
*   In `init()`: load `_lastSyncSeq`, `_serverEpoch`, `_serverAuthToken`, and `_hlcWatermarkMs` from `SharedPreferences`; invoke `await _backupGateway.cleanupStaleTempFiles()` inside `try/catch` (ignoring IO errors).
*   In `reload()`: call `_repo.buildAllSummaries()` once and assign `_customerSummaries` and `_supplierSummaries`.
*   Use `_nextHlcMs()` in `addContact`, `updateContact`, `deleteContact`, `addTransaction`, `updateTransaction`, and `deleteTransaction`.
*   In `updateContact` and `updateTransaction`: track replaced or removed local image paths and call `_repo.cleanupUnreferencedImages([oldPath])` after `upsert*` commits.
*   In `deleteContact`: call `final removed = await _repo.deleteContactCascade(existing, now);` followed by `await _repo.cleanupUnreferencedImages(removed);`.
*   In `deleteTransaction`: call `final removed = await _repo.tombstoneTransaction(existing, now);` followed by `await _repo.cleanupUnreferencedImages(removed);`.
*   In `updateSettings`: add optional `String? serverAuthToken` parameter; when non-null, trim and persist `_prefServerAuthToken`.
*   In `applyLocalBackup`: pass `tombstoneNowMs: _nextHlcMs()`; when `mode == BackupImportMode.replace`, reset `_lastSyncSeq = 0` and persist `_prefLastSyncSeq`.
*   In `scheduleAutoSync()`: track `int? _firstDirtyAtMs`; when scheduling, if `_firstDirtyAtMs == null`, set `_firstDirtyAtMs = now`; compute `remainingMax = (_firstDirtyAtMs! + _maxAutoSyncWait.inMilliseconds) - now`; schedule timer for `Duration(milliseconds: math.max(0, math.min(_autoSyncDelay.inMilliseconds, remainingMax)))`. Clear `_firstDirtyAtMs = null` when timer fires or sync finishes with zero pending items.
*   In `syncNow({bool forceDownloadAll = false, bool allowEpochRetry = true})`:
    *   Pass `lastSyncSeq: forceDownloadAll ? 0 : _lastSyncSeq`, `authToken: _serverAuthToken`, and `expectedServerEpoch: _serverEpoch` to `_bloodServerSync.syncAll`.
    *   If `result.serverEpochChanged && allowEpochRetry`: set `_lastSyncSeq = 0`, persist `_prefLastSyncSeq` and `_prefServerEpoch = result.serverEpoch`, release `_syncInProgress`, and call `syncNow(forceDownloadAll: true, allowEpochRetry: false)` once.
    *   If `result.recordsOk`: call `_repo.markRecordsSynced(contactVersions: result.syncedContactVersions, txVersions: result.syncedTxVersions)`; update `_hlcWatermarkMs = math.max(_hlcWatermarkMs, result.maxRemoteUpdatedAtMs)`; when `result.serverSeq > _lastSyncSeq` (or `forceDownloadAll`), set `_lastSyncSeq = result.serverSeq`; persist `_prefLastSyncMs`, `_prefLastSyncSeq`, `_prefServerEpoch`, and `_prefHlcWatermarkMs`; reload state.
    *   If `result.recordsOk && !result.ok` (media failure): set `_syncStatus = SyncStatus.pending`, `_lastSyncError = result.mediaError`, and call `scheduleAutoSync()`.
    *   If `result.ok && _unsyncedCount == 0`: set `_syncStatus = SyncStatus.synced`, `_lastSyncError = null`, and `_firstDirtyAtMs = null`.

#### 3. `android_app/lib/ui/home_screen.dart` (Modify)

*   Extract `_AddContactSheet` `StatefulWidget` owning `_nameCtrl` and `_phoneCtrl` in `initState()` / `dispose()` (returning the created `Contact` on save).
*   In `_showCloudSyncSheet`: track `bool sheetFeedbackOk = false;` alongside `String? sheetFeedback;`, set `sheetFeedbackOk` explicitly on every assignment (`true` only on confirmed success), and replace the substring check (`errorText.contains('بنجاح') || errorText.contains('تمت')`) with `final isOk = sheetFeedback != null && sheetFeedbackOk;` so `ctrl.lastSyncError` never renders green.

#### 4. `android_app/lib/ui/contact_detail_screen.dart` (Modify)

*   Extract `_EditContactSheet` `StatefulWidget` owning `_nameCtrl` and `_phoneCtrl` in `initState()` / `dispose()` and returning an immutable `_EditContactResult(name, phone, avatarPreset, newPickedPath, removedAvatar)` on save (preventing reading disposed controllers after pop).
*   Remove `File(tx.imagePath).existsSync()` from `itemBuilder`; render `Image.file(File(tx.imagePath), height: 92, width: 132, cacheWidth: 396, fit: BoxFit.cover, errorBuilder: (_, _, _) => const _MissingAttachmentPlaceholder())` (displaying the existing cloud-download icon/label when the file is missing or unreadable).
*   In `_dialPhone`: catch failure, check `if (!mounted) return;`, and show a `SnackBar(content: Text('تعذر فتح تطبيق الاتصال'))`.

#### 5. `android_app/lib/ui/contact_avatar.dart` (Modify)

*   Remove `file.existsSync()` in `ContactAvatar.build()`.
*   When `effectivePath.isNotEmpty`, render `ClipOval(child: Image.file(File(effectivePath), width: radius * 2, height: radius * 2, cacheWidth: (radius * 4).round(), fit: BoxFit.cover, errorBuilder: (_, _, _) => _buildFallback(effectiveName, effectivePreset)))`.

#### 6. `android_app/lib/ui/add_transaction_sheet.dart` (Modify)

*   Remove `File(previewPath).existsSync()` in `build()`.
*   Render `Image.file(File(previewPath), height: 130, width: double.infinity, cacheHeight: 390, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink())`.

#### 7. `android_app/lib/ui/whatsapp_receipt_sheet.dart` (Modify)

*   Save captured PNGs under `<cacheDir>/shared_receipts/kunnash_receipt_$ts.png` (calling `await dir.create(recursive: true)` when missing).
*   Align both PNG card label and WhatsApp text caption:
    *   `s.balanceStatus > 0`: PNG `'المطلوب سداده'` / caption `'المطلوب سداده: $netStr'`.
    *   `s.balanceStatus < 0`: PNG `'رصيد لكم لدينا'` / caption `'رصيد لكم لدينا: $netStr'`.
    *   `s.balanceStatus == 0`: PNG `'الحساب متصفي'` / caption `'الحساب متصفي (0)'`.

#### 8. `android_app/lib/ui/settings_screen.dart` (Modify)

*   Change Blood Server URL `hintText` from the legacy LAN HTTP address to `'https://kunnash.example.com'`.
*   Add `late TextEditingController _tokenCtrl;` initialized from `widget.controller.serverAuthToken` in `initState()` and disposed in `dispose()`.
*   Add obscured LTR `TextField` (`key: const Key('server_auth_token_field')`, `controller: _tokenCtrl`, `obscureText: true`, `textDirection: TextDirection.ltr`, label `'رمز المصادقة (Bearer Token)'`) under Blood Server settings and pass `serverAuthToken: _tokenCtrl.text` to `widget.controller.updateSettings(...)`.

---

### Phase 4: Verification, Parity Fixtures, Tests, and Docs

#### 1. `fixtures/core_parity.json` (Create)

Create shared JSON test vectors covering:
*   `validate_amount`: `0` (false), `-1` (false), `1` (true), `99999999999` (true), `100000000000` (false).
*   `lww_winner`: newer remote (`2`), newer local (`1`), equal timestamp remote tombstone (`2`), equal timestamp local tombstone (`1`), equal identical (`0`).
*   `is_safe_asset_id`: `"img_abc-123_XYZ"` (true), `""` (false), `"../secret"` (false), `"a/b"` (false), `"a\\b"` (false), `"id space"` (false), 97-char string (false).

#### 2. `android_app/pubspec.yaml` (Modify)

*   Add `sqflite_common_ffi: ^2.3.4` under `dev_dependencies`.

#### 3. `android_app/test/security_sync_test.dart` (Create)

Add regression tests covering:
*   `fixtures/core_parity.json` verified against `BloodEngine` and `isSafeAssetId`.
*   `Contact.fromRemoteJson` and `LedgerTransaction.fromRemoteJson`: strips `avatar_image_path`/`image_path`, forces `synced == false`, rejects empty/whitespace/non-`String` IDs, rejects invalid `ledger_type`/`direction`, and rejects traversal image IDs.
*   Real SQLite tests via `sqflite_common_ffi` and `LocalDatabase.forTesting`:
    *   v3-to-v4 migration drops `idx_tx_contact` and creates the four new indexes.
    *   `buildAllSummaries()` matches totals across multiple ledgers, includes `txCount == 0` contacts, sorts by `lastActivityMs DESC`, and sets `hasUnsyncedChanges`.
    *   `getUnsyncedCount()` sums unsynced contacts, unsynced transactions, and pending uploads (`1` photo transaction = `2`).
    *   `markRecordsSynced` leaves in-flight edited rows with newer `updated_at_ms` unsynced.
    *   `deleteContactCascade` atomically tombstones contact and child transactions, clears image IDs, deletes unuploaded `pending_uploads`, and returns candidate paths.
    *   `saveDownloadedImage` rejects traversal IDs and writes inside one DB transaction.
    *   `replaceAllFromBackup` tombstones omitted prior rows and keeps previous data untouched on rollback.
*   `LocalBackupService`: symmetric `20 MiB` cap on export and import, `BackupPayload.parse` rejects non-`Map` entries, empty `dataB64`, disallowed MIME types, and invalid amounts while accepting legacy v1 JSON without `images`/`settings`, and staged image decode failure leaves SQLite intact.
*   Real `LedgerController` with fake 4 ports and `SharedPreferences.setMockInitialValues`:
    *   HLC monotonicity under lagging wall clock and clamping under far-future clock skew.
    *   In-flight edit remains unsynced after `syncNow()`.
    *   `restoreFromCloud()` resets `lastSyncSeq` to `0`.
    *   `store_epoch` change resets `lastSyncSeq` to `0` and retries once.
    *   Split `recordsOk == true` with `failedImageUploads > 0` commits accepted records and retains `SyncStatus.pending`.
    *   Max-wait debounce cap triggers sync within 10 minutes under continuous writes.
*   `SyncClient` and `SyncService` mocks: attaches `Authorization: Bearer <token>`, sends `since_seq`, parses `server_seq` and `accepted_*_ids`, handles HTTP `401` and `500`, and splits media failures from record success.
*   `GoogleDriveClient` and `GoogleDriveSyncService` mocks (via `authHeadersProvider`): issues one paginated `listAppDataFiles` request with unencoded `trashed = false`, merges multiple `kunnash_device_*.json` files plus legacy `kunnash_ledger_v1.json`, skips upload when clean, and downloads missing images when `forceDownloadAll == true`.
*   UI widget tests: `_showCloudSyncSheet` renders `ctrl.lastSyncError` in red (never green), `_editContact` saves without controller-disposal exception, and `WhatsAppReceiptSheet` displays `'المطلوب سداده'` / `'رصيد لكم لدينا'`.

#### 4. `android_app/test/kunnash_test.dart` (Modify)

*   Update `_FakeLedgerController.updateSettings` signature to accept `String? serverAuthToken`.
*   Verify all 18 existing tests pass.

#### 5. `blood_server/store_tests.blood` (Modify)

Use positional call syntax (no named keyword arguments) against `bsqlite.Database.open_memory_rw()` and `std.r#test.TempDir` file reopen tests:
*   `sync_seq` backfill (`1..N`) and monotonic cursor returning a backdated offline transaction via `txs_since_seq_db(mut db, prev_seq, prev_ms)`.
*   `store_epoch` persists unchanged across DB close and reopen.
*   `merge_sync_db` rejects invalid `avatar_image_id`, `image_id`, and out-of-range amounts in `rejected_contact_ids` / `rejected_tx_ids`.
*   `list_active_txs_db` excludes transactions whose parent contact is tombstoned.
*   `build_contact_views_db` computes `total_given == 50000`, `total_received == 20000`, `balance == 30000`.
*   `fixtures/core_parity.json` parity test verifying `is_valid_amount`, `lww_winner`, and `is_safe_upload_id`.
*   Auth test verifying `is_authorized` accepts matching bearer token and rejects missing/wrong tokens.

#### 6. `README.md` and `SECURITY.md` (Modify)

*   Update both docs to describe HTTPS-only non-loopback Android policy (`adb reverse` and TLS reverse proxy setup), `KUNNASH_AUTH_TOKEN`, `KUNNASH_BIND_ALL`, `KUNNASH_ALLOW_UNAUTHENTICATED`, `key.properties` / `KUNNASH_REQUIRE_RELEASE_SIGNING`, `android:allowBackup="false"`, the `20 MiB` local backup limit, and rename `LocalDb` references to `LocalDatabase`.

#### 7. Verification Commands & Prerequisites

**Prerequisites:** Windows PowerShell 5.1, Flutter 3.50+ / Dart 3.14+, JDK 17 (`C:\Program Files\Android\Android Studio\jbr`), and WSL `Ubuntu` with Blood v0.0.26 at `/home/elsultan/.blood/bin/blood`.

*   **Static Analysis:** `cd C:\Users\ElSultan\.gemini\antigravity\scratch\kunnash-blood\android_app; flutter analyze --no-fatal-infos` — pass criterion: `0` errors, `0` warnings.
*   **Flutter Tests:** `cd C:\Users\ElSultan\.gemini\antigravity\scratch\kunnash-blood\android_app; flutter test` — pass criterion: `18` existing + all new tests in `security_sync_test.dart` pass.
*   **Blood Core Check & Tests:** `wsl -d Ubuntu --cd /mnt/c/Users/ElSultan/.gemini/antigravity/scratch/kunnash-blood/blood_core /bin/sh -c 'PATH="$HOME/.blood/bin:$PATH" blood check && PATH="$HOME/.blood/bin:$PATH" blood test'` — pass criterion: exit `0`, `5/5` tests pass.
*   **Blood Server Check & Tests:** `wsl -d Ubuntu --cd /mnt/c/Users/ElSultan/.gemini/antigravity/scratch/kunnash-blood/blood_server /bin/sh -c 'PATH="$HOME/.blood/bin:$PATH" blood check && PATH="$HOME/.blood/bin:$PATH" blood test'` — pass criterion: exit `0`, `3` existing + all new tests pass.
*   **Release APK Build & Native Lib Check:** `$env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"; cd C:\Users\ElSultan\.gemini\antigravity\scratch\kunnash-blood\android_app; flutter build apk --release; Add-Type -AssemblyName System.IO.Compression.FileSystem; [System.IO.Compression.ZipFile]::OpenRead("build\app\outputs\flutter-apk\app-release.apk").Entries.FullName | Select-String "libkunnash_core.so"` — pass criterion: exit `0` and output includes `lib/arm64-v8a/libkunnash_core.so`.

--------------------------------------------------------------------------------

*Revised following consolidated EGM Goldfish review (`ACT-1` through `ACT-31`).*
