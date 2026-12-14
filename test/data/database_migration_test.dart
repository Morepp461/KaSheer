import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:kasheer/data/database_migrations.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  test('v1 to v2 migration creates indexes and records version', () async {
    final database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, description TEXT NOT NULL, applied_at_utc TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE sales (business_id TEXT, status TEXT, created_at_utc TEXT)',
          );
          await db.execute(
            'CREATE TABLE payments (sale_id TEXT, status TEXT)',
          );
          await db.execute(
            'CREATE TABLE refunds (sale_id TEXT, status TEXT)',
          );
          await db.execute(
            'CREATE TABLE inventory_movements (outlet_id TEXT, product_id TEXT, occurred_at_utc TEXT)',
          );
          await db.execute(
            'CREATE TABLE audit_logs (business_id TEXT, occurred_at_utc TEXT)',
          );
          await db.insert('schema_migrations', {
            'version': 1,
            'description': 'Initial schema',
            'applied_at_utc': DateTime.now().toUtc().toIso8601String(),
          });
        },
      ),
    );

    try {
      await DatabaseMigrations.apply(
        database,
        oldVersion: 1,
        newVersion: 2,
      );
      await DatabaseMigrations.apply(
        database,
        oldVersion: 1,
        newVersion: 2,
      );

      final indexes = await database.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index'",
      );
      final names = indexes.map((row) => row['name']).toSet();
      expect(names, contains('idx_sales_business_status_date'));
      expect(names, contains('idx_payments_sale_status'));
      expect(names, contains('idx_refunds_sale_status'));
      expect(names, contains('idx_inventory_outlet_product_date'));
      expect(names, contains('idx_audit_business_time'));

      final migrations = await database.query(
        'schema_migrations',
        where: 'version = 2',
      );
      expect(migrations, hasLength(1));
    } finally {
      await database.close();
    }
  });
}
