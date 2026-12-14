# Security, Privacy and Synchronization

## Security baseline
- SQLCipher-encrypted local SQLite database.
- Database key stored using platform secure storage.
- Backup encrypted separately with a user-controlled passphrase.
- Authenticated device pairing and scoped permissions are required before release.
- TLS is mandatory for LAN and remote transports; certificate validation must remain enabled.
- HTTP requests and responses are authenticated with HMAC-SHA256.
- LAN peers are not trusted merely because they share Wi-Fi.
- Secrets and transaction payloads are excluded from default logs and diagnostics.
- Sensitive actions create audit records.
- Customer controls remote destination and backup retention.

## Sync protocol v1

Every local mutation must write business data and an outbox event in the same database transaction. Events carry stable IDs, business/aggregate identity, aggregate version, event type, schema version, origin device, origin sequence, UTC timestamp, payload hash, and the minimum required payload.

The app now includes an HTTPS transport adapter. It is transport-only: it does not make a cloud provider mandatory, and it does not replace the local operational database. A customer-operated relay or LAN peer must implement this contract before the adapter can exchange events.

### Endpoints

- `POST /v1/sync/push`: JSON body `{ protocolVersion: 1, events: [...] }`; response `{ acknowledgedEventIds: [...], rejectedEvents: { eventId: reason } }`.
- `GET /v1/sync/pull?businessId=...&cursor=...`: response `{ events: [...], nextCursor: "..." }`.
- Responses must be JSON and include the authentication headers described below.
- Push acknowledgement means the relay durably accepted the immutable event, not that every peer has applied it.

### Request authentication

Every request includes:
- `Authorization: Bearer <device-scoped-token>`
- `X-KaSheer-Timestamp`: UTC Unix milliseconds.
- `X-KaSheer-Nonce`: unique random request identifier.
- `X-KaSheer-Signature`: lowercase hex HMAC-SHA256.

The signed request canonical string (including the query string when present) is:

```
timestamp + "\n" + nonce + "\n" + UPPERCASE_METHOD + "\n" + URL_PATH + "\n" + lowercase_hex_SHA256(raw_body)
```

For GET, the body is empty. The relay must reject stale timestamps, reused nonces, invalid signatures, revoked tokens, oversized bodies, unsupported protocol versions, and events outside the token's business/device scope.

Every response includes `X-KaSheer-Timestamp`, `X-KaSheer-Nonce`, and `X-KaSheer-Signature`. Its canonical string is:

```
timestamp + "\n" + nonce + "\n" + HTTP_STATUS + "\n" + lowercase_hex_SHA256(raw_body)
```

The client verifies the response HMAC and rejects unsigned or invalid responses. TLS certificate validation is never bypassed. Signing credentials must be unique per paired device and stored in platform secure storage; they must never be committed to source control.

## Delivery, deduplication and recovery

Delivery states: pending, sending, acknowledged, retry_wait, quarantined. Repeated delivery must not repeat business effects. Relay storage must enforce a unique event ID per business and preserve origin sequence order. A receiver must durably record an inbox event before acknowledging it. An event is acknowledged as applied only after its business effects and inbox status are committed atomically.

The current app has outbox hash verification, retry backoff, acknowledgement, and quarantine handling. It can pull batches, verify event payload hashes, validate that the origin device is active for the business, durably store incoming envelopes, and advance a per-business/per-transport cursor only after inbox storage succeeds. It applies supported product, inventory, customer, supplier, shift, cash movement, sale, expense, and refund events transactionally. Unsupported or inconsistent events are retained as conflicts. The app provides secure-storage configuration for relay credentials, a local trusted-device allowlist, and a conflict retry action. The allowlist is not cryptographic pairing. Per-event device signatures, end-to-end payload encryption, public-key exchange/revocation, full domain-specific conflict resolution, and a relay implementation are not implemented yet.

## Conflict handling

Append-only event merge is preferred. Financial and inventory facts are never overwritten. Concurrent stock adjustments, transfers, price/tax changes, resource allocation, and drawer close require domain-specific handling or user review. Wall-clock time alone is not an ordering mechanism. Unsupported or incompatible event types must be quarantined, never silently discarded.

## Backup and restore

Backups must include schema/module metadata, be encrypted, integrity-checked, and restore-tested. Restore must not overwrite an existing workspace without explicit confirmation and a recovery checkpoint. Losing the backup passphrase may make the backup unrecoverable.

## Current implementation boundary

Implemented: encrypted local database setup, local outbox writes, outbox retry/hash checks, signed HTTPS transport client, secure relay credential storage, bidirectional pull/push orchestration, durable incoming event storage, and cursor persistence.

Not implemented: customer-operated relay server, cryptographic device-key pairing/revocation, per-event device signatures, end-to-end payload encryption independent of TLS, full peer conflict resolution, and production security certification. The local trusted-device list is an allowlist only, not cryptographic pairing. HMAC protects the HTTP transport but does not replace per-event signatures or payload encryption required by Documentation v1.0. This document is a protocol contract, not a claim that synchronization is production-ready.
