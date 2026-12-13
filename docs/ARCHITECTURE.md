# KaSheer Architecture

## Product shape
KaSheer is a multi-platform POS product with a local-first core. The initial client direction is an Expo application targeting Android, iOS, and web/PWA. Desktop browser use is supported through the web target; native desktop packaging can be added behind the same shared domain and sync contracts.

The architecture is divided into:
1. **Presentation:** responsive screens, navigation, accessibility, and industry-specific workspaces.
2. **Application:** use cases such as opening a shift, creating a sale, receiving stock, and closing a register.
3. **Domain:** products, variants, customers, suppliers, sales, payments, inventory movements, shifts, taxes, and permissions.
4. **Persistence:** a local database adapter. SQLite is the native target; the web target needs a browser-compatible persistence adapter.
5. **Synchronization:** change journal, transport adapters, conflict resolution, and remote-backend adapters.

UI components must not write directly to remote services. Business operations go through application use cases and the local repository layer.

## Workspace direction
- `apps/mobile`: cross-platform client for Android/iOS/web.
- `packages/domain`: platform-independent domain types and validation.
- `packages/application`: use cases and ports/interfaces.
- `packages/storage`: local persistence adapters and migrations.
- `packages/sync`: change journal, transport contracts, and synchronization orchestration.
- `packages/industry`: industry templates and module registry.
- `packages/ui`: shared design system and reusable UI primitives.

Introduce packages incrementally when they contain working code and tests. Avoid empty scaffolding.

## Local-first data flow
A user action is validated and committed to the local database first. The same transaction records a sync-journal entry. The UI reads the local projection and does not wait for the network.

When connectivity is available:
1. The sync engine claims a bounded batch of pending journal entries.
2. The selected transport authenticates with the customer's configured endpoint.
3. The remote adapter applies idempotent changes.
4. The client stores acknowledged cursors and marks entries as synchronized.
5. Incoming changes are validated and merged using entity-specific policies.

A failed network request never rolls back a locally committed sale. Retry must be safe and idempotent.

## Sync topology
- **Device-local:** each device remains usable independently.
- **LAN:** a designated local node can relay changes for devices on the same network.
- **Remote:** a customer-provided backend can synchronize devices across locations.

The transport is replaceable. Domain logic must not depend on a specific cloud vendor or database.

## Industry modules
An industry template is a versioned manifest describing enabled modules, navigation, terminology, workflows, and default configuration. It does not fork the core database or duplicate sale logic.

Initial candidates: retail/general store, café/restaurant, pharmacy, and workshop/service center. Regulated pharmacy workflows require jurisdiction-specific review before being marketed as compliant.

## Desktop strategy
The first desktop experience is responsive web/PWA. Native desktop packaging is a later delivery target, not a claim of current support.

## Architecture constraints
- No network dependency for core checkout after initial setup.
- No direct database calls from UI components.
- No hard-coded vendor dependency in domain logic.
- Every sync operation is idempotent and traceable.
- Migrations are versioned and tested.
- Money uses integer minor units and an explicit currency code, never floating-point arithmetic.
- Timestamps are stored in UTC; display uses the business timezone.
