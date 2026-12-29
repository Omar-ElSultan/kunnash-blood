# Kunnash Blood (عمر كناش / Omar Kunnash)

[![Flutter](https://img.shields.io/badge/Flutter-3.50%2B%20(Dart%203.14%2B)-02569B?logo=flutter&logoColor=white)](https://flutter.dev/)
[![Blood](https://img.shields.io/badge/Blood-v0.0.26%20(C%20ABI%20%2F%20Dart%20FFI)-8B0000)](https://github.com/Omar-ElSultan/kunnash-blood)
[![Android](https://img.shields.io/badge/Android-API%2028%2B-3DDC84?logo=android&logoColor=white)](https://developer.android.com/)
[![Offline-First](https://img.shields.io/badge/Architecture-Offline--First%20SQLite-003B57?logo=sqlite&logoColor=white)](https://www.sqlite.org/)
[![Tests](https://img.shields.io/badge/Tests-31%20Flutter%20%2B%2011%20Blood%20passing-2EA44F)](#testing--verification)
[![Release](https://img.shields.io/github/v/release/Omar-ElSultan/kunnash-blood?color=0F766E)](https://github.com/Omar-ElSultan/kunnash-blood/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-D97706.svg)](LICENSE)

**Kunnash Blood** is an offline-first Arabic (RTL) Flutter Android application for managing **customer and supplier ledgers**, backed by a native **Blood (v0.0.26)** accounting core (`libkunnash_core.so` via `dart:ffi`) and an optional self-hosted **Blood HTTP + SQLite sync server**.

> **نبذة سريعة:** تطبيق أندرويد عربي (RTL) يعمل بدون إنترنت أولاً (**Offline-First**) لإدارة **دفتر العملاء والموردين** بأسلوب تطبيق كناش، مع دقة حسابية بالأعداد الصحيحة (`i64`) عبر نواة أصلية مكتوبة بلغة **Blood** (`dart:ffi`)، وثلاثة خيارات للمزامنة والنسخ الاحتياطي (سيرفر Blood، أو Google Drive، أو نسخة احتياطية محلية JSON)، ومشاركة صورة كشف الحساب مباشرة عبر واتساب.

---

## Key Features

- **Dual Arabic (RTL) Ledgers:** Separate tabs for **Customers** (`دفتر العملاء`) and **Suppliers** (`دفتر الموردين`) with live receivable, payable, and net balance totals, instant search by name or phone number, and status filters (`All`, `Receivable`, `Payable`, `Settled`).
- **Integer-Safe Native Accounting Core (Blood + Dart FFI):** All financial calculations run in minor units (`i64` piasters/halalas) via `libkunnash_core.so` on `arm64-v8a` — eliminating floating-point rounding errors — with a bit-identical Dart fallback on unsupported targets (`x86_64` emulators and desktop unit tests).
- **Offline-First Storage & Conflict Resolution:** Persists contacts, transactions, and photo references locally in SQLite (`sqflite`) with Last-Write-Wins (LWW) + deterministic tombstone tie-breaking (`deleted == 1` wins on equal timestamps) and a 3-minute debounced auto-sync queue with visual unsynced indicators.
- **3 Backup & Sync Modes:**
  1. **Self-Hosted Blood Sync Server (`blood_server/`):** Bidirectional HTTP + SQLite (`bsqlite`) sync with delta pulls and photo upload/download endpoints protected against path traversal.
  2. **Google Drive Backup (`appDataFolder`):** Direct Google Drive REST v3 sync (`google_drive_sync.dart`) storing ledger JSON and attached images privately in the user's hidden app data folder.
  3. **Portable Local JSON Backup & Restore:** Full export/import (`local_backup_service.dart` + Android Storage Access Framework via `MethodChannel`) embedding contacts, avatars, transactions, settings, and base64-encoded images, supporting both **Smart Merge** and **Replace** modes.
- **WhatsApp Statement Receipt Sharing:** Renders a high-DPI (3x) PNG account statement (`whatsapp_receipt_sheet.dart`) and shares it directly to `WhatsApp` or `WhatsApp Business` (with automatic share-sheet fallback) via a native Kotlin `MethodChannel` and `FileProvider`, plus one-tap phone dialing.
- **Rich Contact & Transaction Metadata:** 5 preset contact avatars and optional text + camera/gallery image notes attached to individual transactions.

---

## Architecture

```mermaid
flowchart TB
    subgraph UI["Flutter UI (Arabic RTL)"]
        Home["HomeScreen<br/>Customers & Suppliers"]
        Detail["ContactDetailScreen<br/>& AddTransactionSheet"]
        Settings["SettingsScreen<br/>& LocalBackupSection"]
        Receipt["WhatsAppReceiptSheet<br/>(3x PNG RepaintBoundary)"]
    end

    subgraph State["State & Business Logic"]
        Ctrl["LedgerController<br/>(3-min debounced auto-sync)"]
        Models["ledger_models.dart<br/>(i64 piasters, tombstones)"]
    end

    subgraph Core["Native Core (Blood / C ABI)"]
        Bridge["BloodEngine (dart:ffi)<br/>with Dart fallback"]
        SO["libkunnash_core.so<br/>(arm64-v8a)"]
    end

    subgraph Data["Local Persistence & Sync"]
        DB["LocalDatabase (sqflite v4 WAL)<br/>SQLite offline store"]
        Sync["SyncClient (HTTP + Bearer)<br/>blood_server/ (Blood + bsqlite)"]
        Drive["GoogleDriveClient<br/>(per-device JSON, appDataFolder)"]
        Backup["LocalBackupService<br/>(JSON + base64, 20 MiB cap)"]
    end

    subgraph Android["Native Android (Kotlin)"]
        Channel["MainActivity.kt<br/>MethodChannel + FileProvider + SAF"]
        WA["WhatsApp / WhatsApp Business<br/>& System Share Sheet"]
    end

    Home --> Ctrl
    Detail --> Ctrl
    Settings --> Ctrl
    Detail --> Receipt

    Ctrl --> Models
    Ctrl --> Bridge
    Bridge -.->|android-arm64| SO
    Ctrl --> DB
    Ctrl --> Sync
    Ctrl --> Drive
    Ctrl --> Backup
    Backup --> Channel
    Receipt --> Channel
    Channel --> WA
```

---

## Project Structure

```text
kunnash-blood/
├── android_app/                                        # Flutter Android application (Arabic RTL)
│   ├── lib/
│   │   ├── main.dart                                   # App entrypoint & Arabic localization
│   │   ├── core/blood_engine.dart                      # dart:ffi bridge + Dart fallback
│   │   ├── data/
│   │   │   ├── local_db.dart                           # SQLite schema & queries
│   │   │   ├── media_sync_helper.dart                  # Shared media upload/download helper
│   │   │   ├── sync_service.dart                       # Blood server HTTP sync client
│   │   │   ├── google_drive_sync.dart                  # Google Drive appDataFolder sync
│   │   │   └── local_backup_service.dart               # Portable JSON backup/restore
│   │   ├── domain/ports.dart                           # Hexagonal I/O ports
│   │   ├── models/ledger_models.dart                   # Domain models & money formatting
│   │   ├── state/ledger_controller.dart                # State management & auto-sync debounce
│   │   └── ui/                                         # Screens, sheets, avatars & theme
│   ├── android/app/src/main/
│   │   ├── jniLibs/arm64-v8a/libkunnash_core.so        # Prebuilt Blood C ABI library (80 KB)
│   │   └── kotlin/.../MainActivity.kt                  # WhatsApp, dialer & SAF MethodChannels
│   └── test/
│       ├── kunnash_test.dart                           # 18 unit & widget tests
│       └── security_sync_test.dart                     # 13 security, sync & UI regression tests
├── blood_core/                                         # Native Blood accounting core
│   ├── lib.blood                                       # Exported C ABI functions
│   ├── lib_tests.blood                                 # 5 Blood core unit tests
│   └── dist/
│       ├── arm64-v8a/libkunnash_core.so
│       └── kunnash_core.h
├── blood_server/                                       # Self-hosted HTTP + SQLite sync server
│   ├── main.blood                                      # HTTP routes, auth & upload validation
│   ├── store.blood                                     # bsqlite persistence & LWW merge
│   └── store_tests.blood                               # 6 Blood server unit tests
├── fixtures/
│   └── core_parity.json                                # Cross-target core/server parity fixture
├── scripts/
│   ├── build-android-core.sh                           # Cross-compiles Blood core for arm64-v8a
│   └── run-server.ps1                                  # Launches Blood sync server on WSL Ubuntu
├── .github/workflows/flutter-ci.yml                    # GitHub Actions CI (analyze + test)
├── DESIGN.md                                           # Architecture & security hardening spec
├── CHANGELOG.md
├── CONTRIBUTING.md
├── SECURITY.md
└── LICENSE
```

---

## Blood Sync Server API

When running the optional self-hosted sync server (`blood_server/`), it listens on port `8080` by default and persists state to `blood_server/data/kunnash.db` and uploaded images to `blood_server/data/uploads/`.

| Method & Endpoint | Description |
| --- | --- |
| `GET /api/health` | Health check returning service metadata and version. |
| `POST /api/sync` | Bidirectional sync for contacts and transactions (LWW + tombstones). |
| `GET /api/contacts` | Lists active contacts with computed totals and net balances. |
| `GET /api/transactions?contact_id=...` | Lists active transactions (optionally filtered by contact). |
| `POST /api/uploads/{id}` | Uploads a base64-encoded image attachment (validated against path traversal). |
| `GET /api/uploads/{id}` | Downloads an uploaded image attachment by ID. |

Inside the app (**Settings & Sync**), configure the server URL:
- **Android Emulator:** `http://10.0.2.2:8080`
- **Physical Device (local USB dev):** Run `adb reverse tcp:8080 tcp:8080` and use `http://127.0.0.1:8080`
- **Production Deployment:** Your HTTPS endpoint behind a TLS reverse proxy (Caddy/Nginx). Plain LAN HTTP is blocked in Android release builds via `network_security_config.xml`.

### Blood Server Environment Variables

| Variable | Default | Purpose |
| --- | --- | --- |
| `KUNNASH_PORT` | `8080` | TCP port to listen on. |
| `KUNNASH_DATA_DIR` | `data` | Directory holding `kunnash.db` and `uploads/`. |
| `KUNNASH_AUTH_TOKEN` | `""` | Bearer token required on all endpoints except `GET /api/health`. |
| `KUNNASH_BIND_ALL` | `""` | Set to `1` to bind `0.0.0.0` instead of loopback `127.0.0.1`. |
| `KUNNASH_ALLOW_UNAUTHENTICATED` | `""` | Must be `1` to allow `KUNNASH_BIND_ALL=1` without `KUNNASH_AUTH_TOKEN` (not recommended). |

### Local Backup Limit

Exported and imported local JSON backups (`LocalBackupService`) are capped symmetrically at **20 MiB**. Oversized archives are rejected before loading into memory or modifying SQLite.

---

## Getting Started

### Prerequisites

- **Flutter 3.50+** / **Dart 3.14+** (precompiled `libkunnash_core.so` is already bundled, so Windows/macOS/Linux clones can build and test the Flutter app without WSL or Blood).
- **Android SDK (API 28+)** and **JDK 17** for Android builds.
- *(Optional)* **WSL Ubuntu**, **Blood v0.0.26**, and **Android NDK r28** only if you want to recompile `blood_core/` or run `blood_server/`.

### Run & Build the Flutter App

```bash
git clone https://github.com/Omar-ElSultan/kunnash-blood.git
cd kunnash-blood/android_app

flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter build apk --release
```

> **Note:** Configure a private keystore (`android_app/android/key.properties`) for production release builds. Local builds without `key.properties` emit a warning and fall back to debug signing; CI builds fail fast when `CI=true` or `KUNNASH_REQUIRE_RELEASE_SIGNING=1`.

### Rebuild the Blood Core (Optional — WSL Ubuntu)

Set `ANDROID_NDK_WIN` to your Android NDK LLVM prebuilt directory (containing `sysroot/`):

```bash
export ANDROID_NDK_WIN="/mnt/c/Users/<user>/AppData/Local/Android/Sdk/ndk/<version>/toolchains/llvm/prebuilt/windows-x86_64"
bash scripts/build-android-core.sh
cd blood_core && blood check && blood lint && blood test
```

### Build & Run the Blood Sync Server (Optional — WSL Ubuntu)

```bash
cd blood_server
blood check && blood test && blood build --release -o dist/kunnash-server
```

From Windows PowerShell:

```powershell
.\scripts\run-server.ps1
```

---

## Testing & Verification

- **Flutter Suite (31 tests):** Covers `BloodEngine` math & LWW tie-breaking, HTTP sync client mocks, Google Drive REST v3 client, avatar round-trips, backup JSON serialization/validation, debounced auto-sync, Arabic RTL widget flows (`kunnash_test.dart`, 18 tests), plus clock-skew/HLC sync, `sync_seq`/`store_epoch` handling, path-traversal protection, atomic replace restore, media sync split errors, controller disposal, and Arabic receipt labels (`security_sync_test.dart`, 13 tests).
- **Blood Core Suite (5 tests):** ABI version, amount bounds, balance classification, transaction direction handling, and LWW tombstone tie-breaking.
- **Blood Server Suite (6 tests):** LWW parity with core rules, path-traversal upload ID validation, sync merge balance accuracy, and security/cursor sync behavior.

---

## Tech Stack

| Layer | Technology |
| --- | --- |
| **Mobile UI & State** | Flutter 3.50+, Dart 3.14+, Arabic RTL localization, `ChangeNotifier` |
| **Native Core & Server** | Blood v0.0.26 (`dart:ffi` C ABI `arm64-v8a`, `http`, `bsqlite`) |
| **Local Storage** | SQLite (`sqflite`), `shared_preferences`, `path_provider` |
| **Cloud & Backup** | Google Sign-In, Google Drive REST API v3 (`appDataFolder`), Local JSON + SAF |
| **Android Interop** | Kotlin `MethodChannel`, `FileProvider`, WhatsApp / WhatsApp Business intents |
| **CI** | GitHub Actions (`flutter-ci.yml`) |

---

## Documentation & License

- Contributing guidelines: [`CONTRIBUTING.md`](CONTRIBUTING.md)
- Security policy: [`SECURITY.md`](SECURITY.md)
- Release history: [`CHANGELOG.md`](CHANGELOG.md)

Released under the [MIT License](LICENSE) — Copyright (c) 2026 Omar ElSultan.
