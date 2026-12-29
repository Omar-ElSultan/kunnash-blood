# Changelog

All notable changes to **Kunnash Blood** will be documented in this file.

## [1.1.0] - 2026-12-29

### Security
- **Fail-Closed `blood_server`:** Binds loopback `127.0.0.1` by default, requires constant-time `KUNNASH_AUTH_TOKEN` Bearer verification on all endpoints except `GET /api/health` (exiting non-zero when `KUNNASH_BIND_ALL=1` lacks a token without explicit `KUNNASH_ALLOW_UNAUTHENTICATED=1`), removes wildcard CORS headers and unused `OPTIONS` preflight routes, and redacts internal SQLite/filesystem error strings from HTTP `500` responses.
- **Android Transport & Backup Hardening:** Added `network_security_config.xml` (HTTPS-only for non-loopback hosts, cleartext restricted to local dev hosts), disabled Android Auto Backup (`allowBackup="false"`, `fullBackupContent="false"`), and added `data_extraction_rules.xml` to exclude SQLite DBs and `SharedPreferences` tokens.
- **Path Containment & Release Signing:** Enforced strict `isSafeAssetId` validation and canonical path containment inside `note_images/`, `shared_receipts/`, and `shared_backups/`; stripped untrusted local paths during external JSON deserialization; scoped `FileProvider` directories; added `key.properties` release signing support (fail-fast when `CI=true` or `KUNNASH_REQUIRE_RELEASE_SIGNING=1`); and enforced a symmetric `20 MiB` local backup export/import cap.

### Sync & Data Integrity
- **Clock-Skew-Safe Sync:** Switched outgoing selection to dirty flags with a bounded Hybrid Logical Clock (HLC) watermark stored in `updated_at_ms`, monotonic server `sync_seq` pull cursor, and persistent `store_epoch` identifier.
- **Explicit Sync Outcomes:** `blood_server` now returns explicit accepted and rejected record IDs, and the client separates record sync completion from media upload/download failures so accepted text records commit even if a photo transfer fails.
- **Multi-Device Google Drive Sync:** Moved to per-device ledger files (`kunnash_device_<deviceId>.json`) with read-only legacy `kunnash_ledger_v1.json` support and commutative LWW merge, skipping uploads when no local records are dirty.
- **Atomic SQLite v4 WAL Storage:** Made contact cascade deletes and full-replace backup restores atomic (converting omitted rows into tombstones and staging/validating images prior to commit), and capped auto-sync debounce starvation at 10 minutes.

### Performance & Architecture
- **Server & Client Performance:** Switched `blood_server` to SQLite WAL as sole source of truth, collapsed client summary reloads into a single aggregate SQLite query, removed synchronous disk I/O checks from Flutter `build()` methods, and moved Android SAF stream copies onto a background single-thread executor.
- **Hexagonal Architecture & UI Fixes:** Extracted four narrow I/O ports (`android_app/lib/domain/ports.dart`), shared `MediaSyncHelper` across sync providers, added cross-target parity fixture (`fixtures/core_parity.json`) and `DESIGN.md`, fixed `TextEditingController` disposal in contact dialogs/sheets, and aligned Arabic WhatsApp receipt labels (`المطلوب سداده` / `رصيد لكم لدينا` / `الحساب متصفي`).

### Tests
- Expanded test suite to **31 Flutter tests** (+13 regression/security/sync tests in `security_sync_test.dart`), **5 Blood core tests**, and **6 Blood server tests** (42 total).

## [1.0.0] - 2026-12-29

### Added
- **Flutter Android App (Arabic RTL):** Separate Customer and Supplier ledgers with live Receivable / Payable / Net summaries, search, and status filters (`All`, `Receivable`, `Payable`, `Settled`).
- **Native Blood Core (`blood_core/`):** Compiled `arm64-v8a` C ABI shared library (`libkunnash_core.so`) wired via `dart:ffi` for exact `i64` minor-unit accounting and LWW conflict resolution, with a bit-identical Dart fallback for unsupported platforms.
- **Blood Sync Server (`blood_server/`):** Self-hosted HTTP + SQLite (`bsqlite`) sync server with delta sync, tombstone delete propagation, and safe image upload/download endpoints (`/api/uploads/{id}`).
- **Google Drive Sync:** Optional backup and sync inside the user's private Google Drive `appDataFolder` via REST API v3.
- **Local Portable Backup:** JSON export/import (including avatars, settings, and base64-encoded images) using Android Storage Access Framework (`MethodChannel`) with Merge and Replace modes.
- **WhatsApp Receipt Sharing:** High-DPI PNG statement capture and native Kotlin `FileProvider` sharing directly to WhatsApp / WhatsApp Business (with system share-sheet fallback) plus one-tap phone dialing.
- **Tests & CI:** 18 Flutter unit/widget tests, 5 Blood core tests, 3 Blood server tests, and GitHub Actions workflow (`flutter-ci.yml`).
