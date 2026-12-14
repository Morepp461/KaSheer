# Security, Privacy and Synchronization

## Security baseline
- SQLCipher-encrypted local SQLite database.
- Database key stored using platform secure storage.
- Backup encrypted separately with a user-controlled passphrase.
- Authenticated device pairing and scoped permissions.
- TLS and authenticated encryption for remote transport.
- LAN peers are not trusted merely because they share Wi-Fi.
- Secrets and transaction payloads are excluded from default logs and diagnostics.
- Sensitive actions create audit records.
- Customer controls remote destination and backup retention.

## Sync protocol
Each local mutation writes business data and an outbox event in the same transaction. Events have stable IDs, aggregate identity/version, event type, schema version, origin device, sequence, UTC timestamp, dependencies, payload hash, signature, and minimum necessary payload.

Delivery states: pending, leased/sending, acknowledged, retry_wait, quarantined. Repeated delivery must not repeat business effects. Invalid or incompatible events remain visible in quarantine.

## Conflict handling
Append-only event merge is preferred. Financial and inventory facts are never overwritten. Concurrent stock adjustments, transfers, price/tax changes, resource allocation, and drawer close require domain-specific handling or user review. Wall-clock time alone is not an ordering mechanism.

## Backup and restore
Backups must include schema/module metadata, be encrypted, integrity-checked, and restore-tested. Restore must not overwrite an existing workspace without explicit confirmation and a recovery checkpoint. Losing the backup passphrase may make the backup unrecoverable.

## Current implementation boundary
The app currently contains the encrypted local database setup, local sale outbox writes, and a passphrase-encrypted backup/restore implementation. The LAN and remote synchronization transports are not implemented yet. Security design documents are requirements, not a certification.
