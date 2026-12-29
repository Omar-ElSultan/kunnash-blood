# Security Policy

## Supported Versions

| Version | Supported |
| --- | --- |
| `1.1.x` | Yes |
| `1.0.x` | No |

## Security Architecture Notes

- **Offline-First Storage (`LocalDatabase`):** Ledger records remain on the user's device in SQLite (`sqflite` v4 WAL) unless the user explicitly enables Google Drive sync, configures a self-hosted Blood sync server, or exports a local backup file.
- **Android Backup & Extraction Controls:** `android:allowBackup="false"`, `android:fullBackupContent="false"`, and `res/xml/data_extraction_rules.xml` exclude app databases and `SharedPreferences` (including bearer tokens) from OS cloud backup and device transfer.
- **Transport Security (HTTPS-Only Remote Policy):** `res/xml/network_security_config.xml` denies cleartext HTTP by default in Android release builds, permitting cleartext only on loopback development hosts (`10.0.2.2`, `127.0.0.1`, `localhost`). Remote Blood servers must sit behind an HTTPS reverse proxy (or use `adb reverse` during local USB testing).
- **Blood Server Fail-Closed Auth & Bind Defaults:** `blood_server` binds `127.0.0.1` by default. Setting `KUNNASH_BIND_ALL=1` without `KUNNASH_AUTH_TOKEN` exits with code `1` unless `KUNNASH_ALLOW_UNAUTHENTICATED=1` is explicitly set. All endpoints except `GET /api/health` require constant-time bearer token verification. Wildcard CORS headers and unused preflight routes are disabled, and internal SQLite/FS error strings are logged server-side only.
- **Upload & Asset Path Validation:** Both Dart (`isSafeAssetId` in `ledger_models.dart`, `LocalDatabase`) and `blood_server` (`is_safe_upload_id`) restrict asset/upload IDs to `^[A-Za-z0-9_-]{1,96}$`, strip untrusted local paths during external JSON deserialization, and enforce canonical path containment inside `note_images/`, `shared_receipts/`, and `shared_backups/`.
- **Scoped `FileProvider` & Symmetric `20 MiB` Backup Cap:** `file_paths.xml` exposes only `shared_receipts/` and `shared_backups/` under `cacheDir`. Local JSON backup export and import (including Android SAF streaming on a background executor) are capped symmetrically at `20 MiB`, with staged image validation prior to atomic SQLite replacement.
- **No Committed Secrets & Release Signing:** Release signing keys (`*.keystore`, `*.jks`, `key.properties`), runtime databases (`blood_server/data/`), and local environment files (`.env`) are excluded from version control. Release builds fail fast when `key.properties` is absent under `CI=true` or `KUNNASH_REQUIRE_RELEASE_SIGNING=1`.

## Reporting a Vulnerability

If you discover a security vulnerability in Kunnash Blood, please do **not** open a public issue containing exploit details. Instead, send a report privately to:

- **Email:** `omar.elsultan.dev@gmail.com`

Include a clear description of the issue, steps to reproduce, and potential impact. You will receive a response as soon as possible.
