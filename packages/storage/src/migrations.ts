export interface Migration {
  readonly version: number;
  readonly description: string;
  readonly sql: string;
}

export const migrations: readonly Migration[] = [
  {
    version: 1,
    description: "Create local POS, inventory, audit, and synchronization tables",
    sql: `
      CREATE TABLE IF NOT EXISTS workspaces (
        id TEXT PRIMARY KEY NOT NULL,
        name TEXT NOT NULL,
        industry TEXT NOT NULL,
        currency_code TEXT NOT NULL CHECK(length(currency_code) = 3),
        timezone TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS devices (
        id TEXT PRIMARY KEY NOT NULL,
        workspace_id TEXT NOT NULL REFERENCES workspaces(id),
        label TEXT NOT NULL,
        role TEXT NOT NULL,
        paired_at TEXT NOT NULL,
        revoked_at TEXT
      );

      CREATE TABLE IF NOT EXISTS products (
        id TEXT PRIMARY KEY NOT NULL,
        workspace_id TEXT NOT NULL REFERENCES workspaces(id),
        sku TEXT NOT NULL,
        name TEXT NOT NULL,
        price_amount INTEGER NOT NULL CHECK(price_amount >= 0),
        currency_code TEXT NOT NULL CHECK(length(currency_code) = 3),
        active INTEGER NOT NULL DEFAULT 1 CHECK(active IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        UNIQUE(workspace_id, sku)
      );

      CREATE TABLE IF NOT EXISTS sales (
        id TEXT PRIMARY KEY NOT NULL,
        workspace_id TEXT NOT NULL REFERENCES workspaces(id),
        receipt_number TEXT NOT NULL,
        status TEXT NOT NULL CHECK(status IN ('completed', 'voided', 'refunded')),
        subtotal_amount INTEGER NOT NULL,
        discount_amount INTEGER NOT NULL DEFAULT 0,
        tax_amount INTEGER NOT NULL DEFAULT 0,
        total_amount INTEGER NOT NULL,
        currency_code TEXT NOT NULL CHECK(length(currency_code) = 3),
        created_at TEXT NOT NULL,
        completed_at TEXT,
        UNIQUE(workspace_id, receipt_number)
      );

      CREATE TABLE IF NOT EXISTS sale_lines (
        id TEXT PRIMARY KEY NOT NULL,
        sale_id TEXT NOT NULL REFERENCES sales(id),
        product_id TEXT REFERENCES products(id),
        description TEXT NOT NULL,
        quantity INTEGER NOT NULL CHECK(quantity > 0),
        unit_price_amount INTEGER NOT NULL,
        line_total_amount INTEGER NOT NULL,
        currency_code TEXT NOT NULL CHECK(length(currency_code) = 3)
      );

      CREATE TABLE IF NOT EXISTS payments (
        id TEXT PRIMARY KEY NOT NULL,
        sale_id TEXT NOT NULL REFERENCES sales(id),
        method TEXT NOT NULL,
        amount INTEGER NOT NULL CHECK(amount >= 0),
        currency_code TEXT NOT NULL CHECK(length(currency_code) = 3),
        status TEXT NOT NULL,
        provider_reference TEXT,
        created_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS inventory_movements (
        id TEXT PRIMARY KEY NOT NULL,
        workspace_id TEXT NOT NULL REFERENCES workspaces(id),
        product_id TEXT NOT NULL REFERENCES products(id),
        quantity_delta INTEGER NOT NULL CHECK(quantity_delta <> 0),
        reason TEXT NOT NULL,
        source_type TEXT,
        source_id TEXT,
        created_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS sync_outbox (
        operation_id TEXT PRIMARY KEY NOT NULL,
        workspace_id TEXT NOT NULL REFERENCES workspaces(id),
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        operation TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0,
        last_error TEXT,
        acknowledged_at TEXT
      );

      CREATE TABLE IF NOT EXISTS audit_log (
        id TEXT PRIMARY KEY NOT NULL,
        workspace_id TEXT NOT NULL REFERENCES workspaces(id),
        actor_device_id TEXT,
        action TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        details_json TEXT NOT NULL,
        created_at TEXT NOT NULL
      );

      CREATE INDEX IF NOT EXISTS idx_products_workspace_name
        ON products(workspace_id, name);
      CREATE INDEX IF NOT EXISTS idx_sales_workspace_created
        ON sales(workspace_id, created_at DESC);
      CREATE INDEX IF NOT EXISTS idx_inventory_product_created
        ON inventory_movements(product_id, created_at DESC);
      CREATE INDEX IF NOT EXISTS idx_outbox_pending
        ON sync_outbox(acknowledged_at, created_at);
    `
  }
];
