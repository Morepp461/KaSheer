# KaSheer

KaSheer is a cross-device, offline-first point-of-sale platform for businesses ranging from small merchants to multi-location enterprises.

## Product principles
- **Local-first:** each device owns a local working database and can continue selling without an internet connection.
- **Sync is explicit and recoverable:** LAN and remote transports move versioned changes; conflicts are visible and auditable.
- **Bring your own cloud:** customers choose and operate their remote storage/backend. KaSheer is not designed around a developer-operated central customer database.
- **Composable industry workflows:** businesses start from an industry template and can enable or disable supported modules.
- **One product, multiple screens:** phone, tablet, and desktop/PWA layouts share domain logic.

## Repository status
The repository is being built from an empty initial commit. The current foundation branch introduces the architecture and product documentation. It is not yet a production-ready POS.

## Documentation
- [Architecture](docs/ARCHITECTURE.md)
- [Product scope](docs/PRODUCT_SCOPE.md)
- [Development roadmap](docs/ROADMAP.md)
- [Security and sync principles](docs/SECURITY_AND_SYNC.md)

## Development
The first client workspace is under `apps/mobile`. App dependencies and implementation are being added incrementally with platform-specific checks.

## License
License has not been selected yet. All rights reserved until a license is added.
