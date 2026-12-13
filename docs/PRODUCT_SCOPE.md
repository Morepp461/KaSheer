# KaSheer Product Scope

## Vision
A configurable point-of-sale system that adapts to different business types without requiring a separate app for every industry.

## Target devices
- Android phones and tablets
- iPhone and iPad
- Desktop and laptop browsers through an installable PWA
- Future native desktop packages where they provide a clear operational benefit

## Operating model
- Offline-first operation with local data on every device.
- Synchronization over a local network and through a customer-owned remote backend.
- Customer-provided cloud infrastructure and credentials.
- No mandatory centralized KaSheer-hosted customer database.

## Core POS capabilities
1. Business setup, locations, registers, and staff.
2. Product/service catalog, categories, variants, units, and barcodes.
3. Cart, discounts, taxes, payments, receipts, refunds, and voids.
4. Inventory balances and auditable stock movements.
5. Customers, suppliers, and purchase receiving.
6. Cash drawer, shifts, cash in/out, and reconciliation.
7. Sales, inventory, and operational reports.
8. Roles, permissions, and audit trail.
9. Backup, restore, device pairing, and synchronization status.

## Industry templates
- **Retail:** barcode-first checkout, variants, stock receiving, returns.
- **Café/restaurant:** table/order flow, modifiers, kitchen tickets, service charges.
- **Pharmacy:** catalog and inventory foundations; dispensing and regulated features remain gated pending legal and professional review.
- **Workshop:** service jobs, labor, parts, estimates, and job status.

A business can customize supported modules after selecting a template. Disabling a module must not silently delete historical records.

## Scale
The product should support a single cashier and multi-location organizations through the same domain model. Enterprise scale requires load, security, and operational validation before being claimed.

## First foundation milestone non-goals
- Production payment-gateway integrations.
- Tax/legal compliance claims for any country.
- Full pharmacy dispensing workflows.
- Native Windows/macOS installers.
- A hosted multi-tenant cloud service operated by the KaSheer developer.
