# Implementation Status

Last updated: 2026-12-14

This status file reports implementation evidence, not product promises. The approved KaSheer Documentation v1.0 remains the full scope authority.

## Implemented in the current foundation
- Flutter/Dart application shell and responsive primary navigation.
- First-run business setup with industry template, currency, IANA timezone, and stock policy selection.
- Encrypted SQLite initialization using SQLCipher build selection.
- Local database key generation and storage through platform secure storage.
- Initial schema for business, outlet, catalog, sales, sale lines, payments, inventory movements, shifts, cash movements, expenses, module catalog/configuration, audit, and sync outbox.
- Industry template and module registry with dependency-aware enable/disable controls. Module disablement preserves stored records.
- Product creation with opening stock and manual inventory adjustment with audit and outbox events.
- Cash shift open/close, opening float, cash in/out, expected cash, and variance calculation.
- Full-sale refund workflow with audit, cash refund reconciliation, and optional returned-stock movement.
- Customer and supplier directory with local records, audit, and outbox event writes.
- Cash checkout that requires an open shift and atomically stores sale, line snapshots, payment allocation, inventory movements, cash movement, audit event, and outbox event.
- Basic expense entry, including cash-shift reconciliation for cash expenses.
- Local sales history and basic dashboard summary.
- Per-device identity registration and monotonic origin sequence assignment for outbox events.
- Transport-neutral outbound sync coordinator, payload-hash verification, retry backoff, acknowledgement, and quarantine states.
- Authenticated HTTPS transport client for customer-operated relay endpoints. TLS validation remains enabled; requests and responses use HMAC-SHA256.
- Encrypted passphrase backup/restore envelope using PBKDF2-HMAC-SHA256 and AES-256-GCM around the encrypted database file.
- CI workflows for Flutter formatting, analysis, tests, and native platform debug builds.

## Not implemented yet
- A customer-operated relay server implementing the documented HTTPS sync protocol.
- End-to-end inbound sync orchestration, durable inbox/cursor flow, workspace bootstrap/snapshot exchange, and multi-device interoperability.
- LAN discovery and direct peer transport.
- Cryptographic device-key pairing/revocation, per-event device signatures, and end-to-end payload encryption for relay storage.
- Administrative conflict resolution and domain-specific conflict policies.
- User identity, staff accounts, role/permission enforcement, PIN/session management.
- Purchasing and goods receiving.
- Tax rules, discounts/promotions, split/multiple payments, loyalty, accounting journal, advanced reports.
- Barcode scanning, printer/cash-drawer hardware adapters, receipt layout editor.
- Multi-outlet sync and conflict-safe shared operations.
- Signed offline licensing, subscription/lifetime entitlement management, payment gateway integrations.
- Full CSV import/export and complete data portability.
- Production signing, store packaging, security review, and release acceptance.

## Validation status
The latest verified CI run (#184) failed before analysis and tests: Dart formatting stopped on malformed source in an earlier database-file revision, and the Windows build reported cascading compile errors from that same file. The database, sync coordinator, sync page, and sync coordinator test have since been restored to the clean foundation versions. A green CI run on the restored current branch head has not yet been verified. Do not infer success from a queued or missing workflow run.

The HTTPS transport has limited unit coverage. It has not passed full relay/database integration tests. HMAC authenticates transport requests/responses only; it does not replace the specification's per-event device signature or encrypted payload requirement.

## Release warning
Do not use this development build for live business transactions. The app is not production-ready until all P0 acceptance criteria, migrations/restore tests, sync interoperability, authorization, security review, and platform release checks pass.
