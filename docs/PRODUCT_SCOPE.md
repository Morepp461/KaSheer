# KaSheer Product Scope

The approved product source of truth is KaSheer Documentation v1.0. This repository summary is not permission to remove or narrow locked requirements.

## Product
Native installable, cross-platform POS and business-management application for microbusinesses through enterprise.

## Target platforms
Android, iOS/iPadOS, Windows, macOS, Linux. Native Flutter implementation is required. This is not a website or WebView wrapper.

## Locked operating model
- Local-first and offline-first.
- SQLite is the primary operational database on each device.
- LAN and remote synchronization are both required.
- Cloud is selected, owned, or controlled by the customer.
- No mandatory developer-owned central transaction database.
- Encrypted backup and restore are required.
- Hybrid subscription and lifetime licensing.
- Industry modules and starter templates are configurable; disabling modules preserves history.

## Core P0 scope
Business/outlet setup; users, roles, and permissions; device registration; catalog; sales and payments; receipts; inventory movement ledger; customers and suppliers; cash drawer and shifts; expenses and basic finance; dashboards and reports; module registry/configuration; local migrations; LAN sync; remote sync adapter framework; backup/restore; import/export; audit logs; offline operation.

## Industry catalog
Retail, grocery, wholesale, fashion, electronics, pharmacy, clinic retail counter, workshop, café, restaurant, bakery, salon/barbershop, laundry, building materials, pet shop, services, and generic configurable business.

Regulated pharmacy workflows require jurisdiction-specific professional/legal review. KaSheer does not claim legal, tax, accounting, medical, or pharmacy compliance certification.

## Implementation status
The first local single-device workflow is being built. Sync, role enforcement, full module management, remote providers, licensing, and production release hardening remain separate acceptance milestones.
