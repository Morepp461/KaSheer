import * as SQLite from "expo-sqlite";
import { migrations, type Migration } from "./migrations";

export type LocalDatabase = SQLite.SQLiteDatabase;

async function applyMigrations(db: LocalDatabase, all: readonly Migration[]): Promise<void> {
  await db.execAsync("PRAGMA foreign_keys = ON;");
  await db.execAsync("PRAGMA journal_mode = WAL;");
  await db.execAsync(`
    CREATE TABLE IF NOT EXISTS schema_migrations (
      version INTEGER PRIMARY KEY NOT NULL,
      description TEXT NOT NULL,
      applied_at TEXT NOT NULL
    );
  `);

  const current = await db.getFirstAsync<{ version: number }>(
    "SELECT COALESCE(MAX(version), 0) AS version FROM schema_migrations"
  );
  let version = current?.version ?? 0;

  for (const migration of all) {
    if (migration.version <= version) continue;
    await db.withTransactionAsync(async () => {
      await db.execAsync(migration.sql);
      await db.runAsync(
        "INSERT INTO schema_migrations (version, description, applied_at) VALUES (?, ?, ?)",
        migration.version,
        migration.description,
        new Date().toISOString()
      );
    });
    version = migration.version;
  }
}

export async function openLocalDatabase(name = "kasheer.db"): Promise<LocalDatabase> {
  const db = await SQLite.openDatabaseAsync(name);
  await applyMigrations(db, migrations);
  return db;
}
