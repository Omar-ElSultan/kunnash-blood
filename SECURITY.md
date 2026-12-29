# Security Policy

## Supported Versions

| Version | Supported |
| --- | --- |
| `1.0.x` | Yes |

## Security Architecture Notes

- **Offline-First Storage:** Ledger records remain on the user's device in SQLite unless the user explicitly enables Google Drive sync, configures a self-hosted Blood sync server, or exports a local backup file.
- **Upload Path Validation:** The Blood sync server validates all `/api/uploads/{id}` identifiers via `is_safe_upload_id` to prevent directory/path traversal.
- **No Committed Secrets:** Release signing keys (`*.keystore`, `*.jks`, `key.properties`), runtime databases (`blood_server/data/`), and local environment files (`.env`) are excluded from version control.

## Reporting a Vulnerability

If you discover a security vulnerability in Kunnash Blood, please do **not** open a public issue containing exploit details. Instead, send a report privately to:

- **Email:** `omar.elsultan.dev@gmail.com`

Include a clear description of the issue, steps to reproduce, and potential impact. You will receive a response as soon as possible.
