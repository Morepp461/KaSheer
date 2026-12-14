# KaSheer

**KaSheer** is a native, cross-platform, modular point-of-sale and business-management application.

The product baseline is defined by the approved KaSheer Documentation v1.0. Locked decisions include Flutter native apps, local-first SQLite, LAN and remote synchronization, customer-controlled cloud infrastructure, modular industry templates, and encrypted backup/restore.

## Target platforms

Android, iOS/iPadOS, Windows, macOS, and Linux. A successful debug build is not the same as a signed, release-ready platform package.

## Current implementation

The current development foundation includes:
- Single-device offline business setup, catalog, inventory movements, POS checkout, sales history, full refunds, shifts/cash movements, expenses, customers, and suppliers.
- Receipt preview and text sharing/export. Physical printer and PDF output are not implemented.
- Local sales/payment, stock-on-hand, and stock-movement reports, with CSV export for the data available on the current device.
- Business workspace JSON import/export v1 and local workspace switching. JSON exports are plaintext and may contain customer/personal data.
- SQLite schema v2 with v1→v2 migration, encrypted passphrase backup/restore, and integrity/foreign-key validation.
- Sync outbox and bidirectional push/pull coordinator with durable inbox/cursor handling and transactional application of supported event types.
- Configurable HTTPS transport using bearer credentials and HMAC request/response authentication, plus inbox/conflict diagnostics and retry.

## Important sync limitations

The current sync foundation is **not yet a complete production multi-device system**:
- Device trust registration is a manual allowlist, not cryptographic device pairing.
- LAN discovery/direct peer transport and a customer-operated relay implementation are not included.
- Per-event device signatures and end-to-end payload encryption are not implemented.
- Full relay/database interoperability and multi-device conflict acceptance tests remain outstanding.
- Reports describe local-device data and do not claim cross-device aggregation.

## Not yet production-ready

Accounts, staff roles/permission enforcement, PIN/session locking, production signing, real-device smoke tests, security review, and formal release acceptance remain incomplete. Product-owner decisions recorded in Documentation v1.0 must be resolved before implementing dependent identity, cloud, licensing, and regulated-industry behavior.

**Do not use this development build for live business transactions.** A passing CI run or debug build does not establish production readiness.

## Development

- Flutter stable SDK: 3.50.3 baseline
- Dart SDK: 3.14.x
- SQLite via sqflite_common_ffi with SQLCipher build selection
- Secure database key storage via platform secure storage

First-time setup (generates the native runner folders):

```sh
bash tool/bootstrap_platforms.sh android,ios,windows,macos,linux
flutter pub get
dart format .
flutter analyze --no-fatal-infos
flutter test
flutter run
```

On Windows PowerShell, use `./tool/bootstrap_platforms.ps1` with the desired comma-separated platform list. The bootstrap scripts also ensure Android's production manifest declares network access for customer-configured HTTPS sync.
