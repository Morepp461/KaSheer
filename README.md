# KaSheer

**KaSheer** is a native, cross-platform, modular point-of-sale and business-management application.

The product baseline is defined by the approved KaSheer Documentation v1.0. Locked decisions include Flutter native apps, local-first SQLite, LAN and remote synchronization, customer-controlled cloud infrastructure, modular industry templates, and encrypted backup/restore.

## Target platforms
Android, iOS/iPadOS, Windows, macOS, and Linux. Each platform is enabled only after its build and acceptance checks pass.

## Current implementation
The current foundation provides single-device offline POS workflows, receipt preview/share export, sales and stock reports, JSON business workspace import/export, encrypted local storage, schema v1→v2 migration, encrypted backup/restore, and an outbound sync outbox with an authenticated HTTPS transport adapter. The current workspace sync flow does not yet perform inbound event application, LAN discovery, or multi-device pairing. A customer-operated relay and the remaining sync security requirements are still required for real multi-device sync.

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

## Important
This repository is under active development and is not yet a production-certified POS. Do not use it to record real business transactions until release gates, backup/restore, security, migration, and platform tests are complete.
