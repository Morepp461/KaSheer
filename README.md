# KaSheer

**KaSheer** is a native, cross-platform, modular point-of-sale and business-management application.

The product baseline is defined by the approved KaSheer Documentation v1.0. Locked decisions include Flutter native apps, local-first SQLite, LAN and remote synchronization, customer-controlled cloud infrastructure, modular industry templates, and encrypted backup/restore.

## Target platforms
Android, iOS/iPadOS, Windows, macOS, and Linux. Each platform is enabled only after its build and acceptance checks pass.

## Current implementation
The application is being rebuilt on Flutter to match the approved specification. The current foundation includes single-device offline POS workflows, encrypted local storage, encrypted backup/restore, and an authenticated HTTPS sync client with durable incoming-event handling for supported event types. A customer-operated relay and authenticated device pairing are still required for real multi-device sync.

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
