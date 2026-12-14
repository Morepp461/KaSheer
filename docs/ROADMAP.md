# KaSheer Delivery Roadmap

Follow the approved Documentation v1.0 sequence. A milestone is complete only with automated tests, manual QA evidence, migration/rollback plan, documentation, and platform evidence.

## Phase 0 — Validation spikes
- Flutter native shell.
- Encrypted SQLite open/migrate/backup/restore.
- LAN pairing and authenticated event exchange.
- Customer-owned remote storage/relay feasibility.
- Printer and barcode capability prototype.
- Offline licensing feasibility.
- Migration and recovery tests.

## Phase 1 — Universal Core
- Workspace and outlet setup.
- Users, roles, permissions.
- Catalog.
- POS checkout and cash/manual payments.
- Receipts and sales history.
- Inventory movement ledger.
- Cash drawer and shifts.
- Expenses and basic finance.
- Basic reports.
- Local migrations and encrypted backup.
Exit: single-device offline POS acceptance.

## Phase 2 — Multi-device foundation
- Device registry and pairing.
- LAN synchronization.
- Event outbox/inbox, retry, cursors.
- Conflict center and diagnostics.
- Remote provider adapter.
Exit: LAN and remote test environments pass interoperability acceptance.

## Phase 3 — Module platform
- Module manifest and registry.
- Template engine.
- Module lifecycle and migrations.
- Configuration engine.
- Module-aware navigation and permissions.
Exit: templates apply safely and modules can be disabled without deleting history.

## Phase 4 — Industry templates
Retail, café/restaurant, workshop, pharmacy, then remaining catalog. Regulated workflows remain gated by jurisdiction-specific review.

## Phase 5 — Commercial capabilities
Subscription/lifetime entitlements, add-on catalog, offline license validation, payment provider integration. Expiration must never block customer access to their data.

## Phase 6 — Enterprise expansion
Multi-outlet administration, consolidated reporting with sync freshness, advanced permissions/policies, customer-operated relay, integrations, and advanced exports.

## Delivery rule
No phase may be marked complete based only on scaffolding or a placeholder screen. Do not claim platform support without a successful platform build and acceptance test.
