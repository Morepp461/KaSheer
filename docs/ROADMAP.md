# KaSheer Development Roadmap

## Phase 0 — Foundation (current)
- [x] Confirm repository and establish a feature branch.
- [x] Document product boundaries and architecture direction.
- [ ] Create the cross-platform app workspace.
- [ ] Add domain primitives and validation.
- [ ] Add local persistence and migration framework.
- [ ] Add automated checks and initial tests.

## Phase 1 — Single-device POS
- Business onboarding and local workspace.
- Product catalog and inventory movements.
- Cart and checkout with cash payment.
- Receipt history, refunds, and shift management.
- Local backup and restore.

## Phase 2 — Multi-device LAN
- Device pairing and revocation.
- LAN discovery and authenticated transport.
- Sync journal, cursors, retry, and conflict review.
- Offline/online status and sync diagnostics.

## Phase 3 — Customer-owned remote sync
- Backend adapter contract.
- Initial reference adapter with documented deployment.
- Workspace provisioning and connection test.
- Multi-location synchronization and recovery tooling.

## Phase 4 — Industry templates
- Retail baseline.
- Café/restaurant workflows.
- Workshop/service workflows.
- Pharmacy workflows only after jurisdiction-specific compliance review.

## Phase 5 — Enterprise hardening
- Advanced permissions and audit exports.
- Performance and reliability testing.
- Backup encryption and recovery drills.
- Accessibility, localization, and operational documentation.
- Native desktop packaging evaluation.

## Delivery rule
A phase is complete only when acceptance criteria, automated tests, manual QA checklist, and documentation are complete. A scaffold or placeholder screen is not a completed feature.
