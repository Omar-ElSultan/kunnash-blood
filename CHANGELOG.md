# Changelog

All notable changes to **Kunnash Blood** will be documented in this file.

## [1.0.0] - 2026-12-29

### Added
- **Flutter Android App (Arabic RTL):** Separate Customer and Supplier ledgers with live Receivable / Payable / Net summaries, search, and status filters (`All`, `Receivable`, `Payable`, `Settled`).
- **Native Blood Core (`blood_core/`):** Compiled `arm64-v8a` C ABI shared library (`libkunnash_core.so`) wired via `dart:ffi` for exact `i64` minor-unit accounting and LWW conflict resolution, with a bit-identical Dart fallback for unsupported platforms.
- **Blood Sync Server (`blood_server/`):** Self-hosted HTTP + SQLite (`bsqlite`) sync server with delta sync, tombstone delete propagation, and safe image upload/download endpoints (`/api/uploads/{id}`).
- **Google Drive Sync:** Optional backup and sync inside the user's private Google Drive `appDataFolder` via REST API v3.
- **Local Portable Backup:** JSON export/import (including avatars, settings, and base64-encoded images) using Android Storage Access Framework (`MethodChannel`) with Merge and Replace modes.
- **WhatsApp Receipt Sharing:** High-DPI PNG statement capture and native Kotlin `FileProvider` sharing directly to WhatsApp / WhatsApp Business (with system share-sheet fallback) plus one-tap phone dialing.
- **Tests & CI:** 18 Flutter unit/widget tests, 5 Blood core tests, 3 Blood server tests, and GitHub Actions workflow (`flutter-ci.yml`).
