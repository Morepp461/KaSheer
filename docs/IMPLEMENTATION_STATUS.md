# Implementation Status

Last updated: 2026-12-14

This status reports implementation evidence, not product promises. The approved KaSheer Documentation v1.0 archive remains the full scope authority.

## Implemented in the current foundation
- Flutter/Dart native app shell with responsive navigation and a local multi-workspace switcher.
- First-run business setup with industry template, currency, IANA timezone, and stock policy.
- SQLCipher-selected SQLite initialization and platform secure-storage key handling.
- A lost or invalid database key now causes initialization to stop when database/WAL/SHM files already exist; it will not silently create a replacement key over existing data.
- Versioned SQLite schema v2 with an explicit v1→v2 migration and migration-ledger entry; migration idempotency is covered by a database migration test.
- Industry template/module registry foundation; disabling a module preserves stored records.
- Product creation with opening stock and outbox event in one database transaction.
- Manual inventory adjustment with audit and outbox event.
- Cash shift open/close, opening float, cash in/out, expected cash, and variance calculation.
- Full-sale refund workflow with audit, cash refund reconciliation, and optional returned-stock movement.
- Customer and supplier directory with local records, audit, and outbox event writes.
- POS checkout for cash, bank transfer, card, and other manual payments. Cash checkout requires an open shift; non-cash manual payments do not alter the cash drawer. Sale, line snapshots, payment, inventory movements, audit, and outbox are committed atomically.
- Basic expense entry, including cash-shift reconciliation for cash expenses.
- Local sales history and dashboard summary.
- Receipt detail preview and text sharing/export.
- Sales/payment summary, stock-on-hand, and recent stock movement reports with explicit local-data disclosure.
- Business JSON v1 export/import. Imports are validated and transactional, create a separate workspace, reject duplicate workspace IDs, and do not overwrite existing workspaces. Sync/device operational metadata is not included in this archive.
- Sales/payment summary report, stock-on-hand report, and recent stock movement report. Reports explicitly disclose that they reflect this device's local data and do not merge remote replicas.
- Per-device local identity and monotonic origin sequence foundation for outbox events.
- Outbound sync outbox coordinator with payload-hash verification, retry backoff, acknowledgement, and quarantine states.
- Authenticated HTTPS transport adapter with TLS validation and HMAC request/response authentication.
- Encrypted passphrase backup/restore envelope using PBKDF2-HMAC-SHA256 and AES-256-GCM around the database file.
- Flutter CI for formatting, analysis, tests, and native debug builds.

## Not implemented yet
- Additional schema migrations beyond v2 and full migration interruption/rollback testing.
- A customer-operated relay server implementing the documented sync protocol.
- End-to-end inbound sync orchestration, durable inbox/cursor flow, workspace bootstrap/snapshot exchange, and multi-device interoperability.
- LAN discovery and direct peer transport.
- Cryptographic device-key pairing/revocation, per-event device signatures, and end-to-end payload encryption for relay storage.
- Administrative conflict resolution and domain-specific conflict policies.
- User identity, staff accounts, role/permission enforcement, PIN/session locking.
- Receipts, receipt preview/export, and printer integration.
- Purchasing and goods receiving.
- Tax rules, discounts/promotions, split/multiple payments, loyalty, accounting journal, and advanced reports.
- Barcode scanning, cash-drawer hardware adapters, receipt layout editor.
- Multi-outlet sync and conflict-safe shared operations.
- Signed offline licensing, subscription/lifetime entitlement management, payment gateway integrations.
- CSV and other structured interchange formats; the current JSON archive format is v1 only and excludes device/sync operational state.
- Production signing, store packaging, security review, and release acceptance.

## Validation status
CI run #205 on the temporary validation PR passed Dart formatting, Flutter analysis, unit tests, and the Windows debug build. At the last check, Android and iOS debug builds were still running and Linux/macOS steps had not completed. CI run #206 was cancelled when newer commits superseded it.

The current branch head includes database-key safety, backup integrity/WAL checks, v1→v2 schema migration, reports, receipt preview/export, and transactional JSON workspace import/export. The latest snapshot is awaiting a completed CI run. A green result on an earlier snapshot is not evidence for the current branch head.

The HTTPS transport has limited unit coverage and has not passed full relay/database integration tests. HMAC authenticates transport requests/responses only; it does not replace the specification's per-event device signature or encrypted payload requirement.

## Release warning
Do not use this development build for live business transactions. It is not production-ready until all P0 acceptance criteria, migrations/restore tests, sync interoperability, authorization, security review, and platform release checks pass.
