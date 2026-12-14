# KaSheer System Architecture

This document is subordinate to the approved KaSheer Documentation v1.0 product baseline. Locked decisions must not be changed silently.

## Native application stack
- Flutter stable + Dart.
- SQLite on every device, encrypted at rest using SQLCipher.
- Platform secure storage for local database keys.
- Repository and unit-of-work boundaries between application workflows and SQLite.
- Platform adapters for secure storage, files, printers, scanners, and LAN networking.

## Logical layers
1. Presentation: Flutter UI, navigation, accessibility, responsive layouts.
2. Application: use cases, workflows, validation, authorization.
3. Domain: POS, inventory, finance, CRM, industry rules, module contracts.
4. Data: repositories, SQLite, migrations, event outbox, backup.
5. Sync: LAN transport, remote provider adapters, event exchange, conflict resolution.
6. Platform adapters: printers, scanners, secure storage, files, notifications.

## Source-of-truth model
A device's local SQLite database is authoritative for operations accepted on that device. A business may have multiple replicas. There is no global truth while devices are disconnected. Durable events converge replicas after reconnection. High-risk operations may require outlet or device authority policies.

## Deployment modes
- Single device: local database, optional encrypted backup.
- Single outlet / LAN: paired devices exchange authenticated events over the local network.
- Multi-outlet / remote: customer-controlled remote storage or customer-operated relay carries encrypted events.
- Enterprise: optional customer-operated relay coordinates identity, policy, and delivery. It is not a mandatory developer-hosted transaction database.

## Sale transaction boundary
A completed sale must commit sale header, line snapshots, payment allocation, stock movement, audit record, and sync outbox event atomically. Receipt rendering occurs after commit. Printer failure cannot undo a committed sale.

## Synchronization invariants
- Stable event IDs and payload hashes.
- Atomic outbox/inbox processing.
- Idempotent event application.
- Dependency-aware ordering and origin sequence.
- Quarantine invalid or incompatible events.
- Never use last-write-wins for sales, payments, refunds, inventory ledger, finance entries, or audit logs.
- Acknowledge only after durable application or quarantine.

## Data safety
- Money is integer minor units plus currency code.
- Quantities use scaled integers and explicit precision.
- Completed sale facts are immutable; corrections use compensating events.
- Inventory balances are derived from movement ledger.
- UTC timestamps and business IANA timezone.
- Module disablement preserves historical records.
- Migrations are versioned and recovery-tested.

## Platform support
Android, iOS/iPadOS, Windows, macOS, and Linux are target platforms. No platform is considered released until its native build, storage, secure key handling, backup/restore, and integration tests pass.
