# Implementation Status

Last updated: 2026-12-14

This status file reports implementation evidence, not product promises. The approved KaSheer Documentation v1.0 remains the full scope authority.

## Implemented in the current foundation branch
- Flutter/Dart application shell and responsive primary navigation.
- First-run business setup with industry template, currency, IANA timezone, and stock policy selection.
- Encrypted SQLite initialization using SQLCipher build selection.
- Local database key generation and storage through platform secure storage.
- Initial schema for business, outlet, catalog, sales, sale lines, payments, inventory movements, shifts, cash movements, expenses, module catalog/configuration, audit, sync outbox, and sync inbox.
- Industry template and module registry with dependency-aware enable/disable controls. Module disablement preserves stored records.
- Product creation with opening stock.
- Manual inventory adjustment with reason, audit record, and outbox event.
- Cash shift open/close, opening float, cash in/out, expected cash, and variance calculation.
- Full-sale refund workflow with audit, cash refund reconciliation, and optional returned-stock movement.
- Customer and supplier directory with local records, audit, and outbox events.
- Industry module manager with dependency checks and data-preserving disablement.
- Per-device identity registration and monotonic origin sequence assignment for outbox events.
- Transport-neutral sync coordinator, payload-hash verification, retry backoff, acknowledgement, and quarantine states.
- Local sync diagnostics screen for outbox visibility.
- Cash checkout that requires an open shift and atomically stores sale, line snapshots, payment allocation, inventory movements, cash movement, audit event, and outbox event.
- Basic expense entry, including cash-shift reconciliation for cash expenses.
- Local sales history.
- Passphrase-encrypted backup and restore envelope using PBKDF2-HMAC-SHA256 and AES-256-GCM around the encrypted database file.

## Not implemented yet
- User identity, staff accounts, role/permission enforcement, PIN/session management.
- Refunds, returns, exchanges, purchase orders, goods receiving, suppliers, customer management.
- Tax rules, discounts/promotions, loyalty, accounting journal, advanced reports.
- Barcode scanning, printer/cash-drawer hardware adapters, receipt layout editor.
- LAN discovery, authenticated pairing, real event exchange, inbox application, peer cursors, conflict center, and an operational transport adapter. The outbox coordinator is transport-neutral but no concrete transport is connected.
- Customer-owned remote storage/relay adapters and multi-outlet sync.
- Signed offline licensing, subscription/lifetime entitlement management, payment gateway integrations.
- Full CSV import/export and complete data portability.
- Production migrations beyond the initial schema version.
- Full platform-native folders committed to the repository; CI currently generates platform scaffolding during builds.
- Production signing, store packaging, security review, and release acceptance.

## Validation status
The CI pipeline is being used to run Flutter formatting, analysis, unit/widget tests, and native platform builds. A previous run confirmed dependency resolution and successful iOS, macOS, and Windows debug builds for an earlier revision, but its Linux job stopped at the formatting gate before analysis/tests. The latest PR-triggered run must complete before the current revision can be called build-verified.

## Release warning
Do not use this development build for live business transactions. The app is not production-ready until all P0 acceptance criteria, migration/restore tests, sync interoperability, authorization, security review, and platform release checks pass.
