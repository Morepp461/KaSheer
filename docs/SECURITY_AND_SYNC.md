# Security and Synchronization Principles

## Data ownership
Each device stores a local working copy. Remote synchronization is configured by the business using infrastructure it controls. Credentials and endpoint configuration must be stored using platform-secure storage, not committed to source control.

## Minimum security requirements
- Authentication and authorization are enforced at application and sync boundaries.
- Roles follow least privilege.
- Sensitive actions (refunds, voids, price overrides, stock adjustments, permission changes) create audit records.
- Secrets never appear in logs, crash reports, analytics, or exported diagnostics.
- Backups are encrypted where the platform and key-management model allow it.
- Device pairing uses short-lived, revocable credentials.
- Remote transport uses TLS; LAN mode must not assume that a local network is trustworthy.
- Data export and deletion workflows must be explicit and auditable.

## Sync correctness
- Every mutation has a stable operation ID.
- Applying an operation more than once has the same result as applying it once.
- Local business transactions and their journal records commit atomically.
- Sync cursors are scoped by device and remote workspace.
- Tombstones are retained long enough to propagate deletions.
- Conflict policies are defined per entity; never use blind last-write-wins for money, stock movements, or completed sales.
- Completed sales are immutable business events. Corrections are represented by refunds, reversals, or adjustment events.

## Conflict policy direction
- Sales and payments: append-only events; corrections are compensating events.
- Inventory: append-only movements with derived balances.
- Product metadata: field-aware merge or explicit user resolution.
- Customer profile: field-aware merge, with a review path for conflicting sensitive fields.
- Configuration: versioned changes with explicit conflict handling.

## Threat model to validate
Lost or stolen devices; shared or compromised LAN; replayed sync requests; duplicate payment callbacks; clock drift; malicious or misconfigured customer-provided backend; backup leakage; credential exposure.

This document defines requirements, not a security certification. Security review and penetration testing are required before production use.
