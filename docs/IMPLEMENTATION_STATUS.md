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
- Customer and supplier directory with local records, audit, and outbox event writes.
- Industry module manager with dependency checks and data-preserving disablement.
- Per-device identity registration and monotonic origin sequence assignment for outbox events.
- Transport-neutral sync coordinator, payload-hash verification, retry backoff, acknowledgement, and quarantine states.
- Authenticated HTTPS transport client for customer-operated relay endpoints. TLS validation remains enabled; requests and responses use HMAC-SHA256 signatures.
- Secure-storage settings for customer relay URL, device bearer token, and signing secret; the sync screen can save credentials and run a bidirectional transport cycle.
- Versioned schema v2 migration for durable incoming event envelopes, per-business transport cursors, and conflict records.
- Incoming event persistence with payload hash checks, known-workspace validation, and active paired-device checks before cursor advancement.
- Transactional application of supported incoming events: product creation, inventory adjustments, customers, suppliers, shift lifecycle, cash movements, cash sales, expenses, and full refunds. Each event's business effects, audit entry, and inbox status commit atomically; unsupported or inconsistent events are retained as conflicts.
- Conflict visibility and retry-after-correction action; remote stock events are checked against the workspace's negative-stock policy.
- Sync screen visibility for received inbox events that have not yet been applied.
- Local sync diagnostics screen for outbox visibility.
- Cash checkout that requires an open shift and atomically stores sale, line snapshots, payment allocation, inventory movements, cash movement, audit event, and outbox event.
- Basic expense entry, including cash-shift reconciliation for cash expenses.
- Local sales history.
- Passphrase-encrypted backup and restore envelope using PBKDF2-HMAC-SHA256 and AES-256-GCM around the encrypted database file.

## Not implemented yet
- A customer-operated relay server implementing the documented HTTPS sync protocol.
- LAN discovery, cryptographic device-key pairing/revocation, event-level device signatures, end-to-end payload encryption for relay storage, customer-operated relay implementation, outlet-scoped authorization, administrative conflict resolution, end-to-end interoperability tests, and validation against real multi-device databases.
- User identity, staff accounts, role/permission enforcement, PIN/session management.
- Purchasing and goods receiving.
- Tax rules, discounts/promotions, split/multiple payments, loyalty, accounting journal, advanced reports.
- Barcode scanning, printer/cash-drawer hardware adapters, receipt layout editor.
- Multi-outlet sync and conflict-safe shared operations.
- Signed offline licensing, subscription/lifetime entitlement management, payment gateway integrations.
- Full CSV import/export and complete data portability.
- Production migrations beyond the initial schema version.
- Full platform-native folders committed to the repository; CI currently generates platform scaffolding during builds.
- Production signing, store packaging, security review, and release acceptance.

## Validation status
The CI pipeline is intended to run Flutter formatting, analysis, unit/widget tests, and native platform builds. Previous runs validated dependency resolution and some earlier platform builds, but no green run on the current branch head has been verified in this status update. The current HTTPS transport and event-application path have limited unit coverage for coordinator cursor ordering, but have not yet passed full relay/database integration tests. HMAC authenticates transport requests/responses only; it does not replace the specification's per-event device signature or encrypted payload requirement.

## Release warning
Do not use this development build for live business transactions. The app is not production-ready until all P0 acceptance criteria, migrations/restore tests, sync interoperability, authorization, security review, and platform release checks pass.
