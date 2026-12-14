import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class DatabaseMigrations {
  static const currentVersion = 2;

  static Future<void> apply(
    DatabaseExecutor database, {
    required int oldVersion,
    required int newVersion,
  }) async {
    if (oldVersion < 2 && newVersion >= 2) {
      await database.execute(
        'CREATE INDEX IF NOT EXISTS idx_sales_business_status_date '
        'ON sales(business_id, status, created_at_utc DESC)',
      );
      await database.execute(
        'CREATE INDEX IF NOT EXISTS idx_payments_sale_status '
        'ON payments(sale_id, status)',
      );
      await database.execute(
        'CREATE INDEX IF NOT EXISTS idx_refunds_sale_status '
        'ON refunds(sale_id, status)',
      );
      await database.execute(
        'CREATE INDEX IF NOT EXISTS idx_inventory_outlet_product_date '
        'ON inventory_movements(outlet_id, product_id, occurred_at_utc DESC)',
      );
      await database.execute(
        'CREATE INDEX IF NOT EXISTS idx_audit_business_time '
        'ON audit_logs(business_id, occurred_at_utc DESC)',
      );
      await database.insert('schema_migrations', {
        'version': 2,
        'description': 'Add report and ledger query indexes',
        'applied_at_utc': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }
}
