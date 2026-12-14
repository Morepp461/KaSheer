# KaSheer

**KaSheer** is a native, cross-platform, modular point-of-sale and business-management application.

The product baseline is defined by the approved KaSheer Documentation v1.0. Locked decisions include Flutter native apps, local-first SQLite, LAN and remote synchronization, customer-controlled cloud infrastructure, modular industry templates, and encrypted backup/restore.

## Target platforms
Android, iOS/iPadOS, Windows, macOS, and Linux. Each platform is enabled only after its build and acceptance checks pass.

## Current implementation
The application is being rebuilt on Flutter to match the approved specification. The first implementation milestone is a single-device offline POS: business setup, product catalog, cash checkout, inventory ledger, receipts, and local audit/outbox records.

## Development
- Flutter stable SDK: 3.50.3 baseline
- Dart SDK: 3.14.x
- SQLite via sqflite_common_ffi with SQLCipher build selection
- Secure database key storage via platform secure storage

First-time setup (generates the native runner folders):

```sh
flutter create --platforms=android,ios,windows,macos,linux --project-name kasheer --org com.kasheer .
flutter pub get
dart format .
flutter analyze
flutter test
flutter run
```

## Important
This repository is under active development and is not yet a production-certified POS. Do not use it to record real business transactions until release gates, backup/restore, security, migration, and platform tests are complete.
