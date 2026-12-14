import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../modules/module_registry.dart';
import 'database_migrations.dart';

final localDatabaseProvider = Provider<LocalDatabase>((ref) {
  throw StateError('LocalDatabase has not been initialized.');
});

class LocalDatabase {
  LocalDatabase({FlutterSecureStorage? secureStorage})
      : _secureStorage = secureStorage ?? const FlutterSecureStorage();

  static const _keyName = 'kasheer.local_database_key.v1';
  static const _deviceIdKey = 'kasheer.device_id.v1';
  String? _deviceId;
  final FlutterSecureStorage _secureStorage;
  Database? _database;
  String? _databasePath;
  String? _databaseKey;

  Database get database {
    final value = _database;
    if (value == null) throw StateError('Database has not been initialized.');
    return value;
  }

  Future<void> initialize() async {
    if (_database != null) return;
    sqfliteFfiInit();
    final support = await getApplicationSupportDirectory();
    final directory = Directory(p.join(support.path, 'kasheer'));
    await directory.create(recursive: true);
    _databasePath = p.join(directory.path, 'kasheer.db');
    final key = await _loadOrCreateKey(_databasePath!);
    _databaseKey = key;
    final escapedKey = key.replaceAll("'", "''");
    _database = await databaseFactoryFfi.openDatabase(
      _databasePath!,
      options: OpenDatabaseOptions(
        version: DatabaseMigrations.currentVersion,
        onConfigure: (db) async {
          await db.execute("PRAGMA key = '$escapedKey'");
          await db.execute('PRAGMA foreign_keys = ON');
          await db.execute('PRAGMA journal_mode = WAL');
          await db.execute('PRAGMA secure_delete = ON');
        },
        onCreate: (db, version) async {
          for (final statement in _schema) {
            await db.execute(statement);
          }
          await db.insert('schema_migrations', {
            'version': 1,
            'description': 'Initial KaSheer local POS schema',
            'applied_at_utc': DateTime.now().toUtc().toIso8601String(),
          });
          await DatabaseMigrations.apply(
            db,
            oldVersion: 1,
            newVersion: DatabaseMigrations.currentVersion,
          );
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          await DatabaseMigrations.apply(
            db,
            oldVersion: oldVersion,
            newVersion: newVersion,
          );
        },
      ),
    );
    await _ensureLocalDeviceIdentity();
    await database.rawUpdate(
      "UPDATE sync_outbox SET status = 'pending', last_error = 'Recovered after interrupted sync' WHERE status = 'sending'",
    );
  }

  Future<String> _loadOrCreateDeviceId() async {
    final existing = await _secureStorage.read(key: _deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final id = const Uuid().v4();
    await _secureStorage.write(key: _deviceIdKey, value: id);
    return id;
  }

  Future<void> _ensureLocalDeviceIdentity() async {
    final id = await _loadOrCreateDeviceId();
    _deviceId = id;
    final now = DateTime.now().toUtc().toIso8601String();
    await database.insert('local_device_identity', {'id': 1, 'device_id': id}, conflictAlgorithm: ConflictAlgorithm.replace);
    await database.insert('device_sequences', {'device_id': id, 'next_sequence': 1}, conflictAlgorithm: ConflictAlgorithm.ignore);
    final businesses = await database.query('businesses', columns: ['id']);
    for (final business in businesses) {
      final businessId = business['id'] as String;
      await database.insert('devices', {
        'id': '$businessId-$id', 'business_id': businessId, 'device_id': id,
        'device_name': 'KaSheer ${Platform.operatingSystem}',
        'platform': Platform.operatingSystem, 'status': 'active',
        'registered_at_utc': now, 'last_seen_at_utc': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  String? get localDeviceId => _deviceId;

  Future<String> _loadOrCreateKey(String databasePath) async {
    final existing = await _secureStorage.read(key: _keyName);
    if (existing != null && existing.length >= 40) return existing;

    final hasDatabaseArtifacts =
        await File(databasePath).exists() ||
        await File('$databasePath-wal').exists() ||
        await File('$databasePath-shm').exists();
    if (hasDatabaseArtifacts) {
      throw StateError(
        'Kunci database KaSheer hilang atau tidak valid, sementara file database masih ada. '
        'Data tidak akan ditimpa dengan kunci baru. Pulihkan dari backup terenkripsi yang valid.',
      );
    }

    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    final key = base64UrlEncode(bytes);
    await _secureStorage.write(key: _keyName, value: key);
    return key;
  }

  static const List<String> _schema = [
    """CREATE TABLE schema_migrations (
      version INTEGER PRIMARY KEY, description TEXT NOT NULL, applied_at_utc TEXT NOT NULL
    )""",
    """CREATE TABLE businesses (
      id TEXT PRIMARY KEY, name TEXT NOT NULL, industry_code TEXT NOT NULL,
      currency_code TEXT NOT NULL CHECK(length(currency_code) = 3),
      timezone TEXT NOT NULL,
      stock_policy TEXT NOT NULL CHECK(stock_policy IN ('allow_negative','block_negative')),
      created_at_utc TEXT NOT NULL
    )""",
    """CREATE TABLE devices (
      id TEXT PRIMARY KEY, business_id TEXT NOT NULL REFERENCES businesses(id),
      device_id TEXT NOT NULL, device_name TEXT NOT NULL, platform TEXT NOT NULL,
      status TEXT NOT NULL, registered_at_utc TEXT NOT NULL, last_seen_at_utc TEXT NOT NULL,
      UNIQUE(business_id, device_id)
    )""",
    """CREATE TABLE local_device_identity (
      id INTEGER PRIMARY KEY CHECK(id = 1), device_id TEXT NOT NULL
    )""",
    """CREATE TABLE device_sequences (
      device_id TEXT PRIMARY KEY, next_sequence INTEGER NOT NULL
    )""",
    """CREATE TABLE outlets (
      id TEXT PRIMARY KEY, business_id TEXT NOT NULL REFERENCES businesses(id),
      name TEXT NOT NULL, address TEXT, created_at_utc TEXT NOT NULL
    )""",
    """CREATE TABLE products (
      id TEXT PRIMARY KEY, business_id TEXT NOT NULL REFERENCES businesses(id),
      outlet_id TEXT REFERENCES outlets(id), sku TEXT NOT NULL, barcode TEXT,
      name TEXT NOT NULL, unit TEXT NOT NULL DEFAULT 'pcs',
      price_minor INTEGER NOT NULL CHECK(price_minor >= 0),
      cost_minor INTEGER NOT NULL DEFAULT 0 CHECK(cost_minor >= 0),
      currency_code TEXT NOT NULL CHECK(length(currency_code) = 3),
      track_inventory INTEGER NOT NULL DEFAULT 1 CHECK(track_inventory IN (0,1)),
      active INTEGER NOT NULL DEFAULT 1 CHECK(active IN (0,1)),
      created_at_utc TEXT NOT NULL, updated_at_utc TEXT NOT NULL,
      UNIQUE(business_id, sku)
    )""",
    """CREATE TABLE sales (
      id TEXT PRIMARY KEY, business_id TEXT NOT NULL REFERENCES businesses(id),
      outlet_id TEXT NOT NULL REFERENCES outlets(id), receipt_number TEXT NOT NULL,
      status TEXT NOT NULL CHECK(status IN ('completed','voided','refunded')),
      subtotal_minor INTEGER NOT NULL, discount_minor INTEGER NOT NULL DEFAULT 0,
      tax_minor INTEGER NOT NULL DEFAULT 0, total_minor INTEGER NOT NULL,
      currency_code TEXT NOT NULL, created_at_utc TEXT NOT NULL,
      UNIQUE(business_id, receipt_number)
    )""",
    """CREATE TABLE sale_lines (
      id TEXT PRIMARY KEY, sale_id TEXT NOT NULL REFERENCES sales(id),
      product_id TEXT REFERENCES products(id), description_snapshot TEXT NOT NULL,
      quantity_scaled INTEGER NOT NULL CHECK(quantity_scaled > 0),
      quantity_scale INTEGER NOT NULL DEFAULT 1, unit_price_minor INTEGER NOT NULL,
      line_total_minor INTEGER NOT NULL, currency_code TEXT NOT NULL
    )""",
    """CREATE TABLE payments (
      id TEXT PRIMARY KEY, sale_id TEXT NOT NULL REFERENCES sales(id),
      method TEXT NOT NULL, amount_minor INTEGER NOT NULL CHECK(amount_minor >= 0),
      currency_code TEXT NOT NULL, status TEXT NOT NULL, provider_reference TEXT,
      created_at_utc TEXT NOT NULL
    )""",
    """CREATE TABLE refunds (
      id TEXT PRIMARY KEY, sale_id TEXT NOT NULL REFERENCES sales(id),
      amount_minor INTEGER NOT NULL CHECK(amount_minor > 0), reason TEXT NOT NULL,
      status TEXT NOT NULL, created_at_utc TEXT NOT NULL
    )""",
    """CREATE TABLE refund_lines (
      id TEXT PRIMARY KEY, refund_id TEXT NOT NULL REFERENCES refunds(id),
      sale_line_id TEXT NOT NULL REFERENCES sale_lines(id), product_id TEXT,
      quantity_scaled INTEGER NOT NULL, amount_minor INTEGER NOT NULL
    )""",
    """CREATE TABLE refund_payments (
      id TEXT PRIMARY KEY, refund_id TEXT NOT NULL REFERENCES refunds(id),
      method TEXT NOT NULL, amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
      currency_code TEXT NOT NULL, status TEXT NOT NULL, created_at_utc TEXT NOT NULL
    )""",
    """CREATE TABLE inventory_movements (
      id TEXT PRIMARY KEY, business_id TEXT NOT NULL REFERENCES businesses(id),
      outlet_id TEXT NOT NULL REFERENCES outlets(id),
      product_id TEXT NOT NULL REFERENCES products(id), movement_type TEXT NOT NULL,
      quantity_scaled INTEGER NOT NULL, quantity_scale INTEGER NOT NULL DEFAULT 1,
      reference_type TEXT, reference_id TEXT, occurred_at_utc TEXT NOT NULL, actor_id TEXT
    )""",
    """CREATE TABLE sync_outbox (
      event_id TEXT PRIMARY KEY, business_id TEXT NOT NULL REFERENCES businesses(id),
      aggregate_type TEXT NOT NULL, aggregate_id TEXT NOT NULL, event_type TEXT NOT NULL,
      schema_version INTEGER NOT NULL, payload_json TEXT NOT NULL, payload_hash TEXT NOT NULL,
      origin_device_id TEXT NOT NULL DEFAULT 'unassigned', origin_sequence INTEGER NOT NULL DEFAULT 0,
      aggregate_version INTEGER NOT NULL DEFAULT 1,
      status TEXT NOT NULL DEFAULT 'pending', attempt_count INTEGER NOT NULL DEFAULT 0,
      next_attempt_at_utc TEXT, last_error TEXT, acknowledged_at_utc TEXT,
      created_at_utc TEXT NOT NULL, UNIQUE(origin_device_id, origin_sequence)
    )""",
    """CREATE TABLE sync_inbox (
      event_id TEXT PRIMARY KEY, origin_device_id TEXT NOT NULL,
      received_at_utc TEXT NOT NULL, applied_at_utc TEXT, status TEXT NOT NULL
    )""",
    """CREATE TABLE audit_logs (
      id TEXT PRIMARY KEY, business_id TEXT NOT NULL REFERENCES businesses(id),
      actor_id TEXT, device_id TEXT, action TEXT NOT NULL, entity_type TEXT NOT NULL,
      entity_id TEXT NOT NULL, metadata_json TEXT NOT NULL, occurred_at_utc TEXT NOT NULL
    )""",
    """CREATE TABLE shifts (
      id TEXT PRIMARY KEY, business_id TEXT NOT NULL REFERENCES businesses(id),
      outlet_id TEXT NOT NULL REFERENCES outlets(id), cashier_id TEXT,
      opening_float_minor INTEGER NOT NULL, closing_count_minor INTEGER,
      variance_minor INTEGER, status TEXT NOT NULL, opened_at_utc TEXT NOT NULL,
      closed_at_utc TEXT
    )""",
    """CREATE TABLE cash_movements (
      id TEXT PRIMARY KEY, shift_id TEXT NOT NULL REFERENCES shifts(id),
      movement_type TEXT NOT NULL, amount_minor INTEGER NOT NULL,
      reason TEXT, created_at_utc TEXT NOT NULL
    )""",
    """CREATE TABLE module_catalog (
      id TEXT PRIMARY KEY, display_name TEXT NOT NULL, description TEXT NOT NULL,
      dependencies_json TEXT NOT NULL, industries_json TEXT NOT NULL, version INTEGER NOT NULL
    )""",
    """CREATE TABLE workspace_modules (
      business_id TEXT NOT NULL REFERENCES businesses(id), module_id TEXT NOT NULL REFERENCES module_catalog(id),
      enabled INTEGER NOT NULL CHECK(enabled IN (0,1)), settings_json TEXT NOT NULL DEFAULT '{}',
      enabled_at_utc TEXT, PRIMARY KEY(business_id, module_id)
    )""",
    """CREATE TABLE customers (
      id TEXT PRIMARY KEY, business_id TEXT NOT NULL REFERENCES businesses(id),
      name TEXT NOT NULL, phone TEXT, email TEXT, notes TEXT, created_at_utc TEXT NOT NULL
    )""",
    """CREATE TABLE suppliers (
      id TEXT PRIMARY KEY, business_id TEXT NOT NULL REFERENCES businesses(id),
      name TEXT NOT NULL, phone TEXT, email TEXT, address TEXT, created_at_utc TEXT NOT NULL
    )""",
    """CREATE TABLE expenses (
      id TEXT PRIMARY KEY, business_id TEXT NOT NULL REFERENCES businesses(id),
      outlet_id TEXT REFERENCES outlets(id), category TEXT NOT NULL,
      amount_minor INTEGER NOT NULL CHECK(amount_minor >= 0), currency_code TEXT NOT NULL,
      description TEXT NOT NULL, occurred_at_utc TEXT NOT NULL
    )""",
    'CREATE INDEX idx_products_business_name ON products(business_id, name)',
    'CREATE INDEX idx_sales_business_date ON sales(business_id, created_at_utc DESC)',
    'CREATE INDEX idx_stock_product_date ON inventory_movements(product_id, occurred_at_utc DESC)',
    'CREATE INDEX idx_outbox_pending ON sync_outbox(status, next_attempt_at_utc, created_at_utc)',
    """CREATE TRIGGER IF NOT EXISTS sync_outbox_assign_origin AFTER INSERT ON sync_outbox
      WHEN NEW.origin_sequence = 0
      BEGIN
        UPDATE sync_outbox SET
          origin_device_id = (SELECT device_id FROM local_device_identity WHERE id = 1),
          origin_sequence = (SELECT next_sequence FROM device_sequences WHERE device_id = (SELECT device_id FROM local_device_identity WHERE id = 1))
        WHERE event_id = NEW.event_id;
        UPDATE device_sequences SET next_sequence = next_sequence + 1
        WHERE device_id = (SELECT device_id FROM local_device_identity WHERE id = 1);
      END"""
  ];



  Future<List<Map<String, Object?>>> pendingOutboxEvents({int limit = 50}) async {
    final now = DateTime.now().toUtc().toIso8601String();
    return database.query(
      'sync_outbox',
      where: "status = 'pending' AND (next_attempt_at_utc IS NULL OR next_attempt_at_utc <= ?)",
      whereArgs: [now],
      orderBy: 'created_at_utc ASC',
      limit: limit,
    );
  }

  Future<void> markOutboxSending(List<String> eventIds) async {
    if (eventIds.isEmpty) return;
    final placeholders = List.filled(eventIds.length, '?').join(',');
    await database.rawUpdate(
      "UPDATE sync_outbox SET status = 'sending' WHERE event_id IN ($placeholders) AND status = 'pending'",
      eventIds,
    );
  }

  Future<void> markOutboxAcknowledged(List<String> eventIds) async {
    if (eventIds.isEmpty) return;
    final placeholders = List.filled(eventIds.length, '?').join(',');
    await database.rawUpdate(
      "UPDATE sync_outbox SET status = 'acknowledged', acknowledged_at_utc = ?, last_error = NULL WHERE event_id IN ($placeholders)",
      [DateTime.now().toUtc().toIso8601String(), ...eventIds],
    );
  }

  Future<void> markOutboxRetry(String eventId, String error, Duration delay) async {
    final next = DateTime.now().toUtc().add(delay).toIso8601String();
    await database.update('sync_outbox', {
      'status': 'pending',
      'next_attempt_at_utc': next,
      'last_error': error,
    }, where: 'event_id = ?', whereArgs: [eventId]);
    await database.rawUpdate(
      'UPDATE sync_outbox SET attempt_count = attempt_count + 1 WHERE event_id = ?',
      [eventId],
    );
  }

  Future<void> markOutboxQuarantined(String eventId, String error) async {
    await database.update('sync_outbox', {
      'status': 'quarantined',
      'last_error': error,
    }, where: 'event_id = ?', whereArgs: [eventId]);
  }

  Future<Map<String, int>> getDashboardSummary(String businessId) async {
    Future<int> count(String table, String where, List<Object?> args) async {
      final rows = await database.rawQuery(
        'SELECT COUNT(*) AS value FROM $table WHERE $where',
        args,
      );
      return (rows.first['value'] as int?) ?? 0;
    }

    Future<int> sum(String sql, List<Object?> args) async {
      final rows = await database.rawQuery(sql, args);
      return (rows.first['value'] as int?) ?? 0;
    }

    final grossSales = await sum(
      '''SELECT COALESCE(SUM(total_minor), 0) AS value
      FROM sales
      WHERE business_id = ? AND status IN ('completed', 'refunded')''',
      [businessId],
    );
    final refunds = await sum(
      '''SELECT COALESCE(SUM(r.amount_minor), 0) AS value
      FROM refunds r JOIN sales s ON s.id = r.sale_id
      WHERE s.business_id = ? AND r.status = 'completed'
        AND s.status IN ('completed', 'refunded')''',
      [businessId],
    );
    return {
      'grossSales': grossSales,
      'refunds': refunds,
      'netSales': grossSales - refunds,
      'expenses': await sum(
        'SELECT COALESCE(SUM(amount_minor), 0) AS value FROM expenses WHERE business_id = ?',
        [businessId],
      ),
      'products': await count(
        'products',
        'business_id = ? AND active = 1',
        [businessId],
      ),
      'salesCount': await count(
        'sales',
        "business_id = ? AND status IN ('completed', 'refunded')",
        [businessId],
      ),
      'pendingEvents': await count(
        'sync_outbox',
        "business_id = ? AND status = 'pending'",
        [businessId],
      ),
    };
  }

  Future<Map<String, Object?>> getSalesPaymentReport(String businessId) async {
    final sales = await database.rawQuery(
      '''SELECT COUNT(*) AS count, COALESCE(SUM(total_minor), 0) AS gross
      FROM sales
      WHERE business_id = ? AND status IN ('completed', 'refunded')''',
      [businessId],
    );
    final refunds = await database.rawQuery(
      '''SELECT COALESCE(SUM(r.amount_minor), 0) AS total
      FROM refunds r
      JOIN sales s ON s.id = r.sale_id
      WHERE s.business_id = ? AND r.status = 'completed'
        AND s.status IN ('completed', 'refunded')''',
      [businessId],
    );
    final payments = await database.rawQuery(
      '''SELECT method, SUM(amount_minor) AS amount FROM (
        SELECT p.method AS method, p.amount_minor AS amount_minor
        FROM payments p JOIN sales s ON s.id = p.sale_id
        WHERE s.business_id = ? AND s.status IN ('completed', 'refunded')
          AND p.status = 'completed'
        UNION ALL
        SELECT rp.method AS method, -rp.amount_minor AS amount_minor
        FROM refund_payments rp
        JOIN refunds r ON r.id = rp.refund_id
        JOIN sales s ON s.id = r.sale_id
        WHERE s.business_id = ? AND r.status = 'completed'
          AND rp.status = 'completed'
      ) GROUP BY method ORDER BY method''',
      [businessId, businessId],
    );
    final gross = (sales.first['gross'] as int?) ?? 0;
    final refundTotal = (refunds.first['total'] as int?) ?? 0;
    return {
      'salesCount': (sales.first['count'] as int?) ?? 0,
      'grossSales': gross,
      'refunds': refundTotal,
      'netSales': gross - refundTotal,
      'paymentsByMethod': payments,
    };
  }

  Future<List<Map<String, Object?>>> getStockReport(
    String businessId,
    String outletId,
  ) =>
      database.rawQuery(
        '''SELECT p.id, p.sku, p.name, p.unit,
          COALESCE(SUM(m.quantity_scaled), 0) AS quantity_scaled,
          COALESCE(MAX(m.quantity_scale), 1) AS quantity_scale
        FROM products p
        LEFT JOIN inventory_movements m
          ON m.product_id = p.id AND m.outlet_id = ?
        WHERE p.business_id = ? AND p.active = 1 AND p.track_inventory = 1
        GROUP BY p.id, p.sku, p.name, p.unit
        ORDER BY p.name COLLATE NOCASE''',
        [outletId, businessId],
      );

  Future<List<Map<String, Object?>>> listRecentInventoryMovements(
    String businessId,
    String outletId,
  ) =>
      database.rawQuery(
        '''SELECT m.id, m.movement_type, m.quantity_scaled, m.quantity_scale,
          m.occurred_at_utc, p.name AS product_name, p.sku
        FROM inventory_movements m
        JOIN products p ON p.id = m.product_id
        WHERE m.business_id = ? AND m.outlet_id = ?
        ORDER BY m.occurred_at_utc DESC LIMIT 30''',
        [businessId, outletId],
      );

  Future<List<Map<String, Object?>>> listSyncEvents(String businessId) =>
      database.query('sync_outbox', where: 'business_id = ?', whereArgs: [businessId],
          orderBy: 'created_at_utc DESC', limit: 100);

  Future<Map<String, int>> getSyncSummary(String businessId) async {
    final rows = await database.rawQuery(
      "SELECT status, COUNT(*) AS total FROM sync_outbox WHERE business_id = ? GROUP BY status",
      [businessId],
    );
    final summary = <String, int>{'pending': 0, 'sending': 0, 'acknowledged': 0, 'quarantined': 0};
    for (final row in rows) {
      summary[row['status'] as String] = row['total'] as int;
    }
    return summary;
  }

  Future<List<Map<String, Object?>>> listBusinesses() =>
      database.query('businesses', orderBy: 'created_at_utc DESC');

  Future<void> createBusiness({
    required String id,
    required String outletId,
    required String name,
    required String industryCode,
    required String currencyCode,
    required String timezone,
    required String stockPolicy,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.insert('businesses', {
        'id': id, 'name': name.trim(), 'industry_code': industryCode,
        'currency_code': currencyCode, 'timezone': timezone,
        'stock_policy': stockPolicy, 'created_at_utc': now,
      });
      await txn.insert('devices', {
        'id': '$id-${_deviceId ?? 'unassigned'}', 'business_id': id,
        'device_id': _deviceId ?? 'unassigned', 'device_name': 'KaSheer ${Platform.operatingSystem}',
        'platform': Platform.operatingSystem, 'status': 'active',
        'registered_at_utc': now, 'last_seen_at_utc': now,
      });
      await txn.insert('outlets', {
        'id': outletId, 'business_id': id, 'name': 'Outlet Utama',
        'created_at_utc': now,
      });
      final template = ModuleRegistry.templateFor(industryCode);
      for (final module in ModuleRegistry.modules) {
        await txn.insert('module_catalog', {
          'id': module.id, 'display_name': module.name, 'description': module.description,
          'dependencies_json': jsonEncode(module.dependencies),
          'industries_json': jsonEncode(module.industries), 'version': 1,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        final enabled = template.defaultModules.contains(module.id);
        await txn.insert('workspace_modules', {
          'business_id': id, 'module_id': module.id, 'enabled': enabled ? 1 : 0,
          'settings_json': '{}', 'enabled_at_utc': enabled ? now : null,
        });
      }
      await txn.insert('audit_logs', {
        'id': '${id}_created', 'business_id': id, 'action': 'business.created',
        'entity_type': 'business', 'entity_id': id,
        'metadata_json': jsonEncode({'industry': industryCode}), 'occurred_at_utc': now,
      });
    });
  }


  Future<List<Map<String, Object?>>> listWorkspaceModules(String businessId) =>
      database.rawQuery(
        'SELECT m.id, m.display_name, m.description, m.dependencies_json, w.enabled FROM module_catalog m JOIN workspace_modules w ON w.module_id = m.id WHERE w.business_id = ? ORDER BY m.display_name COLLATE NOCASE',
        [businessId],
      );

  Future<void> setModuleEnabled({
    required String businessId,
    required String moduleId,
    required bool enabled,
  }) async {
    final modules = await listWorkspaceModules(businessId);
    final byId = {for (final module in modules) module['id'] as String: module};
    final target = byId[moduleId];
    if (target == null) throw StateError('Module tidak ditemukan.');
    if (enabled) {
      final dependencies = (jsonDecode(target['dependencies_json'] as String) as List<dynamic>).cast<String>();
      for (final dependency in dependencies) {
        final dependencyModule = byId[dependency];
        if (dependencyModule == null || (dependencyModule['enabled'] as int) != 1) {
          throw StateError('Aktifkan modul prasyarat terlebih dahulu: $dependency.');
        }
      }
    } else {
      for (final module in modules) {
        if ((module['enabled'] as int) != 1) continue;
        final dependencies = (jsonDecode(module['dependencies_json'] as String) as List<dynamic>).cast<String>();
        if (dependencies.contains(moduleId)) {
          throw StateError('Modul ini masih dibutuhkan oleh ${module['display_name']}.');
        }
      }
    }
    await database.update('workspace_modules', {
      'enabled': enabled ? 1 : 0,
      'enabled_at_utc': enabled ? DateTime.now().toUtc().toIso8601String() : null,
    }, where: 'business_id = ? AND module_id = ?', whereArgs: [businessId, moduleId]);
    await database.insert('audit_logs', {
      'id': const Uuid().v4(), 'business_id': businessId,
      'action': enabled ? 'module.enabled' : 'module.disabled',
      'entity_type': 'module', 'entity_id': moduleId,
      'metadata_json': jsonEncode({'enabled': enabled}),
      'occurred_at_utc': DateTime.now().toUtc().toIso8601String(),
    });
  }

  Future<List<Map<String, Object?>>> listProducts(String businessId) =>
      database.query('products', where: 'business_id = ? AND active = 1',
          whereArgs: [businessId], orderBy: 'name COLLATE NOCASE');

  Future<void> createProduct({
    required String id, required String businessId, required String outletId,
    required String sku, required String name, required int priceMinor,
    required int openingStock, required String currencyCode,
    required String eventId, String unit = 'pcs',
    String? barcode, bool trackInventory = true,
  }) async {
    if (priceMinor < 0 || openingStock < 0 || sku.trim().isEmpty || name.trim().isEmpty || (!trackInventory && openingStock != 0)) {
      throw ArgumentError('Product details, price, and opening stock are invalid.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.insert('products', {
        'id': id, 'business_id': businessId, 'outlet_id': outletId,
        'sku': sku.trim(), 'barcode': barcode?.trim().isEmpty == true ? null : barcode?.trim(),
        'name': name.trim(), 'unit': unit.trim().isEmpty ? 'pcs' : unit.trim(),
        'price_minor': priceMinor, 'track_inventory': trackInventory ? 1 : 0,
        'currency_code': currencyCode,
        'created_at_utc': now, 'updated_at_utc': now,
      });
      if (openingStock > 0) {
        await txn.insert('inventory_movements', {
          'id': '${id}_opening', 'business_id': businessId, 'outlet_id': outletId,
          'product_id': id, 'movement_type': 'opening_balance',
          'quantity_scaled': openingStock, 'quantity_scale': 1,
          'reference_type': 'product', 'reference_id': id, 'occurred_at_utc': now,
        });
      }
      final payload = jsonEncode({
        'productId': id,
        'outletId': outletId,
        'sku': sku.trim(),
        'name': name.trim(),
        'priceMinor': priceMinor,
        'barcode': barcode,
        'unit': unit,
        'trackInventory': trackInventory,
        'openingStock': openingStock,
        'currencyCode': currencyCode,
      });
      await txn.insert('sync_outbox', {
        'event_id': eventId,
        'business_id': businessId,
        'aggregate_type': 'product',
        'aggregate_id': id,
        'event_type': 'ProductCreated',
        'schema_version': 1,
        'payload_json': payload,
        'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending',
        'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '${id}_created', 'business_id': businessId, 'action': 'product.created',
        'entity_type': 'product', 'entity_id': id,
        'metadata_json': jsonEncode({'sku': sku}), 'occurred_at_utc': now,
      });
    });
  }

  Future<int> stockOnHand(String productId) async {
    final result = await database.rawQuery(
      'SELECT COALESCE(SUM(quantity_scaled), 0) AS balance FROM inventory_movements WHERE product_id = ?',
      [productId],
    );
    return (result.first['balance'] as int?) ?? 0;
  }


  Future<void> refundSale({
    required String refundId,
    required String saleId,
    required String businessId,
    required String outletId,
    required String reason,
    required String refundMethod,
    required bool restockItems,
    required String eventId,
  }) async {
    if (reason.trim().isEmpty || !{'cash', 'bank_transfer'}.contains(refundMethod)) {
      throw ArgumentError('Alasan dan metode refund tidak valid.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final sales = await txn.query('sales',
          where: 'id = ? AND business_id = ? AND outlet_id = ? AND status = ?',
          whereArgs: [saleId, businessId, outletId, 'completed'], limit: 1);
      if (sales.isEmpty) throw StateError('Transaksi tidak ditemukan atau sudah pernah direfund.');
      final sale = sales.first;
      final lines = await txn.query('sale_lines', where: 'sale_id = ?', whereArgs: [saleId]);
      if (lines.isEmpty) throw StateError('Detail transaksi tidak ditemukan.');
      final total = sale['total_minor'] as int;
      final currency = sale['currency_code'] as String;
      String? shiftId;
      if (refundMethod == 'cash') {
        final shifts = await txn.query('shifts',
            where: 'business_id = ? AND outlet_id = ? AND status = ?',
            whereArgs: [businessId, outletId, 'open'], limit: 1);
        if (shifts.isEmpty) throw StateError('Buka shift kasir untuk melakukan refund tunai.');
        shiftId = shifts.first['id'] as String;
        final cashRows = await txn.rawQuery(
          "SELECT COALESCE(SUM(amount_minor), 0) AS balance FROM cash_movements WHERE shift_id = ? AND movement_type IN ('opening_float','cash_sale','cash_in','cash_out')",
          [shiftId],
        );
        final cashBalance = (cashRows.first['balance'] as int?) ?? 0;
        if (cashBalance < total) throw StateError('Kas shift tidak cukup untuk refund tunai.');
      }

      await txn.insert('refunds', {
        'id': refundId, 'sale_id': saleId, 'amount_minor': total,
        'reason': reason.trim(), 'status': 'completed', 'created_at_utc': now,
      });
      final returnedLines = <Map<String, Object?>>[];
      for (var index = 0; index < lines.length; index++) {
        final line = lines[index];
        final productId = line['product_id'] as String?;
        final quantity = line['quantity_scaled'] as int;
        final lineAmount = line['line_total_minor'] as int;
        await txn.insert('refund_lines', {
          'id': '$refundId-line-${index + 1}', 'refund_id': refundId,
          'sale_line_id': line['id'], 'product_id': productId,
          'quantity_scaled': quantity, 'amount_minor': lineAmount,
        });
        if (restockItems && productId != null) {
          await txn.insert('inventory_movements', {
            'id': '$refundId-stock-${index + 1}', 'business_id': businessId,
            'outlet_id': outletId, 'product_id': productId,
            'movement_type': 'customer_return', 'quantity_scaled': quantity,
            'quantity_scale': line['quantity_scale'], 'reference_type': 'refund',
            'reference_id': refundId, 'occurred_at_utc': now,
          });
        }
        returnedLines.add({
          'productId': productId, 'quantity': quantity, 'amountMinor': lineAmount,
        });
      }
      await txn.insert('refund_payments', {
        'id': '$refundId-payment', 'refund_id': refundId,
        'method': refundMethod, 'amount_minor': total,
        'currency_code': currency, 'status': 'completed', 'created_at_utc': now,
      });
      if (shiftId != null) {
        await txn.insert('cash_movements', {
          'id': '$refundId-cash', 'shift_id': shiftId,
          'movement_type': 'cash_out', 'amount_minor': -total,
          'reason': 'Refund ${sale['receipt_number']}', 'created_at_utc': now,
        });
      }
      await txn.update('sales', {'status': 'refunded'}, where: 'id = ?', whereArgs: [saleId]);
      final payload = jsonEncode({
        'refundId': refundId, 'saleId': saleId, 'receiptNumber': sale['receipt_number'],
        'amountMinor': total, 'currencyCode': currency, 'reason': reason.trim(),
        'method': refundMethod, 'restockItems': restockItems, 'lines': returnedLines,
      });
      await txn.insert('sync_outbox', {
        'event_id': eventId, 'business_id': businessId,
        'aggregate_type': 'sale', 'aggregate_id': saleId,
        'event_type': 'SaleRefunded', 'schema_version': 1,
        'payload_json': payload, 'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$refundId-audit', 'business_id': businessId,
        'action': 'sale.refunded', 'entity_type': 'sale', 'entity_id': saleId,
        'metadata_json': payload, 'occurred_at_utc': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> listSales(String businessId) =>
      database.query('sales', where: 'business_id = ?', whereArgs: [businessId],
          orderBy: 'created_at_utc DESC', limit: 100);


  Future<String> importBusinessDataJson(String content) async {
    if (content.length > 50 * 1024 * 1024) {
      throw const FormatException('File ekspor melebihi batas 50 MB.');
    }
    final decoded = jsonDecode(content);
    if (decoded is! Map<String, dynamic> ||
        decoded['format'] != 'kasheer.business-export' ||
        decoded['version'] != 1 ||
        ![1, DatabaseMigrations.currentVersion].contains(decoded['schemaVersion'])) {
      throw const FormatException('Format atau versi ekspor KaSheer tidak didukung.');
    }
    final businessId = decoded['businessId'];
    final rawTables = decoded['tables'];
    if (businessId is! String ||
        businessId.isEmpty ||
        rawTables is! Map<String, dynamic>) {
      throw const FormatException('Metadata ekspor tidak lengkap.');
    }
    const allowedTables = [
      'module_catalog',
      'businesses',
      'outlets',
      'products',
      'sales',
      'sale_lines',
      'payments',
      'refunds',
      'refund_lines',
      'refund_payments',
      'inventory_movements',
      'shifts',
      'cash_movements',
      'expenses',
      'customers',
      'suppliers',
      'workspace_modules',
      'audit_logs',
    ];
    for (final key in rawTables.keys) {
      if (!allowedTables.contains(key)) {
        throw FormatException('Tabel ekspor tidak dikenal: $key');
      }
    }
    final businessRows = rawTables['businesses'];
    if (businessRows is! List ||
        businessRows.length != 1 ||
        businessRows.first is! Map ||
        businessRows.first['id'] != businessId) {
      throw const FormatException('Workspace dalam file ekspor tidak valid.');
    }

    List<Map> validatedRows(String table) {
      final rows = rawTables[table] ?? const [];
      if (rows is! List || rows.any((row) => row is! Map)) {
        throw FormatException('Data tabel $table tidak valid.');
      }
      return rows.cast<Map>();
    }

    const businessScopedTables = [
      'outlets',
      'products',
      'sales',
      'inventory_movements',
      'shifts',
      'expenses',
      'customers',
      'suppliers',
      'workspace_modules',
      'audit_logs',
    ];
    for (final table in businessScopedTables) {
      for (final row in validatedRows(table)) {
        if (row['business_id'] != businessId) {
          throw FormatException('Baris tabel $table berada di luar workspace ekspor.');
        }
      }
    }
    final outletIds = validatedRows('outlets').map((row) => row['id']).toSet();
    final productIds = validatedRows('products').map((row) => row['id']).toSet();
    final saleIds = validatedRows('sales').map((row) => row['id']).toSet();
    final saleLineIds = validatedRows('sale_lines').map((row) => row['id']).toSet();
    final refundIds = validatedRows('refunds').map((row) => row['id']).toSet();
    final shiftIds = validatedRows('shifts').map((row) => row['id']).toSet();

    for (final row in validatedRows('products')) {
      if (row['outlet_id'] != null && !outletIds.contains(row['outlet_id'])) {
        throw const FormatException('Referensi outlet produk tidak valid.');
      }
    }
    for (final row in validatedRows('sales')) {
      if (!outletIds.contains(row['outlet_id'])) {
        throw const FormatException('Referensi outlet penjualan tidak valid.');
      }
    }
    for (final row in validatedRows('sale_lines')) {
      if (row['product_id'] != null && !productIds.contains(row['product_id'])) {
        throw const FormatException('Referensi produk pada baris penjualan tidak valid.');
      }
    }
    for (final table in ['payments', 'refunds']) {
      for (final row in validatedRows(table)) {
        if (!saleIds.contains(row['sale_id'])) {
          throw FormatException('Referensi penjualan pada tabel $table tidak valid.');
        }
      }
    }
    for (final row in validatedRows('refund_lines')) {
      if (!refundIds.contains(row['refund_id']) ||
          !saleLineIds.contains(row['sale_line_id']) ||
          (row['product_id'] != null && !productIds.contains(row['product_id']))) {
        throw const FormatException('Referensi pada baris refund tidak valid.');
      }
    }
    for (final row in validatedRows('refund_payments')) {
      if (!refundIds.contains(row['refund_id'])) {
        throw const FormatException('Referensi refund pada pembayaran refund tidak valid.');
      }
    }
    for (final row in validatedRows('inventory_movements')) {
      if (!outletIds.contains(row['outlet_id']) ||
          !productIds.contains(row['product_id'])) {
        throw const FormatException('Referensi produk/outlet pada pergerakan stok tidak valid.');
      }
    }
    for (final row in validatedRows('shifts')) {
      if (!outletIds.contains(row['outlet_id'])) {
        throw const FormatException('Referensi outlet pada shift tidak valid.');
      }
    }
    for (final row in validatedRows('expenses')) {
      if (row['outlet_id'] != null && !outletIds.contains(row['outlet_id'])) {
        throw const FormatException('Referensi outlet pada pengeluaran tidak valid.');
      }
    }
    for (final row in validatedRows('cash_movements')) {
      if (!shiftIds.contains(row['shift_id'])) {
        throw const FormatException('Referensi shift pada pergerakan kas tidak valid.');
      }
    }

    return database.transaction((txn) async {
      final existing = await txn.query(
        'businesses',
        where: 'id = ?',
        whereArgs: [businessId],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        throw StateError(
          'Workspace dengan ID ini sudah ada. Impor dibatalkan tanpa mengubah data.',
        );
      }

      for (final table in allowedTables) {
        final rawRows = rawTables[table] ?? const [];
        if (rawRows is! List) {
          throw FormatException('Data tabel $table tidak valid.');
        }
        for (final rawRow in rawRows) {
          if (rawRow is! Map) {
            throw FormatException('Baris tabel $table tidak valid.');
          }
          final row = <String, Object?>{};
          for (final entry in rawRow.entries) {
            if (entry.key is! String) {
              throw FormatException('Kolom tabel $table tidak valid.');
            }
            row[entry.key as String] = entry.value as Object?;
          }
          await txn.insert(
            table,
            row,
            conflictAlgorithm: table == 'module_catalog'
                ? ConflictAlgorithm.ignore
                : ConflictAlgorithm.abort,
          );
        }
      }

      final now = DateTime.now().toUtc().toIso8601String();
      final localDeviceId = _deviceId;
      if (localDeviceId != null) {
        await txn.insert('devices', {
          'id': '$businessId-$localDeviceId',
          'business_id': businessId,
          'device_id': localDeviceId,
          'device_name': 'KaSheer ${Platform.operatingSystem}',
          'platform': Platform.operatingSystem,
          'status': 'active',
          'registered_at_utc': now,
          'last_seen_at_utc': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.insert(
          'device_sequences',
          {'device_id': localDeviceId, 'next_sequence': 1},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      await txn.insert('audit_logs', {
        'id': const Uuid().v4(),
        'business_id': businessId,
        'action': 'business.data_imported',
        'entity_type': 'business',
        'entity_id': businessId,
        'metadata_json': jsonEncode({
          'format': 'kasheer.business-export',
          'version': 1,
        }),
        'occurred_at_utc': now,
      });
      return businessId;
    });
  }

  Future<String> exportBusinessDataJson(String businessId) async {
    return database.transaction((txn) async {
      final businesses = await txn.query(
        'businesses',
        where: 'id = ?',
        whereArgs: [businessId],
        limit: 1,
      );
      if (businesses.isEmpty) {
        throw StateError('Business workspace was not found.');
      }
      final tables = <String, List<Map<String, Object?>>>{
        'businesses': businesses,
        'outlets': await txn.query(
          'outlets',
          where: 'business_id = ?',
          whereArgs: [businessId],
        ),
        'products': await txn.query(
          'products',
          where: 'business_id = ?',
          whereArgs: [businessId],
        ),
        'sales': await txn.query(
          'sales',
          where: 'business_id = ?',
          whereArgs: [businessId],
        ),
        'sale_lines': await txn.rawQuery(
          'SELECT l.* FROM sale_lines l JOIN sales s ON s.id = l.sale_id WHERE s.business_id = ?',
          [businessId],
        ),
        'payments': await txn.rawQuery(
          'SELECT p.* FROM payments p JOIN sales s ON s.id = p.sale_id WHERE s.business_id = ?',
          [businessId],
        ),
        'refunds': await txn.rawQuery(
          'SELECT r.* FROM refunds r JOIN sales s ON s.id = r.sale_id WHERE s.business_id = ?',
          [businessId],
        ),
        'refund_lines': await txn.rawQuery(
          '''SELECT rl.* FROM refund_lines rl
          JOIN refunds r ON r.id = rl.refund_id
          JOIN sales s ON s.id = r.sale_id
          WHERE s.business_id = ?''',
          [businessId],
        ),
        'refund_payments': await txn.rawQuery(
          '''SELECT rp.* FROM refund_payments rp
          JOIN refunds r ON r.id = rp.refund_id
          JOIN sales s ON s.id = r.sale_id
          WHERE s.business_id = ?''',
          [businessId],
        ),
        'inventory_movements': await txn.query(
          'inventory_movements',
          where: 'business_id = ?',
          whereArgs: [businessId],
        ),
        'shifts': await txn.query(
          'shifts',
          where: 'business_id = ?',
          whereArgs: [businessId],
        ),
        'cash_movements': await txn.rawQuery(
          '''SELECT cm.* FROM cash_movements cm
          JOIN shifts sh ON sh.id = cm.shift_id
          WHERE sh.business_id = ?''',
          [businessId],
        ),
        'expenses': await txn.query(
          'expenses',
          where: 'business_id = ?',
          whereArgs: [businessId],
        ),
        'customers': await txn.query(
          'customers',
          where: 'business_id = ?',
          whereArgs: [businessId],
        ),
        'suppliers': await txn.query(
          'suppliers',
          where: 'business_id = ?',
          whereArgs: [businessId],
        ),
        'workspace_modules': await txn.query(
          'workspace_modules',
          where: 'business_id = ?',
          whereArgs: [businessId],
        ),
        'audit_logs': await txn.query(
          'audit_logs',
          where: 'business_id = ?',
          whereArgs: [businessId],
        ),
        'module_catalog': await txn.query('module_catalog'),
      };
      return jsonEncode({
        'format': 'kasheer.business-export',
        'version': 1,
        'schemaVersion': DatabaseMigrations.currentVersion,
        'exportedAtUtc': DateTime.now().toUtc().toIso8601String(),
        'businessId': businessId,
        'tables': tables,
      });
    });
  }

  Future<Map<String, Object?>?> getSaleReceipt(
    String saleId,
    String businessId,
  ) async {
    final sales = await database.query(
      'sales',
      where: 'id = ? AND business_id = ?',
      whereArgs: [saleId, businessId],
      limit: 1,
    );
    if (sales.isEmpty) return null;
    final lines = await database.query(
      'sale_lines',
      where: 'sale_id = ?',
      whereArgs: [saleId],
      orderBy: 'rowid ASC',
    );
    final payments = await database.query(
      'payments',
      where: 'sale_id = ?',
      whereArgs: [saleId],
      orderBy: 'created_at_utc ASC',
    );
    final refunds = await database.query(
      'refunds',
      where: 'sale_id = ?',
      whereArgs: [saleId],
      orderBy: 'created_at_utc ASC',
    );
    final refundPayments = <Map<String, Object?>>[];
    for (final refund in refunds) {
      final rows = await database.query(
        'refund_payments',
        where: 'refund_id = ?',
        whereArgs: [refund['id']],
        orderBy: 'created_at_utc ASC',
      );
      refundPayments.addAll(rows);
    }
    return {
      'sale': sales.first,
      'lines': lines,
      'payments': payments,
      'refunds': refunds,
      'refundPayments': refundPayments,
    };
  }

  Future<void> completeSale({
    required String saleId,
    required String receiptNumber,
    required String paymentId,
    required String eventId,
    required String businessId,
    required String outletId,
    required String currencyCode,
    required List<Map<String, Object>> cartLines,
    required String paymentMethod,
    required int cashReceivedMinor,
  }) async {
    if (cartLines.isEmpty) throw ArgumentError('Cart is empty.');
    final businessRows = await database.query('businesses', where: 'id = ?', whereArgs: [businessId], limit: 1);
    if (businessRows.isEmpty) throw StateError('Business workspace was not found.');
    final stockPolicy = businessRows.first['stock_policy'] as String;
    final now = DateTime.now().toUtc().toIso8601String();

    await database.transaction((txn) async {
      String? shiftId;
      if (paymentMethod == 'cash') {
        final activeShifts = await txn.query(
          'shifts',
          where: 'business_id = ? AND outlet_id = ? AND status = ?',
          whereArgs: [businessId, outletId, 'open'],
          limit: 1,
        );
        if (activeShifts.isEmpty) {
          throw StateError('Buka shift kasir sebelum menerima pembayaran tunai.');
        }
        shiftId = activeShifts.first['id'] as String;
      } else if (!{'bank_transfer', 'card', 'other'}.contains(paymentMethod)) {
        throw ArgumentError('Metode pembayaran manual tidak didukung.');
      }
      var subtotal = 0;
      final prepared = <Map<String, Object>>[];
      for (final cartLine in cartLines) {
        final productId = cartLine['productId'] as String;
        final quantity = cartLine['quantity'] as int;
        if (quantity <= 0) throw ArgumentError('Quantity must be greater than zero.');
        final rows = await txn.query('products',
            where: 'id = ? AND business_id = ? AND active = 1',
            whereArgs: [productId, businessId], limit: 1);
        if (rows.isEmpty) throw StateError('A product in the cart is no longer available.');
        final product = rows.first;
        final price = product['price_minor'] as int;
        final lineTotal = price * quantity;
        if (lineTotal < 0 || lineTotal > 9007199254740991) throw StateError('Sale line amount is out of range.');
        subtotal += lineTotal;
        if (subtotal > 9007199254740991) throw StateError('Sale total is out of range.');

        final tracksInventory = (product['track_inventory'] as int) == 1;
        if (tracksInventory && stockPolicy == 'block_negative') {
          final stockRows = await txn.rawQuery(
            'SELECT COALESCE(SUM(quantity_scaled), 0) AS balance FROM inventory_movements WHERE product_id = ? AND outlet_id = ?',
            [productId, outletId],
          );
          final onHand = (stockRows.first['balance'] as int?) ?? 0;
          if (onHand < quantity) {
            throw StateError('Stok ${product['name']} tidak mencukupi. Tersedia: $onHand.');
          }
        }
        prepared.add({
          'productId': productId,
          'name': product['name'] as String,
          'price': price,
          'quantity': quantity,
          'lineTotal': lineTotal,
          'tracksInventory': tracksInventory,
        });
      }

      if (paymentMethod == 'cash' && cashReceivedMinor < subtotal) {
        throw StateError('Uang diterima kurang dari total transaksi.');
      }
      if (paymentMethod != 'cash' && cashReceivedMinor != 0) {
        throw ArgumentError('Nominal uang tunai hanya boleh diisi untuk pembayaran tunai.');
      }
      final change = paymentMethod == 'cash' ? cashReceivedMinor - subtotal : 0;
      await txn.insert('sales', {
        'id': saleId, 'business_id': businessId, 'outlet_id': outletId,
        'receipt_number': receiptNumber, 'status': 'completed',
        'subtotal_minor': subtotal, 'discount_minor': 0, 'tax_minor': 0,
        'total_minor': subtotal, 'currency_code': currencyCode, 'created_at_utc': now,
      });

      for (var index = 0; index < prepared.length; index++) {
        final line = prepared[index];
        await txn.insert('sale_lines', {
          'id': '$saleId-line-${index + 1}', 'sale_id': saleId,
          'product_id': line['productId'], 'description_snapshot': line['name'],
          'quantity_scaled': line['quantity'], 'quantity_scale': 1,
          'unit_price_minor': line['price'], 'line_total_minor': line['lineTotal'],
          'currency_code': currencyCode,
        });
        if (line['tracksInventory'] == true) {
          await txn.insert('inventory_movements', {
            'id': '$saleId-stock-${index + 1}', 'business_id': businessId,
            'outlet_id': outletId, 'product_id': line['productId'],
            'movement_type': 'sale', 'quantity_scaled': -(line['quantity'] as int),
            'quantity_scale': 1, 'reference_type': 'sale', 'reference_id': saleId,
            'occurred_at_utc': now,
          });
        }
      }

      if (paymentMethod == 'cash' && shiftId != null) {
        await txn.insert('cash_movements', {
          'id': '$saleId-cash', 'shift_id': shiftId, 'movement_type': 'cash_sale',
          'amount_minor': subtotal, 'reason': 'Penjualan $receiptNumber', 'created_at_utc': now,
        });
      }
      await txn.insert('payments', {
        'id': paymentId, 'sale_id': saleId, 'method': paymentMethod,
        'amount_minor': subtotal, 'currency_code': currencyCode,
        'status': 'completed', 'created_at_utc': now,
      });

      final payload = jsonEncode({
        'saleId': saleId, 'receiptNumber': receiptNumber, 'businessId': businessId,
        'outletId': outletId, 'currency': currencyCode, 'subtotalMinor': subtotal,
        'paymentMethod': paymentMethod, 'cashReceivedMinor': cashReceivedMinor, 'changeMinor': change,
        'lines': prepared,
      });
      await txn.insert('sync_outbox', {
        'event_id': eventId, 'business_id': businessId, 'aggregate_type': 'sale',
        'aggregate_id': saleId, 'event_type': 'SaleCompleted', 'schema_version': 1,
        'payload_json': payload, 'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$saleId-audit', 'business_id': businessId, 'action': 'sale.completed',
        'entity_type': 'sale', 'entity_id': saleId,
        'metadata_json': jsonEncode({
          'receiptNumber': receiptNumber, 'totalMinor': subtotal,
          'paymentMethod': paymentMethod,
          'cashReceivedMinor': cashReceivedMinor, 'changeMinor': change,
        }),
        'occurred_at_utc': now,
      });
    });
  }

  Future<int> stockOnHandForOutlet(String productId, String outletId) async {
    final rows = await database.rawQuery(
      'SELECT COALESCE(SUM(quantity_scaled), 0) AS balance FROM inventory_movements WHERE product_id = ? AND outlet_id = ?',
      [productId, outletId],
    );
    return (rows.first['balance'] as int?) ?? 0;
  }


  Future<({Uint8List databaseBytes, String databaseKey})> exportForBackup() async {
    final path = _databasePath;
    final key = _databaseKey;
    if (path == null || key == null) {
      throw StateError('Database is not initialized.');
    }
    final checkpoint = await database.rawQuery('PRAGMA wal_checkpoint(FULL)');
    final busy = checkpoint.isEmpty ? 0 : (checkpoint.first['busy'] as int? ?? 0);
    if (busy != 0) {
      throw StateError('Database masih digunakan; backup dibatalkan agar data WAL tidak tertinggal.');
    }
    await database.close();
    _database = null;
    try {
      await _deleteDatabaseSidecars(path);
      final bytes = await File(path).readAsBytes();
      await initialize();
      return (databaseBytes: Uint8List.fromList(bytes), databaseKey: key);
    } catch (_) {
      await initialize();
      rethrow;
    }
  }

  Future<void> _deleteDatabaseSidecars(String path) async {
    for (final suffix in ['-wal', '-shm']) {
      final sidecar = File('$path$suffix');
      if (await sidecar.exists()) await sidecar.delete();
    }
  }

  Future<void> replaceFromBackup(Uint8List bytes, String newDatabaseKey) async {
    final path = _databasePath;
    if (path == null) throw StateError('Database is not initialized.');
    if (newDatabaseKey.length < 40) {
      throw const FormatException('Kunci database backup tidak valid.');
    }
    final tempPath = '$path.restore.tmp';
    final rollbackPath = '$path.pre-restore';
    final tempFile = File(tempPath);
    await tempFile.writeAsBytes(bytes, flush: true);
    final escapedKey = newDatabaseKey.replaceAll("'", "''");
    Database? validationDb;
    try {
      validationDb = await databaseFactoryFfi.openDatabase(
        tempPath,
        options: OpenDatabaseOptions(
          version: DatabaseMigrations.currentVersion,
          onConfigure: (db) async {
            await db.execute("PRAGMA key = '$escapedKey'");
            await db.execute('PRAGMA foreign_keys = ON');
          },
          onUpgrade: (db, oldVersion, newVersion) async {
            await DatabaseMigrations.apply(
              db,
              oldVersion: oldVersion,
              newVersion: newVersion,
            );
          },
        ),
      );
      final integrity = await validationDb.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty || integrity.first.values.first != 'ok') {
        throw const FormatException('Integritas database backup tidak valid.');
      }
      final foreignKeyErrors =
          await validationDb.rawQuery('PRAGMA foreign_key_check');
      if (foreignKeyErrors.isNotEmpty) {
        throw const FormatException('Relasi database backup tidak konsisten.');
      }
      final schema = await validationDb.rawQuery(
        'SELECT MAX(version) AS version FROM schema_migrations',
      );
      final schemaVersion = schema.isEmpty ? null : schema.first['version'];
      if (schemaVersion != DatabaseMigrations.currentVersion) {
        throw const FormatException('Versi skema backup tidak didukung.');
      }
      await validationDb.rawQuery('SELECT COUNT(*) FROM businesses');
    } catch (_) {
      if (await tempFile.exists()) await tempFile.delete();
      rethrow;
    } finally {
      await validationDb?.close();
      await _deleteDatabaseSidecars(tempPath);
    }

    final oldKey = await _secureStorage.read(key: _keyName);
    final checkpoint = await database.rawQuery('PRAGMA wal_checkpoint(FULL)');
    final busy = checkpoint.isEmpty ? 0 : (checkpoint.first['busy'] as int? ?? 0);
    if (busy != 0) {
      throw StateError('Database masih digunakan; pemulihan dibatalkan.');
    }
    await database.close();
    _database = null;
    final target = File(path);
    if (await target.exists()) await target.copy(rollbackPath);
    await _deleteDatabaseSidecars(path);
    try {
      await tempFile.copy(path);
      await _secureStorage.write(key: _keyName, value: newDatabaseKey);
      _databaseKey = newDatabaseKey;
      await initialize();
      final integrity = await database.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty || integrity.first.values.first != 'ok') {
        throw const FormatException('Database hasil pemulihan gagal pemeriksaan integritas.');
      }
      final foreignKeyErrors = await database.rawQuery('PRAGMA foreign_key_check');
      if (foreignKeyErrors.isNotEmpty) {
        throw const FormatException('Database hasil pemulihan memiliki relasi tidak valid.');
      }
      final rollback = File(rollbackPath);
      if (await rollback.exists()) await rollback.delete();
    } catch (_) {
      await _database?.close();
      _database = null;
      await _deleteDatabaseSidecars(path);
      final rollback = File(rollbackPath);
      if (await rollback.exists()) {
        await rollback.copy(path);
      } else if (await target.exists()) {
        await target.delete();
      }
      if (oldKey != null) {
        await _secureStorage.write(key: _keyName, value: oldKey);
      } else {
        await _secureStorage.delete(key: _keyName);
      }
      _databaseKey = oldKey;
      await initialize();
      rethrow;
    } finally {
      if (await tempFile.exists()) await tempFile.delete();
      await _deleteDatabaseSidecars(tempPath);
    }
  }

  Future<void> adjustStock({
    required String movementId,
    required String businessId,
    required String outletId,
    required String productId,
    required int quantityDelta,
    required String reason,
    required String eventId,
  }) async {
    if (quantityDelta == 0 || reason.trim().isEmpty) {
      throw ArgumentError('Jumlah perubahan dan alasan wajib diisi.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final businessRows = await txn.query('businesses', where: 'id = ?', whereArgs: [businessId], limit: 1);
      if (businessRows.isEmpty) throw StateError('Business workspace was not found.');
      final productRows = await txn.query('products',
          where: 'id = ? AND business_id = ? AND active = 1',
          whereArgs: [productId, businessId], limit: 1);
      if (productRows.isEmpty) throw StateError('Produk tidak ditemukan.');
      final product = productRows.first;
      final policy = businessRows.first['stock_policy'] as String;
      final currentRows = await txn.rawQuery(
        'SELECT COALESCE(SUM(quantity_scaled), 0) AS balance FROM inventory_movements WHERE product_id = ? AND outlet_id = ?',
        [productId, outletId],
      );
      final current = (currentRows.first['balance'] as int?) ?? 0;
      if (policy == 'block_negative' && current + quantityDelta < 0) {
        throw StateError('Penyesuaian akan membuat stok menjadi negatif.');
      }
      await txn.insert('inventory_movements', {
        'id': movementId, 'business_id': businessId, 'outlet_id': outletId,
        'product_id': productId, 'movement_type': 'adjustment',
        'quantity_scaled': quantityDelta, 'quantity_scale': 1,
        'reference_type': 'manual_adjustment', 'reference_id': eventId,
        'occurred_at_utc': now,
      });
      final payload = jsonEncode({
        'movementId': movementId, 'productId': productId,
        'productName': product['name'], 'quantityDelta': quantityDelta,
        'reason': reason.trim(), 'outletId': outletId,
      });
      await txn.insert('sync_outbox', {
        'event_id': eventId, 'business_id': businessId,
        'aggregate_type': 'inventory', 'aggregate_id': movementId,
        'event_type': 'InventoryAdjusted', 'schema_version': 1,
        'payload_json': payload, 'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$movementId-audit', 'business_id': businessId,
        'action': 'inventory.adjusted', 'entity_type': 'product',
        'entity_id': productId,
        'metadata_json': jsonEncode({'quantityDelta': quantityDelta, 'reason': reason.trim()}),
        'occurred_at_utc': now,
      });
    });
  }



  Future<List<Map<String, Object?>>> listCustomers(String businessId) =>
      database.query('customers', where: 'business_id = ?', whereArgs: [businessId], orderBy: 'name COLLATE NOCASE');

  Future<List<Map<String, Object?>>> listSuppliers(String businessId) =>
      database.query('suppliers', where: 'business_id = ?', whereArgs: [businessId], orderBy: 'name COLLATE NOCASE');

  Future<void> createCustomer({
    required String id, required String businessId, required String name,
    String? phone, String? email, String? notes,
  }) async {
    if (name.trim().isEmpty) throw ArgumentError('Nama pelanggan wajib diisi.');
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.insert('customers', {
        'id': id, 'business_id': businessId, 'name': name.trim(),
        'phone': phone?.trim(), 'email': email?.trim(), 'notes': notes?.trim(),
        'created_at_utc': now,
      });
      final payload = jsonEncode({'customerId': id, 'name': name.trim(), 'phone': phone, 'email': email});
      await txn.insert('sync_outbox', {
        'event_id': const Uuid().v4(), 'business_id': businessId,
        'aggregate_type': 'customer', 'aggregate_id': id, 'event_type': 'CustomerCreated',
        'schema_version': 1, 'payload_json': payload,
        'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$id-audit', 'business_id': businessId, 'action': 'customer.created',
        'entity_type': 'customer', 'entity_id': id, 'metadata_json': payload,
        'occurred_at_utc': now,
      });
    });
  }

  Future<void> createSupplier({
    required String id, required String businessId, required String name,
    String? phone, String? email, String? address,
  }) async {
    if (name.trim().isEmpty) throw ArgumentError('Nama pemasok wajib diisi.');
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.insert('suppliers', {
        'id': id, 'business_id': businessId, 'name': name.trim(),
        'phone': phone?.trim(), 'email': email?.trim(), 'address': address?.trim(),
        'created_at_utc': now,
      });
      final payload = jsonEncode({'supplierId': id, 'name': name.trim(), 'phone': phone, 'email': email});
      await txn.insert('sync_outbox', {
        'event_id': const Uuid().v4(), 'business_id': businessId,
        'aggregate_type': 'supplier', 'aggregate_id': id, 'event_type': 'SupplierCreated',
        'schema_version': 1, 'payload_json': payload,
        'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$id-audit', 'business_id': businessId, 'action': 'supplier.created',
        'entity_type': 'supplier', 'entity_id': id, 'metadata_json': payload,
        'occurred_at_utc': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> listExpenses(String businessId) =>
      database.query('expenses', where: 'business_id = ?', whereArgs: [businessId],
          orderBy: 'occurred_at_utc DESC', limit: 100);

  Future<void> createExpense({
    required String expenseId,
    required String businessId,
    required String outletId,
    required String category,
    required String description,
    required int amountMinor,
    required String currencyCode,
    required String paymentMethod,
    required String eventId,
  }) async {
    if (amountMinor <= 0 || category.trim().isEmpty || description.trim().isEmpty) {
      throw ArgumentError('Kategori, deskripsi, dan nominal pengeluaran wajib valid.');
    }
    if (!{'cash', 'bank_transfer', 'card', 'other'}.contains(paymentMethod)) {
      throw ArgumentError('Metode pembayaran pengeluaran tidak didukung.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      Map<String, Object?>? activeShift;
      if (paymentMethod == 'cash') {
        final shifts = await txn.query('shifts',
            where: 'business_id = ? AND outlet_id = ? AND status = ?',
            whereArgs: [businessId, outletId, 'open'], limit: 1);
        if (shifts.isEmpty) throw StateError('Buka shift kasir untuk mencatat pengeluaran tunai.');
        activeShift = shifts.first;
      }
      await txn.insert('expenses', {
        'id': expenseId, 'business_id': businessId, 'outlet_id': outletId,
        'category': category.trim(), 'amount_minor': amountMinor,
        'currency_code': currencyCode, 'description': description.trim(),
        'occurred_at_utc': now,
      });
      if (activeShift != null) {
        final shiftId = activeShift['id'] as String;
        final currentRows = await txn.rawQuery(
          "SELECT COALESCE(SUM(amount_minor), 0) AS balance FROM cash_movements WHERE shift_id = ? AND movement_type IN ('opening_float','cash_sale','cash_in','cash_out')",
          [shiftId],
        );
        final cashBalance = (currentRows.first['balance'] as int?) ?? 0;
        if (amountMinor > cashBalance) throw StateError('Kas shift tidak mencukupi untuk pengeluaran ini.');
        await txn.insert('cash_movements', {
          'id': '$expenseId-cash', 'shift_id': shiftId,
          'movement_type': 'cash_out', 'amount_minor': -amountMinor,
          'reason': 'Pengeluaran: ${description.trim()}', 'created_at_utc': now,
        });
      }
      final payload = jsonEncode({
        'expenseId': expenseId, 'businessId': businessId, 'outletId': outletId,
        'category': category.trim(), 'description': description.trim(),
        'amountMinor': amountMinor, 'currencyCode': currencyCode,
        'paymentMethod': paymentMethod,
      });
      await txn.insert('sync_outbox', {
        'event_id': eventId, 'business_id': businessId,
        'aggregate_type': 'expense', 'aggregate_id': expenseId,
        'event_type': 'ExpenseRecorded', 'schema_version': 1,
        'payload_json': payload, 'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$expenseId-audit', 'business_id': businessId,
        'action': 'expense.created', 'entity_type': 'expense', 'entity_id': expenseId,
        'metadata_json': payload, 'occurred_at_utc': now,
      });
    });
  }

  Future<void> recordCashMovement({
    required String movementId,
    required String businessId,
    required String outletId,
    required int amountMinor,
    required String movementType,
    required String reason,
    required String eventId,
  }) async {
    if (amountMinor <= 0 || reason.trim().isEmpty || !{'cash_in', 'cash_out'}.contains(movementType)) {
      throw ArgumentError('Jenis, nominal, dan alasan mutasi kas tidak valid.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final shifts = await txn.query('shifts',
          where: 'business_id = ? AND outlet_id = ? AND status = ?',
          whereArgs: [businessId, outletId, 'open'], limit: 1);
      if (shifts.isEmpty) throw StateError('Tidak ada shift terbuka.');
      final shiftId = shifts.first['id'] as String;
      final currentRows = await txn.rawQuery(
        "SELECT COALESCE(SUM(amount_minor), 0) AS balance FROM cash_movements WHERE shift_id = ? AND movement_type IN ('opening_float','cash_sale','cash_in','cash_out')",
        [shiftId],
      );
      final balance = (currentRows.first['balance'] as int?) ?? 0;
      if (movementType == 'cash_out' && amountMinor > balance) {
        throw StateError('Kas shift tidak mencukupi.');
      }
      final signedAmount = movementType == 'cash_out' ? -amountMinor : amountMinor;
      await txn.insert('cash_movements', {
        'id': movementId, 'shift_id': shiftId, 'movement_type': movementType,
        'amount_minor': signedAmount, 'reason': reason.trim(), 'created_at_utc': now,
      });
      final payload = jsonEncode({
        'movementId': movementId, 'shiftId': shiftId, 'movementType': movementType,
        'amountMinor': signedAmount, 'reason': reason.trim(),
      });
      await txn.insert('sync_outbox', {
        'event_id': eventId, 'business_id': businessId,
        'aggregate_type': 'cash_shift', 'aggregate_id': shiftId,
        'event_type': 'CashMovementRecorded', 'schema_version': 1,
        'payload_json': payload, 'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$movementId-audit', 'business_id': businessId,
        'action': 'cash.movement_recorded', 'entity_type': 'cash_shift', 'entity_id': shiftId,
        'metadata_json': payload, 'occurred_at_utc': now,
      });
    });
  }

  Future<Map<String, Object?>?> getActiveShift(String businessId, String outletId) async {
    final rows = await database.query(
      'shifts',
      where: 'business_id = ? AND outlet_id = ? AND status = ?',
      whereArgs: [businessId, outletId, 'open'],
      orderBy: 'opened_at_utc DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> openShift({
    required String shiftId,
    required String businessId,
    required String outletId,
    required int openingFloatMinor,
  }) async {
    if (openingFloatMinor < 0) throw ArgumentError('Modal awal tidak boleh negatif.');
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final existing = await txn.query(
        'shifts',
        where: 'business_id = ? AND outlet_id = ? AND status = ?',
        whereArgs: [businessId, outletId, 'open'],
        limit: 1,
      );
      if (existing.isNotEmpty) throw StateError('Masih ada shift yang terbuka.');
      await txn.insert('shifts', {
        'id': shiftId, 'business_id': businessId, 'outlet_id': outletId,
        'opening_float_minor': openingFloatMinor, 'status': 'open',
        'opened_at_utc': now,
      });
      await txn.insert('cash_movements', {
        'id': '$shiftId-opening', 'shift_id': shiftId,
        'movement_type': 'opening_float', 'amount_minor': openingFloatMinor,
        'reason': 'Modal awal shift', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$shiftId-audit-open', 'business_id': businessId,
        'action': 'shift.opened', 'entity_type': 'shift', 'entity_id': shiftId,
        'metadata_json': jsonEncode({'openingFloatMinor': openingFloatMinor}),
        'occurred_at_utc': now,
      });
    });
  }

  Future<Map<String, int>> closeShift({
    required String shiftId,
    required String businessId,
    required int closingCountMinor,
  }) async {
    if (closingCountMinor < 0) throw ArgumentError('Uang kas terhitung tidak boleh negatif.');
    final now = DateTime.now().toUtc().toIso8601String();
    return database.transaction((txn) async {
      final shifts = await txn.query('shifts',
          where: 'id = ? AND business_id = ? AND status = ?',
          whereArgs: [shiftId, businessId, 'open'], limit: 1);
      if (shifts.isEmpty) throw StateError('Shift tidak ditemukan atau sudah ditutup.');
      final movementRows = await txn.rawQuery(
        "SELECT COALESCE(SUM(amount_minor), 0) AS expected FROM cash_movements WHERE shift_id = ? AND movement_type IN ('opening_float','cash_sale','cash_in','cash_out')",
        [shiftId],
      );
      final expected = (movementRows.first['expected'] as int?) ?? 0;
      final variance = closingCountMinor - expected;
      await txn.update('shifts', {
        'closing_count_minor': closingCountMinor,
        'variance_minor': variance,
        'status': 'closed',
        'closed_at_utc': now,
      }, where: 'id = ?', whereArgs: [shiftId]);
      await txn.insert('cash_movements', {
        'id': '$shiftId-closing', 'shift_id': shiftId,
        'movement_type': 'closing_count', 'amount_minor': closingCountMinor,
        'reason': 'Hitung kas saat penutupan', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$shiftId-audit-close', 'business_id': businessId,
        'action': 'shift.closed', 'entity_type': 'shift', 'entity_id': shiftId,
        'metadata_json': jsonEncode({
          'expectedMinor': expected, 'closingCountMinor': closingCountMinor,
          'varianceMinor': variance,
        }),
        'occurred_at_utc': now,
      });
      return {'expected': expected, 'counted': closingCountMinor, 'variance': variance};
    });
  }

  Future<void> close() async {
    await _database?.close();
    _database = null;
  }
}
