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

final localDatabaseProvider = Provider<LocalDatabase>((ref) {
  throw StateError('LocalDatabase has not been initialized.');
});

class LocalDatabase {
  LocalDatabase({FlutterSecureStorage? secureStorage})
      : _secureStorage = secureStorage ?? const FlutterSecureStorage();

  static const _schemaVersion = 3;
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
    final databasePath = p.join(directory.path, 'kasheer.db');
    final key = await _loadOrCreateKey(databasePath);
    _databasePath = databasePath;
    _databaseKey = key;
    final escapedKey = key.replaceAll("'", "''");
    _database = await databaseFactoryFfi.openDatabase(
      _databasePath!,
      options: OpenDatabaseOptions(
        version: _schemaVersion,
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
            'version': 3,
            'description': 'Initial KaSheer local POS schema with durable sync inbox, cursors and event timestamps',
            'applied_at_utc': DateTime.now().toUtc().toIso8601String(),
          });
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await db.execute("ALTER TABLE sync_inbox ADD COLUMN business_id TEXT");
            await db.execute("ALTER TABLE sync_inbox ADD COLUMN aggregate_type TEXT");
            await db.execute("ALTER TABLE sync_inbox ADD COLUMN aggregate_id TEXT");
            await db.execute("ALTER TABLE sync_inbox ADD COLUMN event_type TEXT");
            await db.execute("ALTER TABLE sync_inbox ADD COLUMN schema_version INTEGER NOT NULL DEFAULT 1");
            await db.execute("ALTER TABLE sync_inbox ADD COLUMN origin_sequence INTEGER NOT NULL DEFAULT 0");
            await db.execute("ALTER TABLE sync_inbox ADD COLUMN payload_json TEXT NOT NULL DEFAULT '{}'");
            await db.execute("ALTER TABLE sync_inbox ADD COLUMN payload_hash TEXT NOT NULL DEFAULT ''");
            await db.execute("CREATE UNIQUE INDEX IF NOT EXISTS idx_sync_inbox_origin_sequence ON sync_inbox(business_id, origin_device_id, origin_sequence)");
            await db.execute("CREATE TABLE IF NOT EXISTS sync_cursors (business_id TEXT NOT NULL, transport_id TEXT NOT NULL, cursor TEXT, updated_at_utc TEXT NOT NULL, PRIMARY KEY(business_id, transport_id))");
            await db.execute("CREATE TABLE IF NOT EXISTS sync_conflicts (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, event_id TEXT NOT NULL, aggregate_type TEXT NOT NULL, aggregate_id TEXT NOT NULL, reason TEXT NOT NULL, payload_json TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'open', created_at_utc TEXT NOT NULL, resolved_at_utc TEXT)");
            await db.insert('schema_migrations', {
              'version': 2,
              'description': 'Durable sync inbox, cursors and conflict records',
              'applied_at_utc': DateTime.now().toUtc().toIso8601String(),
            });
          }
          if (oldVersion < 3) {
            await db.execute("ALTER TABLE sync_inbox ADD COLUMN created_at_utc TEXT");
            await db.insert('schema_migrations', {
              'version': 3,
              'description': 'Preserve source event timestamps in sync inbox',
              'applied_at_utc': DateTime.now().toUtc().toIso8601String(),
            });
          }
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
    final previousIdentity = await database.query(
      'local_device_identity',
      columns: ['device_id'],
      where: 'id = ?',
      whereArgs: [1],
      limit: 1,
    );
    final previousDeviceId = previousIdentity.isEmpty
        ? null
        : previousIdentity.first['device_id'] as String?;
    if (previousDeviceId != null && previousDeviceId != id) {
      await database.update(
        'devices',
        {'status': 'revoked', 'last_seen_at_utc': now},
        where: 'device_id = ?',
        whereArgs: [previousDeviceId],
      );
    }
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
    if (existing != null) {
      if (existing.length >= 40) return existing;
      throw StateError('The stored database key is invalid. Restore a verified backup; a new key will not be generated over existing data.');
    }
    final databaseFiles = [
      File(databasePath),
      File('$databasePath-wal'),
      File('$databasePath-shm'),
    ];
    for (final file in databaseFiles) {
      if (await file.exists() && await file.length() > 0) {
        throw StateError('The database key is missing from secure storage. Restore a verified backup; refusing to replace the key and lose access to local data.');
      }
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
      event_id TEXT PRIMARY KEY, business_id TEXT NOT NULL,
      aggregate_type TEXT NOT NULL, aggregate_id TEXT NOT NULL, event_type TEXT NOT NULL,
      schema_version INTEGER NOT NULL, origin_device_id TEXT NOT NULL,
      origin_sequence INTEGER NOT NULL, payload_json TEXT NOT NULL, payload_hash TEXT NOT NULL,
      created_at_utc TEXT, received_at_utc TEXT NOT NULL, applied_at_utc TEXT,
      status TEXT NOT NULL CHECK(status IN ('received','applied','conflict','quarantined')),
      UNIQUE(business_id, origin_device_id, origin_sequence)
    )""",
    """CREATE TABLE sync_cursors (
      business_id TEXT NOT NULL, transport_id TEXT NOT NULL, cursor TEXT,
      updated_at_utc TEXT NOT NULL, PRIMARY KEY(business_id, transport_id)
    )""",
    """CREATE TABLE sync_conflicts (
      id TEXT PRIMARY KEY, business_id TEXT NOT NULL, event_id TEXT NOT NULL,
      aggregate_type TEXT NOT NULL, aggregate_id TEXT NOT NULL, reason TEXT NOT NULL,
      payload_json TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'open',
      created_at_utc TEXT NOT NULL, resolved_at_utc TEXT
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



  Future<List<Map<String, Object?>>> listDevices(String businessId) async {
    return database.query(
      'devices',
      where: 'business_id = ?',
      whereArgs: [businessId],
      orderBy: 'registered_at_utc ASC',
    );
  }

  /// Adds a device ID to the local business trust list. The relay must still
  /// authenticate the peer with a device-scoped token and HMAC secret.
  Future<void> registerTrustedDevice({
    required String businessId,
    required String deviceId,
    required String deviceName,
    required String platform,
  }) async {
    final normalizedId = deviceId.trim();
    if (normalizedId.isEmpty || normalizedId == _deviceId ||
        !RegExp(r'^[0-9a-fA-F-]{36}
    final rows = await database.query(
      'sync_cursors',
      columns: ['cursor'],
      where: 'business_id = ? AND transport_id = ?',
      whereArgs: [businessId, transportId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['cursor'] as String?;
  }

  Future<void> saveSyncCursor({
    required String businessId,
    required String transportId,
    required String? cursor,
  }) async {
    await database.insert(
      'sync_cursors',
      {
        'business_id': businessId,
        'transport_id': transportId,
        'cursor': cursor,
        'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Persist a pulled batch before advancing its cursor. Replayed event IDs are
  /// idempotent; conflicting origin sequence reuse is rejected by the unique
  /// index and must be investigated rather than silently overwritten.
  Future<int> storeIncomingSyncEvents(List<Map<String, Object?>> events) async {
    if (events.isEmpty) return 0;
    final now = DateTime.now().toUtc().toIso8601String();
    return database.transaction((txn) async {
      var inserted = 0;
      for (final event in events) {
        final eventId = event['eventId'];
        final businessId = event['businessId'];
        final aggregateType = event['aggregateType'];
        final aggregateId = event['aggregateId'];
        final eventType = event['eventType'];
        final schemaVersion = event['schemaVersion'];
        final originDeviceId = event['originDeviceId'];
        final originSequence = event['originSequence'];
        final payloadJson = event['payloadJson'];
        final payloadHash = event['payloadHash'];
        if (eventId is! String || eventId.isEmpty ||
            businessId is! String || businessId.isEmpty ||
            aggregateType is! String || aggregateType.isEmpty ||
            aggregateId is! String || aggregateId.isEmpty ||
            eventType is! String || eventType.isEmpty ||
            schemaVersion is! int || schemaVersion != 1 ||
            originDeviceId is! String || originDeviceId.isEmpty ||
            originSequence is! int || originSequence <= 0 ||
            payloadJson is! String || payloadHash is! String) {
          throw const FormatException('Incoming sync event has an invalid envelope.');
        }
        if (sha256.convert(utf8.encode(payloadJson)).toString() != payloadHash) {
          throw const FormatException('Incoming sync event payload hash is invalid.');
        }
        final business = await txn.query(
          'businesses', columns: ['id'], where: 'id = ?', whereArgs: [businessId], limit: 1,
        );
        if (business.isEmpty) {
          throw StateError('Incoming event belongs to an unknown business workspace.');
        }
        final pairedDevice = await txn.query(
          'devices',
          columns: ['device_id'],
          where: 'business_id = ? AND device_id = ? AND status = ?',
          whereArgs: [businessId, originDeviceId, 'active'],
          limit: 1,
        );
        if (pairedDevice.isEmpty) {
          throw StateError('Incoming event came from an unpaired or revoked device.');
        }
        await txn.update(
          'devices',
          {'last_seen_at_utc': now},
          where: 'business_id = ? AND device_id = ? AND status = ?',
          whereArgs: [businessId, originDeviceId, 'active'],
        );
        final existing = await txn.query(
          'sync_inbox',
          columns: ['payload_hash', 'origin_device_id', 'origin_sequence', 'business_id'],
          where: 'event_id = ?',
          whereArgs: [eventId],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          final prior = existing.first;
          if (prior['payload_hash'] != payloadHash ||
              prior['origin_device_id'] != originDeviceId ||
              prior['origin_sequence'] != originSequence ||
              prior['business_id'] != businessId) {
            throw StateError('An existing event ID was replayed with different content or origin metadata.');
          }
          continue;
        }
        await txn.insert('sync_inbox', {
          'event_id': eventId,
          'business_id': businessId,
          'aggregate_type': aggregateType,
          'aggregate_id': aggregateId,
          'event_type': eventType,
          'schema_version': schemaVersion,
          'origin_device_id': originDeviceId,
          'origin_sequence': originSequence,
          'payload_json': payloadJson,
          'payload_hash': payloadHash,
          'created_at_utc': event['createdAtUtc'] as String?,
          'received_at_utc': now,
          'status': 'received',
        });
        inserted++;
      }
      return inserted;
    });
  }

  Future<List<Map<String, Object?>>> listIncomingSyncEvents({
    String? businessId,
    int limit = 100,
  }) async {
    return database.query(
      'sync_inbox',
      where: businessId == null ? 'status = ?' : 'business_id = ? AND status = ?',
      whereArgs: businessId == null ? ['received'] : [businessId, 'received'],
      orderBy: 'received_at_utc ASC',
      limit: limit,
    );
  }

  /// Applies supported incoming business events exactly once. Each event's
  /// business effects, audit record and inbox status are committed atomically.
  /// Unsupported or inconsistent events are preserved as open conflicts.
  Future<Map<String, int>> applyPendingSyncEvents({
    required String businessId,
    int limit = 100,
  }) async {
    final pending = await database.query(
      'sync_inbox',
      where: 'business_id = ? AND status = ?',
      whereArgs: [businessId, 'received'],
      orderBy: 'origin_device_id ASC, origin_sequence ASC',
      limit: limit,
    );
    var applied = 0;
    var conflicted = 0;

    for (final event in pending) {
      final eventId = event['event_id'] as String;
      final payloadJson = event['payload_json'] as String;
      final originDeviceId = event['origin_device_id'] as String;
      final eventType = event['event_type'] as String;
      final aggregateType = event['aggregate_type'] as String;
      final aggregateId = event['aggregate_id'] as String;
      final schemaVersion = event['schema_version'] as int;
      final payloadHash = event['payload_hash'] as String;
      final occurredAt = (event['created_at_utc'] as String?) ??
          (event['received_at_utc'] as String);
      try {
        if (schemaVersion != 1 ||
            sha256.convert(utf8.encode(payloadJson)).toString() != payloadHash) {
          throw const FormatException('Incoming event schema or payload hash is invalid.');
        }
        final decoded = jsonDecode(payloadJson);
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('Event payload must be a JSON object.');
        }
        final payload = decoded;
        String stringValue(String key) {
          final value = payload[key];
          if (value is! String || value.isEmpty) {
            throw FormatException('Missing or invalid $key in $eventType.');
          }
          return value;
        }
        int intValue(String key) {
          final value = payload[key];
          if (value is! int) throw FormatException('Missing or invalid $key in $eventType.');
          return value;
        }

        await database.transaction((txn) async {
          final current = await txn.query(
            'sync_inbox',
            columns: ['status'],
            where: 'event_id = ?',
            whereArgs: [eventId],
            limit: 1,
          );
          if (current.isEmpty || current.first['status'] != 'received') return;

          switch (eventType) {
            case 'ModuleConfigurationChanged':
              final moduleId = stringValue('moduleId');
              final enabled = payload['enabled'];
              if (enabled is! bool) throw StateError('Module enabled flag is invalid.');
              final moduleRows = await txn.rawQuery(
                'SELECT m.dependencies_json FROM module_catalog m JOIN workspace_modules w ON w.module_id = m.id WHERE w.business_id = ? AND m.id = ?',
                [businessId, moduleId],
              );
              if (moduleRows.isEmpty) throw StateError('Incoming module is not available in this app version.');
              final modules = await txn.rawQuery(
                'SELECT m.id, m.display_name, m.dependencies_json, w.enabled FROM module_catalog m JOIN workspace_modules w ON w.module_id = m.id WHERE w.business_id = ?',
                [businessId],
              );
              final byId = {for (final row in modules) row['id'] as String: row};
              if (enabled) {
                final dependencies = (jsonDecode(moduleRows.first['dependencies_json'] as String) as List<dynamic>).cast<String>();
                for (final dependency in dependencies) {
                  if (byId[dependency] == null || byId[dependency]!['enabled'] != 1) {
                    throw StateError('Module dependency is not enabled: $dependency.');
                  }
                }
              } else {
                for (final module in modules) {
                  if (module['enabled'] != 1) continue;
                  final dependencies = (jsonDecode(module['dependencies_json'] as String) as List<dynamic>).cast<String>();
                  if (dependencies.contains(moduleId)) {
                    throw StateError('Module is still required by ${module['display_name']}.');
                  }
                }
              }
              await txn.update(
                'workspace_modules',
                {'enabled': enabled ? 1 : 0, 'enabled_at_utc': enabled ? occurredAt : null},
                where: 'business_id = ? AND module_id = ?',
                whereArgs: [businessId, moduleId],
              );
              break;

            case 'ProductCreated':
              final productId = stringValue('productId');
              final outletId = stringValue('outletId');
              final existing = await txn.query('products', where: 'id = ?', whereArgs: [productId], limit: 1);
              if (existing.isNotEmpty) throw StateError('Product ID already exists.');
              await txn.insert('products', {
                'id': productId,
                'business_id': businessId,
                'outlet_id': outletId,
                'sku': stringValue('sku'),
                'name': stringValue('name'),
                'unit': (payload['unit'] as String?) ?? 'pcs',
                'price_minor': intValue('priceMinor'),
                'cost_minor': (payload['costMinor'] as int?) ?? 0,
                'currency_code': stringValue('currencyCode'),
                'track_inventory': payload['trackInventory'] == false ? 0 : 1,
                'created_at_utc': occurredAt,
                'updated_at_utc': occurredAt,
              });
              final openingStock = (payload['openingStock'] as int?) ?? 0;
              if (openingStock < 0) throw StateError('Opening stock cannot be negative.');
              if (openingStock > 0) {
                await txn.insert('inventory_movements', {
                  'id': '$productId-opening',
                  'business_id': businessId,
                  'outlet_id': outletId,
                  'product_id': productId,
                  'movement_type': 'opening_balance',
                  'quantity_scaled': openingStock,
                  'quantity_scale': 1,
                  'reference_type': 'product',
                  'reference_id': productId,
                  'occurred_at_utc': occurredAt,
                });
              }
              break;

            case 'InventoryAdjusted':
              final productId = stringValue('productId');
              final outletId = stringValue('outletId');
              final movementId = stringValue('movementId');
              final product = await txn.query(
                'products',
                where: 'id = ? AND business_id = ?',
                whereArgs: [productId, businessId],
                limit: 1,
              );
              if (product.isEmpty) throw StateError('Inventory adjustment references an unknown product.');
              final delta = intValue('quantityDelta');
              if (delta == 0) throw StateError('Inventory adjustment cannot be zero.');
              final policyRows = await txn.query('businesses', columns: ['stock_policy'], where: 'id = ?', whereArgs: [businessId], limit: 1);
              if (policyRows.first['stock_policy'] == 'block_negative') {
                final balanceRows = await txn.rawQuery(
                  'SELECT COALESCE(SUM(quantity_scaled), 0) AS balance FROM inventory_movements WHERE product_id = ? AND outlet_id = ?',
                  [productId, outletId],
                );
                final balance = (balanceRows.first['balance'] as int?) ?? 0;
                if (balance + delta < 0) throw StateError('Remote inventory adjustment would make stock negative.');
              }
              await txn.insert('inventory_movements', {
                'id': movementId,
                'business_id': businessId,
                'outlet_id': outletId,
                'product_id': productId,
                'movement_type': 'adjustment',
                'quantity_scaled': delta,
                'quantity_scale': 1,
                'reference_type': 'remote_adjustment',
                'reference_id': eventId,
                'occurred_at_utc': occurredAt,
              });
              break;

            case 'CustomerCreated':
              await txn.insert('customers', {
                'id': stringValue('customerId'),
                'business_id': businessId,
                'name': stringValue('name'),
                'phone': payload['phone'],
                'email': payload['email'],
                'created_at_utc': occurredAt,
              });
              break;

            case 'SupplierCreated':
              await txn.insert('suppliers', {
                'id': stringValue('supplierId'),
                'business_id': businessId,
                'name': stringValue('name'),
                'phone': payload['phone'],
                'email': payload['email'],
                'created_at_utc': occurredAt,
              });
              break;

            case 'ShiftOpened':
              final shiftId = stringValue('shiftId');
              final outletId = stringValue('outletId');
              final opening = intValue('openingFloatMinor');
              if (opening < 0) throw StateError('Opening float cannot be negative.');
              await txn.insert('shifts', {
                'id': shiftId,
                'business_id': businessId,
                'outlet_id': outletId,
                'opening_float_minor': opening,
                'status': 'open',
                'opened_at_utc': (payload['openedAtUtc'] as String?) ?? occurredAt,
              });
              await txn.insert('cash_movements', {
                'id': '$shiftId-opening',
                'shift_id': shiftId,
                'movement_type': 'opening_float',
                'amount_minor': opening,
                'reason': 'Remote shift opening',
                'created_at_utc': occurredAt,
              });
              break;

            case 'ShiftClosed':
              final shiftId = stringValue('shiftId');
              final shifts = await txn.query(
                'shifts',
                where: 'id = ? AND business_id = ? AND status = ?',
                whereArgs: [shiftId, businessId, 'open'],
                limit: 1,
              );
              if (shifts.isEmpty) throw StateError('Shift close arrived without its opening event.');
              final counted = intValue('closingCountMinor');
              final expected = intValue('expectedMinor');
              final variance = intValue('varianceMinor');
              if (counted < 0 || counted - expected != variance) {
                throw StateError('Shift close reconciliation values are inconsistent.');
              }
              await txn.update('shifts', {
                'closing_count_minor': counted,
                'variance_minor': variance,
                'status': 'closed',
                'closed_at_utc': (payload['closedAtUtc'] as String?) ?? occurredAt,
              }, where: 'id = ?', whereArgs: [shiftId]);
              await txn.insert('cash_movements', {
                'id': '$shiftId-closing',
                'shift_id': shiftId,
                'movement_type': 'closing_count',
                'amount_minor': counted,
                'reason': 'Remote shift closing',
                'created_at_utc': occurredAt,
              });
              break;

            case 'CashMovementRecorded':
              final shiftId = stringValue('shiftId');
              final shift = await txn.query('shifts', where: 'id = ? AND business_id = ?', whereArgs: [shiftId, businessId], limit: 1);
              if (shift.isEmpty) throw StateError('Cash movement references an unknown shift.');
              await txn.insert('cash_movements', {
                'id': stringValue('movementId'),
                'shift_id': shiftId,
                'movement_type': stringValue('movementType'),
                'amount_minor': intValue('amountMinor'),
                'reason': stringValue('reason'),
                'created_at_utc': occurredAt,
              });
              break;

            case 'SaleCompleted':
              final saleId = stringValue('saleId');
              final outletId = stringValue('outletId');
              final shiftId = stringValue('shiftId');
              final currency = stringValue('currency');
              final subtotal = intValue('subtotalMinor');
              final shift = await txn.query('shifts', where: 'id = ? AND business_id = ?', whereArgs: [shiftId, businessId], limit: 1);
              if (shift.isEmpty) throw StateError('Sale arrived before its cash shift opening.');
              final lines = payload['lines'];
              if (lines is! List || lines.isEmpty) throw StateError('Sale has no line items.');
              await txn.insert('sales', {
                'id': saleId,
                'business_id': businessId,
                'outlet_id': outletId,
                'receipt_number': stringValue('receiptNumber'),
                'status': 'completed',
                'subtotal_minor': subtotal,
                'discount_minor': 0,
                'tax_minor': 0,
                'total_minor': subtotal,
                'currency_code': currency,
                'created_at_utc': occurredAt,
              });
              var lineIndex = 0;
              for (final rawLine in lines) {
                if (rawLine is! Map<String, dynamic>) throw StateError('Sale line is invalid.');
                lineIndex++;
                final productId = rawLine['productId'] as String?;
                final quantity = rawLine['quantity'] as int;
                final price = rawLine['price'] as int;
                final lineTotal = rawLine['lineTotal'] as int;
                final tracks = rawLine['tracksInventory'] == true;
                await txn.insert('sale_lines', {
                  'id': '$saleId-line-$lineIndex',
                  'sale_id': saleId,
                  'product_id': productId,
                  'description_snapshot': rawLine['name'] as String,
                  'quantity_scaled': quantity,
                  'quantity_scale': 1,
                  'unit_price_minor': price,
                  'line_total_minor': lineTotal,
                  'currency_code': currency,
                });
                if (tracks) {
                  if (productId == null) throw StateError('Tracked sale line has no product reference.');
                  final policyRows = await txn.query('businesses', columns: ['stock_policy'], where: 'id = ?', whereArgs: [businessId], limit: 1);
                  if (policyRows.first['stock_policy'] == 'block_negative') {
                    final balanceRows = await txn.rawQuery(
                      'SELECT COALESCE(SUM(quantity_scaled), 0) AS balance FROM inventory_movements WHERE product_id = ? AND outlet_id = ?',
                      [productId, outletId],
                    );
                    final balance = (balanceRows.first['balance'] as int?) ?? 0;
                    if (balance < quantity) throw StateError('Remote sale would make stock negative for product $productId.');
                  }
                  await txn.insert('inventory_movements', {
                    'id': '$saleId-stock-$lineIndex',
                    'business_id': businessId,
                    'outlet_id': outletId,
                    'product_id': productId,
                    'movement_type': 'sale',
                    'quantity_scaled': -quantity,
                    'quantity_scale': 1,
                    'reference_type': 'sale',
                    'reference_id': saleId,
                    'occurred_at_utc': occurredAt,
                  });
                }
              }
              await txn.insert('payments', {
                'id': '$saleId-payment-remote',
                'sale_id': saleId,
                'method': 'cash',
                'amount_minor': subtotal,
                'currency_code': currency,
                'status': 'completed',
                'created_at_utc': occurredAt,
              });
              await txn.insert('cash_movements', {
                'id': '$saleId-cash',
                'shift_id': shiftId,
                'movement_type': 'cash_sale',
                'amount_minor': subtotal,
                'reason': 'Remote sale $saleId',
                'created_at_utc': occurredAt,
              });
              break;

            case 'ExpenseRecorded':
              final expenseId = stringValue('expenseId');
              final outletId = stringValue('outletId');
              final amount = intValue('amountMinor');
              final paymentMethod = stringValue('paymentMethod');
              await txn.insert('expenses', {
                'id': expenseId,
                'business_id': businessId,
                'outlet_id': outletId,
                'category': stringValue('category'),
                'amount_minor': amount,
                'currency_code': stringValue('currencyCode'),
                'description': stringValue('description'),
                'occurred_at_utc': occurredAt,
              });
              if (paymentMethod == 'cash') {
                final shiftId = stringValue('shiftId');
                final shift = await txn.query('shifts', where: 'id = ? AND business_id = ?', whereArgs: [shiftId, businessId], limit: 1);
                if (shift.isEmpty) throw StateError('Cash expense arrived before its shift opening.');
                await txn.insert('cash_movements', {
                  'id': '$expenseId-cash',
                  'shift_id': shiftId,
                  'movement_type': 'cash_out',
                  'amount_minor': -amount,
                  'reason': 'Remote expense: ${stringValue('description')}',
                  'created_at_utc': occurredAt,
                });
              }
              break;

            case 'SaleRefunded':
              final refundId = stringValue('refundId');
              final saleId = stringValue('saleId');
              final sales = await txn.query('sales', where: 'id = ? AND business_id = ? AND status = ?', whereArgs: [saleId, businessId, 'completed'], limit: 1);
              if (sales.isEmpty) throw StateError('Refund arrived without its completed sale.');
              final amount = intValue('amountMinor');
              final method = stringValue('method');
              final refundLines = payload['lines'];
              if (refundLines is! List) throw StateError('Refund lines are invalid.');
              await txn.insert('refunds', {
                'id': refundId,
                'sale_id': saleId,
                'amount_minor': amount,
                'reason': stringValue('reason'),
                'status': 'completed',
                'created_at_utc': occurredAt,
              });
              var refundIndex = 0;
              for (final rawLine in refundLines) {
                if (rawLine is! Map<String, dynamic>) throw StateError('Refund line is invalid.');
                refundIndex++;
                final saleLineId = '$saleId-line-$refundIndex';
                final productId = rawLine['productId'] as String?;
                final quantity = rawLine['quantity'] as int;
                final lineAmount = rawLine['amountMinor'] as int;
                await txn.insert('refund_lines', {
                  'id': '$refundId-line-$refundIndex',
                  'refund_id': refundId,
                  'sale_line_id': saleLineId,
                  'product_id': productId,
                  'quantity_scaled': quantity,
                  'amount_minor': lineAmount,
                });
                if (payload['restockItems'] == true && productId != null) {
                  await txn.insert('inventory_movements', {
                    'id': '$refundId-stock-$refundIndex',
                    'business_id': businessId,
                    'outlet_id': (payload['outletId'] as String?) ?? (sales.first['outlet_id'] as String),
                    'product_id': productId,
                    'movement_type': 'customer_return',
                    'quantity_scaled': quantity,
                    'quantity_scale': 1,
                    'reference_type': 'refund',
                    'reference_id': refundId,
                    'occurred_at_utc': occurredAt,
                  });
                }
              }
              await txn.insert('refund_payments', {
                'id': '$refundId-payment',
                'refund_id': refundId,
                'method': method,
                'amount_minor': amount,
                'currency_code': stringValue('currencyCode'),
                'status': 'completed',
                'created_at_utc': occurredAt,
              });
              if (method == 'cash') {
                final shiftId = stringValue('shiftId');
                final shift = await txn.query('shifts', where: 'id = ? AND business_id = ?', whereArgs: [shiftId, businessId], limit: 1);
                if (shift.isEmpty) throw StateError('Cash refund arrived before its shift opening.');
                await txn.insert('cash_movements', {
                  'id': '$refundId-cash',
                  'shift_id': shiftId,
                  'movement_type': 'cash_out',
                  'amount_minor': -amount,
                  'reason': 'Remote refund $refundId',
                  'created_at_utc': occurredAt,
                });
              }
              await txn.update('sales', {'status': 'refunded'}, where: 'id = ?', whereArgs: [saleId]);
              break;

            default:
              throw StateError('Unsupported sync event type: $eventType');
          }

          await txn.insert('audit_logs', {
            'id': '$eventId-remote-audit',
            'business_id': businessId,
            'device_id': originDeviceId,
            'action': 'sync.event_applied',
            'entity_type': aggregateType,
            'entity_id': aggregateId,
            'metadata_json': payloadJson,
            'occurred_at_utc': occurredAt,
          });
          final appliedAt = DateTime.now().toUtc().toIso8601String();
          await txn.update('sync_inbox', {
            'status': 'applied',
            'applied_at_utc': appliedAt,
          }, where: 'event_id = ? AND status = ?', whereArgs: [eventId, 'received']);
          await txn.update(
            'sync_conflicts',
            {'status': 'resolved', 'resolved_at_utc': appliedAt},
            where: 'event_id = ? AND status = ?',
            whereArgs: [eventId, 'retrying'],
          );
        });
        applied++;
      } catch (error) {
        await database.transaction((txn) async {
          final conflictAt = DateTime.now().toUtc().toIso8601String();
          final retryingConflict = await txn.query(
            'sync_conflicts',
            columns: ['id'],
            where: 'event_id = ? AND status = ?',
            whereArgs: [eventId, 'retrying'],
            limit: 1,
          );
          if (retryingConflict.isNotEmpty) {
            await txn.update(
              'sync_conflicts',
              {'status': 'open', 'reason': error.toString(), 'created_at_utc': conflictAt},
              where: 'id = ?',
              whereArgs: [retryingConflict.first['id']],
            );
          } else {
            await txn.insert('sync_conflicts', {
              'id': const Uuid().v4(),
              'business_id': businessId,
              'event_id': eventId,
              'aggregate_type': aggregateType,
              'aggregate_id': aggregateId,
              'reason': error.toString(),
              'payload_json': payloadJson,
              'status': 'open',
              'created_at_utc': conflictAt,
            });
          }
          await txn.update('sync_inbox', {'status': 'conflict'}, where: 'event_id = ? AND status = ?', whereArgs: [eventId, 'received']);
        });
        conflicted++;
      }
    }
    return {'applied': applied, 'conflict': conflicted};
  }

  Future<void> retrySyncConflict(String conflictId) async {
    await database.transaction((txn) async {
      final conflicts = await txn.query(
        'sync_conflicts',
        where: 'id = ? AND status = ?',
        whereArgs: [conflictId, 'open'],
        limit: 1,
      );
      if (conflicts.isEmpty) throw StateError('Conflict record was not found.');
      final eventId = conflicts.first['event_id'] as String;
      await txn.update(
        'sync_inbox',
        {'status': 'received'},
        where: 'event_id = ? AND status = ?',
        whereArgs: [eventId, 'conflict'],
      );
      await txn.update(
        'sync_conflicts',
        {'status': 'retrying'},
        where: 'id = ?',
        whereArgs: [conflictId],
      );
      await txn.insert('audit_logs', {
        'id': const Uuid().v4(),
        'business_id': conflicts.first['business_id'] as String,
        'device_id': _deviceId,
        'action': 'sync.conflict_retry_requested',
        'entity_type': 'sync_event',
        'entity_id': eventId,
        'metadata_json': jsonEncode({'conflictId': conflictId}),
        'occurred_at_utc': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }

  Future<List<Map<String, Object?>>> listSyncConflicts(String businessId) async {
    return database.query(
      'sync_conflicts',
      where: 'business_id = ? AND status = ?',
      whereArgs: [businessId, 'open'],
      orderBy: 'created_at_utc DESC',
      limit: 100,
    );
  }

  Future<Map<String, int>> getSyncInboxSummary(String businessId) async {
    final rows = await database.rawQuery(
      'SELECT status, COUNT(*) AS total FROM sync_inbox WHERE business_id = ? GROUP BY status',
      [businessId],
    );
    final summary = <String, int>{'received': 0, 'applied': 0, 'conflict': 0, 'quarantined': 0};
    for (final row in rows) {
      summary[row['status'] as String] = row['total'] as int;
    }
    return summary;
  }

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
      final rows = await database.rawQuery('SELECT COUNT(*) AS value FROM $table WHERE $where', args);
      return (rows.first['value'] as int?) ?? 0;
    }
    Future<int> sum(String sql, List<Object?> args) async {
      final rows = await database.rawQuery(sql, args);
      return (rows.first['value'] as int?) ?? 0;
    }
    final grossSales = await sum(
      'SELECT COALESCE(SUM(total_minor), 0) AS value FROM sales WHERE business_id = ?',
      [businessId],
    );
    final refunds = await sum(
      'SELECT COALESCE(SUM(r.amount_minor), 0) AS value FROM refunds r JOIN sales s ON s.id = r.sale_id WHERE s.business_id = ?',
      [businessId],
    );
    return {
      'grossSales': grossSales,
      'refunds': refunds,
      'netSales': grossSales - refunds,
      'expenses': await sum('SELECT COALESCE(SUM(amount_minor), 0) AS value FROM expenses WHERE business_id = ?', [businessId]),
      'products': await count('products', 'business_id = ? AND active = 1', [businessId]),
      'salesCount': await count('sales', 'business_id = ?', [businessId]),
      'pendingEvents': await count('sync_outbox', "business_id = ? AND status = 'pending'", [businessId]),
    };
  }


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
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.update('workspace_modules', {
        'enabled': enabled ? 1 : 0,
        'enabled_at_utc': enabled ? now : null,
      }, where: 'business_id = ? AND module_id = ?', whereArgs: [businessId, moduleId]);
      final payload = jsonEncode({'moduleId': moduleId, 'enabled': enabled});
      await txn.insert('sync_outbox', {
        'event_id': const Uuid().v4(),
        'business_id': businessId,
        'aggregate_type': 'module',
        'aggregate_id': moduleId,
        'event_type': 'ModuleConfigurationChanged',
        'schema_version': 1,
        'payload_json': payload,
        'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending',
        'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': const Uuid().v4(),
        'business_id': businessId,
        'action': enabled ? 'module.enabled' : 'module.disabled',
        'entity_type': 'module',
        'entity_id': moduleId,
        'metadata_json': payload,
        'occurred_at_utc': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> listProducts(String businessId) =>
      database.query('products', where: 'business_id = ? AND active = 1',
          whereArgs: [businessId], orderBy: 'name COLLATE NOCASE');

  Future<void> createProduct({
    required String id, required String businessId, required String outletId,
    required String sku, required String name, required int priceMinor,
    required int openingStock, required String currencyCode, required String eventId, String unit = 'pcs',
  }) async {
    if (priceMinor < 0 || openingStock < 0 || sku.trim().isEmpty || name.trim().isEmpty) {
      throw ArgumentError('Product details, price, and opening stock are invalid.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.insert('products', {
        'id': id, 'business_id': businessId, 'outlet_id': outletId,
        'sku': sku.trim(), 'name': name.trim(), 'unit': unit,
        'price_minor': priceMinor, 'currency_code': currencyCode,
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
        'productId': id, 'outletId': outletId, 'sku': sku.trim(),
        'name': name.trim(), 'unit': unit, 'priceMinor': priceMinor,
        'costMinor': 0, 'currencyCode': currencyCode, 'trackInventory': true,
        'openingStock': openingStock,
      });
      await txn.insert('sync_outbox', {
        'event_id': eventId, 'business_id': businessId,
        'aggregate_type': 'product', 'aggregate_id': id,
        'event_type': 'ProductCreated', 'schema_version': 1,
        'payload_json': payload,
        'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '${id}_created', 'business_id': businessId, 'action': 'product.created',
        'entity_type': 'product', 'entity_id': id,
        'metadata_json': payload, 'occurred_at_utc': now,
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
        'shiftId': shiftId, 'amountMinor': total, 'currencyCode': currency, 'reason': reason.trim(),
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


  Future<void> completeCashSale({
    required String saleId,
    required String receiptNumber,
    required String paymentId,
    required String eventId,
    required String businessId,
    required String outletId,
    required String currencyCode,
    required List<Map<String, Object>> cartLines,
    required int cashReceivedMinor,
  }) async {
    if (cartLines.isEmpty) throw ArgumentError('Cart is empty.');
    final businessRows = await database.query('businesses', where: 'id = ?', whereArgs: [businessId], limit: 1);
    if (businessRows.isEmpty) throw StateError('Business workspace was not found.');
    final stockPolicy = businessRows.first['stock_policy'] as String;
    final now = DateTime.now().toUtc().toIso8601String();

    await database.transaction((txn) async {
      final activeShifts = await txn.query('shifts', where: 'business_id = ? AND outlet_id = ? AND status = ?', whereArgs: [businessId, outletId, 'open'], limit: 1);
      if (activeShifts.isEmpty) throw StateError('Buka shift kasir sebelum menyelesaikan transaksi.');
      final shiftId = activeShifts.first['id'] as String;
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

      if (cashReceivedMinor < subtotal) throw StateError('Uang diterima kurang dari total transaksi.');
      final change = cashReceivedMinor - subtotal;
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

      await txn.insert('cash_movements', {
        'id': '$saleId-cash', 'shift_id': shiftId, 'movement_type': 'cash_sale',
        'amount_minor': subtotal, 'reason': 'Penjualan $receiptNumber', 'created_at_utc': now,
      });
      await txn.insert('payments', {
        'id': paymentId, 'sale_id': saleId, 'method': 'cash',
        'amount_minor': subtotal, 'currency_code': currencyCode,
        'status': 'completed', 'created_at_utc': now,
      });

      final payload = jsonEncode({
        'saleId': saleId, 'receiptNumber': receiptNumber, 'businessId': businessId,
        'outletId': outletId, 'shiftId': shiftId, 'currency': currencyCode, 'subtotalMinor': subtotal,
        'cashReceivedMinor': cashReceivedMinor, 'changeMinor': change,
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
    if (path == null || key == null) throw StateError('Database is not initialized.');
    final checkpoint = await database.rawQuery('PRAGMA wal_checkpoint(FULL)');
    if (checkpoint.isNotEmpty && (checkpoint.first['busy'] as int? ?? 0) != 0) {
      throw StateError('Database backup is blocked because the WAL checkpoint is busy.');
    }
    await database.close();
    _database = null;
    try {
      final bytes = await File(path).readAsBytes();
      await initialize();
      return (databaseBytes: Uint8List.fromList(bytes), databaseKey: key);
    } catch (_) {
      await initialize();
      rethrow;
    }
  }

  Future<void> replaceFromBackup(Uint8List bytes, String newDatabaseKey) async {
    final path = _databasePath;
    if (path == null) throw StateError('Database is not initialized.');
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
          onConfigure: (db) async {
            await db.execute("PRAGMA key = '$escapedKey'");
            await db.execute('PRAGMA foreign_keys = ON');
          },
        ),
      );
      final integrity = await validationDb.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty || integrity.first.values.first != 'ok') {
        throw const FormatException('Backup database failed SQLite integrity validation.');
      }
      final foreignKeyErrors = await validationDb.rawQuery('PRAGMA foreign_key_check');
      if (foreignKeyErrors.isNotEmpty) {
        throw const FormatException('Backup database contains broken foreign-key references.');
      }
      await validationDb.rawQuery('SELECT COUNT(*) FROM businesses');
      final migrations = await validationDb.rawQuery('SELECT MAX(version) AS version FROM schema_migrations');
      final backupVersion = migrations.first['version'] as int?;
      if (backupVersion == null || backupVersion > _schemaVersion) {
        throw const FormatException('Backup schema version is unsupported.');
      }
    } finally {
      await validationDb?.close();
    }

    final oldKey = await _secureStorage.read(key: _keyName);
    final checkpoint = await _database?.rawQuery('PRAGMA wal_checkpoint(FULL)');
    if (checkpoint != null && checkpoint.isNotEmpty &&
        (checkpoint.first['busy'] as int? ?? 0) != 0) {
      throw StateError('Restore is blocked because the current database WAL checkpoint is busy.');
    }
    await _database?.close();
    _database = null;
    final target = File(path);
    if (await target.exists()) await target.copy(rollbackPath);
    for (final suffix in ['-wal', '-shm']) {
      final sidecar = File('$path$suffix');
      if (await sidecar.exists()) await sidecar.delete();
    }
    try {
      await tempFile.copy(path);
      await _secureStorage.write(key: _keyName, value: newDatabaseKey);
      _databaseKey = newDatabaseKey;
      await initialize();
      await database.rawQuery('SELECT COUNT(*) FROM businesses');
      final rollback = File(rollbackPath);
      if (await rollback.exists()) await rollback.delete();
    } catch (_) {
      await _database?.close();
      _database = null;
      final rollback = File(rollbackPath);
      if (await rollback.exists()) await rollback.copy(path);
      if (oldKey != null) await _secureStorage.write(key: _keyName, value: oldKey);
      _databaseKey = oldKey;
      await initialize();
      rethrow;
    } finally {
      if (await tempFile.exists()) await tempFile.delete();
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
        'shiftId': activeShift?['id'],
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
      final payload = jsonEncode({
        'shiftId': shiftId, 'outletId': outletId,
        'openingFloatMinor': openingFloatMinor, 'openedAtUtc': now,
      });
      await txn.insert('sync_outbox', {
        'event_id': const Uuid().v4(), 'business_id': businessId,
        'aggregate_type': 'cash_shift', 'aggregate_id': shiftId,
        'event_type': 'ShiftOpened', 'schema_version': 1,
        'payload_json': payload,
        'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$shiftId-audit-open', 'business_id': businessId,
        'action': 'shift.opened', 'entity_type': 'shift', 'entity_id': shiftId,
        'metadata_json': payload, 'occurred_at_utc': now,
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
      final payload = jsonEncode({
        'shiftId': shiftId,
        'expectedMinor': expected,
        'closingCountMinor': closingCountMinor,
        'varianceMinor': variance,
        'closedAtUtc': now,
      });
      await txn.insert('sync_outbox', {
        'event_id': const Uuid().v4(), 'business_id': businessId,
        'aggregate_type': 'cash_shift', 'aggregate_id': shiftId,
        'event_type': 'ShiftClosed', 'schema_version': 1,
        'payload_json': payload,
        'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$shiftId-audit-close', 'business_id': businessId,
        'action': 'shift.closed', 'entity_type': 'shift', 'entity_id': shiftId,
        'metadata_json': payload, 'occurred_at_utc': now,
      });
      return {'expected': expected, 'counted': closingCountMinor, 'variance': variance};
    });
  }

  Future<void> registerTrustedDevice({
    required String businessId,
    required String deviceId,
    required String deviceName,
    required String platform,
  }) async {
    final normalizedId = deviceId.trim().toLowerCase();
    if (normalizedId == _deviceId) {
      throw StateError('Perangkat yang sedang digunakan sudah terdaftar.');
    }
    if (!RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}
      throw ArgumentError('Masukkan device ID UUID milik perangkat lain yang sudah diverifikasi.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final business = await txn.query('businesses', columns: ['id'], where: 'id = ?', whereArgs: [businessId], limit: 1);
      if (business.isEmpty) throw StateError('Business workspace was not found.');
      await txn.insert('devices', {
        'id': '$businessId-$normalizedId',
        'business_id': businessId,
        'device_id': normalizedId,
        'device_name': deviceName.trim().isEmpty ? 'KaSheer device' : deviceName.trim(),
        'platform': platform.trim().isEmpty ? 'unknown' : platform.trim(),
        'status': 'active',
        'registered_at_utc': now,
        'last_seen_at_utc': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.insert('audit_logs', {
        'id': const Uuid().v4(),
        'business_id': businessId,
        'device_id': _deviceId,
        'action': 'device.trusted',
        'entity_type': 'device',
        'entity_id': normalizedId,
        'metadata_json': jsonEncode({'deviceName': deviceName.trim(), 'platform': platform.trim()}),
        'occurred_at_utc': now,
      });
    });
  }

  Future<void> revokeTrustedDevice({
    required String businessId,
    required String deviceId,
  }) async {
    if (deviceId == _deviceId) throw StateError('Perangkat yang sedang digunakan tidak dapat dicabut dari sini.');
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final result = await txn.update(
        'devices',
        {'status': 'revoked', 'last_seen_at_utc': now},
        where: 'business_id = ? AND device_id = ? AND status = ?',
        whereArgs: [businessId, deviceId, 'active'],
      );
      if (result == 0) throw StateError('Perangkat aktif tidak ditemukan.');
      await txn.insert('audit_logs', {
        'id': const Uuid().v4(),
        'business_id': businessId,
        'device_id': _deviceId,
        'action': 'device.revoked',
        'entity_type': 'device',
        'entity_id': deviceId,
        'metadata_json': '{}',
        'occurred_at_utc': now,
      });
    });
  }

  Future<String?> getSyncCursor(String businessId, String transportId) async {
    final rows = await database.query(
      'sync_cursors',
      columns: ['cursor'],
      where: 'business_id = ? AND transport_id = ?',
      whereArgs: [businessId, transportId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['cursor'] as String?;
  }

  Future<void> saveSyncCursor({
    required String businessId,
    required String transportId,
    required String? cursor,
  }) async {
    await database.insert(
      'sync_cursors',
      {
        'business_id': businessId,
        'transport_id': transportId,
        'cursor': cursor,
        'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Persist a pulled batch before advancing its cursor. Replayed event IDs are
  /// idempotent; conflicting origin sequence reuse is rejected by the unique
  /// index and must be investigated rather than silently overwritten.
  Future<int> storeIncomingSyncEvents(List<Map<String, Object?>> events) async {
    if (events.isEmpty) return 0;
    final now = DateTime.now().toUtc().toIso8601String();
    return database.transaction((txn) async {
      var inserted = 0;
      for (final event in events) {
        final eventId = event['eventId'];
        final businessId = event['businessId'];
        final aggregateType = event['aggregateType'];
        final aggregateId = event['aggregateId'];
        final eventType = event['eventType'];
        final schemaVersion = event['schemaVersion'];
        final originDeviceId = event['originDeviceId'];
        final originSequence = event['originSequence'];
        final payloadJson = event['payloadJson'];
        final payloadHash = event['payloadHash'];
        if (eventId is! String || eventId.isEmpty ||
            businessId is! String || businessId.isEmpty ||
            aggregateType is! String || aggregateType.isEmpty ||
            aggregateId is! String || aggregateId.isEmpty ||
            eventType is! String || eventType.isEmpty ||
            schemaVersion is! int || schemaVersion != 1 ||
            originDeviceId is! String || originDeviceId.isEmpty ||
            originSequence is! int || originSequence <= 0 ||
            payloadJson is! String || payloadHash is! String) {
          throw const FormatException('Incoming sync event has an invalid envelope.');
        }
        if (sha256.convert(utf8.encode(payloadJson)).toString() != payloadHash) {
          throw const FormatException('Incoming sync event payload hash is invalid.');
        }
        final business = await txn.query(
          'businesses', columns: ['id'], where: 'id = ?', whereArgs: [businessId], limit: 1,
        );
        if (business.isEmpty) {
          throw StateError('Incoming event belongs to an unknown business workspace.');
        }
        final pairedDevice = await txn.query(
          'devices',
          columns: ['device_id'],
          where: 'business_id = ? AND device_id = ? AND status = ?',
          whereArgs: [businessId, originDeviceId, 'active'],
          limit: 1,
        );
        if (pairedDevice.isEmpty) {
          throw StateError('Incoming event came from an unpaired or revoked device.');
        }
        final existing = await txn.query(
          'sync_inbox', columns: ['event_id'],
          where: 'event_id = ?', whereArgs: [eventId], limit: 1,
        );
        if (existing.isNotEmpty) continue;
        await txn.insert('sync_inbox', {
          'event_id': eventId,
          'business_id': businessId,
          'aggregate_type': aggregateType,
          'aggregate_id': aggregateId,
          'event_type': eventType,
          'schema_version': schemaVersion,
          'origin_device_id': originDeviceId,
          'origin_sequence': originSequence,
          'payload_json': payloadJson,
          'payload_hash': payloadHash,
          'created_at_utc': event['createdAtUtc'] as String?,
          'received_at_utc': now,
          'status': 'received',
        });
        inserted++;
      }
      return inserted;
    });
  }

  Future<List<Map<String, Object?>>> listIncomingSyncEvents({
    String? businessId,
    int limit = 100,
  }) async {
    return database.query(
      'sync_inbox',
      where: businessId == null ? 'status = ?' : 'business_id = ? AND status = ?',
      whereArgs: businessId == null ? ['received'] : [businessId, 'received'],
      orderBy: 'received_at_utc ASC',
      limit: limit,
    );
  }

  /// Applies supported incoming business events exactly once. Each event's
  /// business effects, audit record and inbox status are committed atomically.
  /// Unsupported or inconsistent events are preserved as open conflicts.
  Future<Map<String, int>> applyPendingSyncEvents({
    required String businessId,
    int limit = 100,
  }) async {
    final pending = await database.query(
      'sync_inbox',
      where: 'business_id = ? AND status = ?',
      whereArgs: [businessId, 'received'],
      orderBy: 'origin_device_id ASC, origin_sequence ASC',
      limit: limit,
    );
    var applied = 0;
    var conflicted = 0;

    for (final event in pending) {
      final eventId = event['event_id'] as String;
      final payloadJson = event['payload_json'] as String;
      final originDeviceId = event['origin_device_id'] as String;
      final eventType = event['event_type'] as String;
      final aggregateType = event['aggregate_type'] as String;
      final aggregateId = event['aggregate_id'] as String;
      final occurredAt = (event['created_at_utc'] as String?) ??
          (event['received_at_utc'] as String);
      try {
        final decoded = jsonDecode(payloadJson);
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('Event payload must be a JSON object.');
        }
        final payload = decoded;
        String stringValue(String key) {
          final value = payload[key];
          if (value is! String || value.isEmpty) {
            throw FormatException('Missing or invalid $key in $eventType.');
          }
          return value;
        }
        int intValue(String key) {
          final value = payload[key];
          if (value is! int) throw FormatException('Missing or invalid $key in $eventType.');
          return value;
        }

        await database.transaction((txn) async {
          final current = await txn.query(
            'sync_inbox',
            columns: ['status'],
            where: 'event_id = ?',
            whereArgs: [eventId],
            limit: 1,
          );
          if (current.isEmpty || current.first['status'] != 'received') return;

          switch (eventType) {
            case 'ProductCreated':
              final productId = stringValue('productId');
              final outletId = stringValue('outletId');
              final existing = await txn.query('products', where: 'id = ?', whereArgs: [productId], limit: 1);
              if (existing.isNotEmpty) throw StateError('Product ID already exists.');
              await txn.insert('products', {
                'id': productId,
                'business_id': businessId,
                'outlet_id': outletId,
                'sku': stringValue('sku'),
                'name': stringValue('name'),
                'unit': (payload['unit'] as String?) ?? 'pcs',
                'price_minor': intValue('priceMinor'),
                'cost_minor': (payload['costMinor'] as int?) ?? 0,
                'currency_code': stringValue('currencyCode'),
                'track_inventory': payload['trackInventory'] == false ? 0 : 1,
                'created_at_utc': occurredAt,
                'updated_at_utc': occurredAt,
              });
              final openingStock = (payload['openingStock'] as int?) ?? 0;
              if (openingStock < 0) throw StateError('Opening stock cannot be negative.');
              if (openingStock > 0) {
                await txn.insert('inventory_movements', {
                  'id': '$productId-opening',
                  'business_id': businessId,
                  'outlet_id': outletId,
                  'product_id': productId,
                  'movement_type': 'opening_balance',
                  'quantity_scaled': openingStock,
                  'quantity_scale': 1,
                  'reference_type': 'product',
                  'reference_id': productId,
                  'occurred_at_utc': occurredAt,
                });
              }
              break;

            case 'InventoryAdjusted':
              final productId = stringValue('productId');
              final outletId = stringValue('outletId');
              final movementId = stringValue('movementId');
              final product = await txn.query(
                'products',
                where: 'id = ? AND business_id = ?',
                whereArgs: [productId, businessId],
                limit: 1,
              );
              if (product.isEmpty) throw StateError('Inventory adjustment references an unknown product.');
              final delta = intValue('quantityDelta');
              if (delta == 0) throw StateError('Inventory adjustment cannot be zero.');
              final policyRows = await txn.query('businesses', columns: ['stock_policy'], where: 'id = ?', whereArgs: [businessId], limit: 1);
              if (policyRows.first['stock_policy'] == 'block_negative') {
                final balanceRows = await txn.rawQuery(
                  'SELECT COALESCE(SUM(quantity_scaled), 0) AS balance FROM inventory_movements WHERE product_id = ? AND outlet_id = ?',
                  [productId, outletId],
                );
                final balance = (balanceRows.first['balance'] as int?) ?? 0;
                if (balance + delta < 0) throw StateError('Remote inventory adjustment would make stock negative.');
              }
              await txn.insert('inventory_movements', {
                'id': movementId,
                'business_id': businessId,
                'outlet_id': outletId,
                'product_id': productId,
                'movement_type': 'adjustment',
                'quantity_scaled': delta,
                'quantity_scale': 1,
                'reference_type': 'remote_adjustment',
                'reference_id': eventId,
                'occurred_at_utc': occurredAt,
              });
              break;

            case 'CustomerCreated':
              await txn.insert('customers', {
                'id': stringValue('customerId'),
                'business_id': businessId,
                'name': stringValue('name'),
                'phone': payload['phone'],
                'email': payload['email'],
                'created_at_utc': occurredAt,
              });
              break;

            case 'SupplierCreated':
              await txn.insert('suppliers', {
                'id': stringValue('supplierId'),
                'business_id': businessId,
                'name': stringValue('name'),
                'phone': payload['phone'],
                'email': payload['email'],
                'created_at_utc': occurredAt,
              });
              break;

            case 'ShiftOpened':
              final shiftId = stringValue('shiftId');
              final outletId = stringValue('outletId');
              final opening = intValue('openingFloatMinor');
              if (opening < 0) throw StateError('Opening float cannot be negative.');
              await txn.insert('shifts', {
                'id': shiftId,
                'business_id': businessId,
                'outlet_id': outletId,
                'opening_float_minor': opening,
                'status': 'open',
                'opened_at_utc': (payload['openedAtUtc'] as String?) ?? occurredAt,
              });
              await txn.insert('cash_movements', {
                'id': '$shiftId-opening',
                'shift_id': shiftId,
                'movement_type': 'opening_float',
                'amount_minor': opening,
                'reason': 'Remote shift opening',
                'created_at_utc': occurredAt,
              });
              break;

            case 'ShiftClosed':
              final shiftId = stringValue('shiftId');
              final shifts = await txn.query(
                'shifts',
                where: 'id = ? AND business_id = ? AND status = ?',
                whereArgs: [shiftId, businessId, 'open'],
                limit: 1,
              );
              if (shifts.isEmpty) throw StateError('Shift close arrived without its opening event.');
              final counted = intValue('closingCountMinor');
              final expected = intValue('expectedMinor');
              final variance = intValue('varianceMinor');
              if (counted < 0 || counted - expected != variance) {
                throw StateError('Shift close reconciliation values are inconsistent.');
              }
              await txn.update('shifts', {
                'closing_count_minor': counted,
                'variance_minor': variance,
                'status': 'closed',
                'closed_at_utc': (payload['closedAtUtc'] as String?) ?? occurredAt,
              }, where: 'id = ?', whereArgs: [shiftId]);
              await txn.insert('cash_movements', {
                'id': '$shiftId-closing',
                'shift_id': shiftId,
                'movement_type': 'closing_count',
                'amount_minor': counted,
                'reason': 'Remote shift closing',
                'created_at_utc': occurredAt,
              });
              break;

            case 'CashMovementRecorded':
              final shiftId = stringValue('shiftId');
              final shift = await txn.query('shifts', where: 'id = ? AND business_id = ?', whereArgs: [shiftId, businessId], limit: 1);
              if (shift.isEmpty) throw StateError('Cash movement references an unknown shift.');
              await txn.insert('cash_movements', {
                'id': stringValue('movementId'),
                'shift_id': shiftId,
                'movement_type': stringValue('movementType'),
                'amount_minor': intValue('amountMinor'),
                'reason': stringValue('reason'),
                'created_at_utc': occurredAt,
              });
              break;

            case 'SaleCompleted':
              final saleId = stringValue('saleId');
              final outletId = stringValue('outletId');
              final shiftId = stringValue('shiftId');
              final currency = stringValue('currency');
              final subtotal = intValue('subtotalMinor');
              final shift = await txn.query('shifts', where: 'id = ? AND business_id = ?', whereArgs: [shiftId, businessId], limit: 1);
              if (shift.isEmpty) throw StateError('Sale arrived before its cash shift opening.');
              final lines = payload['lines'];
              if (lines is! List || lines.isEmpty) throw StateError('Sale has no line items.');
              await txn.insert('sales', {
                'id': saleId,
                'business_id': businessId,
                'outlet_id': outletId,
                'receipt_number': stringValue('receiptNumber'),
                'status': 'completed',
                'subtotal_minor': subtotal,
                'discount_minor': 0,
                'tax_minor': 0,
                'total_minor': subtotal,
                'currency_code': currency,
                'created_at_utc': occurredAt,
              });
              var lineIndex = 0;
              for (final rawLine in lines) {
                if (rawLine is! Map<String, dynamic>) throw StateError('Sale line is invalid.');
                lineIndex++;
                final productId = rawLine['productId'] as String?;
                final quantity = rawLine['quantity'] as int;
                final price = rawLine['price'] as int;
                final lineTotal = rawLine['lineTotal'] as int;
                final tracks = rawLine['tracksInventory'] == true;
                await txn.insert('sale_lines', {
                  'id': '$saleId-line-$lineIndex',
                  'sale_id': saleId,
                  'product_id': productId,
                  'description_snapshot': rawLine['name'] as String,
                  'quantity_scaled': quantity,
                  'quantity_scale': 1,
                  'unit_price_minor': price,
                  'line_total_minor': lineTotal,
                  'currency_code': currency,
                });
                if (tracks) {
                  if (productId == null) throw StateError('Tracked sale line has no product reference.');
                  final policyRows = await txn.query('businesses', columns: ['stock_policy'], where: 'id = ?', whereArgs: [businessId], limit: 1);
                  if (policyRows.first['stock_policy'] == 'block_negative') {
                    final balanceRows = await txn.rawQuery(
                      'SELECT COALESCE(SUM(quantity_scaled), 0) AS balance FROM inventory_movements WHERE product_id = ? AND outlet_id = ?',
                      [productId, outletId],
                    );
                    final balance = (balanceRows.first['balance'] as int?) ?? 0;
                    if (balance < quantity) throw StateError('Remote sale would make stock negative for product $productId.');
                  }
                  await txn.insert('inventory_movements', {
                    'id': '$saleId-stock-$lineIndex',
                    'business_id': businessId,
                    'outlet_id': outletId,
                    'product_id': productId,
                    'movement_type': 'sale',
                    'quantity_scaled': -quantity,
                    'quantity_scale': 1,
                    'reference_type': 'sale',
                    'reference_id': saleId,
                    'occurred_at_utc': occurredAt,
                  });
                }
              }
              await txn.insert('payments', {
                'id': '$saleId-payment-remote',
                'sale_id': saleId,
                'method': 'cash',
                'amount_minor': subtotal,
                'currency_code': currency,
                'status': 'completed',
                'created_at_utc': occurredAt,
              });
              await txn.insert('cash_movements', {
                'id': '$saleId-cash',
                'shift_id': shiftId,
                'movement_type': 'cash_sale',
                'amount_minor': subtotal,
                'reason': 'Remote sale $saleId',
                'created_at_utc': occurredAt,
              });
              break;

            case 'ExpenseRecorded':
              final expenseId = stringValue('expenseId');
              final outletId = stringValue('outletId');
              final amount = intValue('amountMinor');
              final paymentMethod = stringValue('paymentMethod');
              await txn.insert('expenses', {
                'id': expenseId,
                'business_id': businessId,
                'outlet_id': outletId,
                'category': stringValue('category'),
                'amount_minor': amount,
                'currency_code': stringValue('currencyCode'),
                'description': stringValue('description'),
                'occurred_at_utc': occurredAt,
              });
              if (paymentMethod == 'cash') {
                final shiftId = stringValue('shiftId');
                final shift = await txn.query('shifts', where: 'id = ? AND business_id = ?', whereArgs: [shiftId, businessId], limit: 1);
                if (shift.isEmpty) throw StateError('Cash expense arrived before its shift opening.');
                await txn.insert('cash_movements', {
                  'id': '$expenseId-cash',
                  'shift_id': shiftId,
                  'movement_type': 'cash_out',
                  'amount_minor': -amount,
                  'reason': 'Remote expense: ${stringValue('description')}',
                  'created_at_utc': occurredAt,
                });
              }
              break;

            case 'SaleRefunded':
              final refundId = stringValue('refundId');
              final saleId = stringValue('saleId');
              final sales = await txn.query('sales', where: 'id = ? AND business_id = ? AND status = ?', whereArgs: [saleId, businessId, 'completed'], limit: 1);
              if (sales.isEmpty) throw StateError('Refund arrived without its completed sale.');
              final amount = intValue('amountMinor');
              final method = stringValue('method');
              final refundLines = payload['lines'];
              if (refundLines is! List) throw StateError('Refund lines are invalid.');
              await txn.insert('refunds', {
                'id': refundId,
                'sale_id': saleId,
                'amount_minor': amount,
                'reason': stringValue('reason'),
                'status': 'completed',
                'created_at_utc': occurredAt,
              });
              var refundIndex = 0;
              for (final rawLine in refundLines) {
                if (rawLine is! Map<String, dynamic>) throw StateError('Refund line is invalid.');
                refundIndex++;
                final saleLineId = '$saleId-line-$refundIndex';
                final productId = rawLine['productId'] as String?;
                final quantity = rawLine['quantity'] as int;
                final lineAmount = rawLine['amountMinor'] as int;
                await txn.insert('refund_lines', {
                  'id': '$refundId-line-$refundIndex',
                  'refund_id': refundId,
                  'sale_line_id': saleLineId,
                  'product_id': productId,
                  'quantity_scaled': quantity,
                  'amount_minor': lineAmount,
                });
                if (payload['restockItems'] == true && productId != null) {
                  await txn.insert('inventory_movements', {
                    'id': '$refundId-stock-$refundIndex',
                    'business_id': businessId,
                    'outlet_id': (payload['outletId'] as String?) ?? (sales.first['outlet_id'] as String),
                    'product_id': productId,
                    'movement_type': 'customer_return',
                    'quantity_scaled': quantity,
                    'quantity_scale': 1,
                    'reference_type': 'refund',
                    'reference_id': refundId,
                    'occurred_at_utc': occurredAt,
                  });
                }
              }
              await txn.insert('refund_payments', {
                'id': '$refundId-payment',
                'refund_id': refundId,
                'method': method,
                'amount_minor': amount,
                'currency_code': stringValue('currencyCode'),
                'status': 'completed',
                'created_at_utc': occurredAt,
              });
              if (method == 'cash') {
                final shiftId = stringValue('shiftId');
                final shift = await txn.query('shifts', where: 'id = ? AND business_id = ?', whereArgs: [shiftId, businessId], limit: 1);
                if (shift.isEmpty) throw StateError('Cash refund arrived before its shift opening.');
                await txn.insert('cash_movements', {
                  'id': '$refundId-cash',
                  'shift_id': shiftId,
                  'movement_type': 'cash_out',
                  'amount_minor': -amount,
                  'reason': 'Remote refund $refundId',
                  'created_at_utc': occurredAt,
                });
              }
              await txn.update('sales', {'status': 'refunded'}, where: 'id = ?', whereArgs: [saleId]);
              break;

            default:
              throw StateError('Unsupported sync event type: $eventType');
          }

          await txn.insert('audit_logs', {
            'id': '$eventId-remote-audit',
            'business_id': businessId,
            'device_id': originDeviceId,
            'action': 'sync.event_applied',
            'entity_type': aggregateType,
            'entity_id': aggregateId,
            'metadata_json': payloadJson,
            'occurred_at_utc': occurredAt,
          });
          await txn.update('sync_inbox', {
            'status': 'applied',
            'applied_at_utc': DateTime.now().toUtc().toIso8601String(),
          }, where: 'event_id = ? AND status = ?', whereArgs: [eventId, 'received']);
        });
        applied++;
      } catch (error) {
        await database.transaction((txn) async {
          await txn.insert('sync_conflicts', {
            'id': const Uuid().v4(),
            'business_id': businessId,
            'event_id': eventId,
            'aggregate_type': aggregateType,
            'aggregate_id': aggregateId,
            'reason': error.toString(),
            'payload_json': payloadJson,
            'status': 'open',
            'created_at_utc': DateTime.now().toUtc().toIso8601String(),
          });
          await txn.update('sync_inbox', {'status': 'conflict'}, where: 'event_id = ? AND status = ?', whereArgs: [eventId, 'received']);
        });
        conflicted++;
      }
    }
    return {'applied': applied, 'conflict': conflicted};
  }

  Future<void> retrySyncConflict(String conflictId) async {
    await database.transaction((txn) async {
      final conflicts = await txn.query(
        'sync_conflicts',
        where: 'id = ? AND status = ?',
        whereArgs: [conflictId, 'open'],
        limit: 1,
      );
      if (conflicts.isEmpty) throw StateError('Conflict record was not found.');
      final eventId = conflicts.first['event_id'] as String;
      await txn.update(
        'sync_inbox',
        {'status': 'received'},
        where: 'event_id = ? AND status = ?',
        whereArgs: [eventId, 'conflict'],
      );
      await txn.delete('sync_conflicts', where: 'id = ?', whereArgs: [conflictId]);
    });
  }

  Future<List<Map<String, Object?>>> listSyncConflicts(String businessId) async {
    return database.query(
      'sync_conflicts',
      where: 'business_id = ? AND status = ?',
      whereArgs: [businessId, 'open'],
      orderBy: 'created_at_utc DESC',
      limit: 100,
    );
  }

  Future<Map<String, int>> getSyncInboxSummary(String businessId) async {
    final rows = await database.rawQuery(
      'SELECT status, COUNT(*) AS total FROM sync_inbox WHERE business_id = ? GROUP BY status',
      [businessId],
    );
    final summary = <String, int>{'received': 0, 'applied': 0, 'conflict': 0, 'quarantined': 0};
    for (final row in rows) {
      summary[row['status'] as String] = row['total'] as int;
    }
    return summary;
  }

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
      final rows = await database.rawQuery('SELECT COUNT(*) AS value FROM $table WHERE $where', args);
      return (rows.first['value'] as int?) ?? 0;
    }
    Future<int> sum(String sql, List<Object?> args) async {
      final rows = await database.rawQuery(sql, args);
      return (rows.first['value'] as int?) ?? 0;
    }
    final grossSales = await sum(
      'SELECT COALESCE(SUM(total_minor), 0) AS value FROM sales WHERE business_id = ?',
      [businessId],
    );
    final refunds = await sum(
      'SELECT COALESCE(SUM(r.amount_minor), 0) AS value FROM refunds r JOIN sales s ON s.id = r.sale_id WHERE s.business_id = ?',
      [businessId],
    );
    return {
      'grossSales': grossSales,
      'refunds': refunds,
      'netSales': grossSales - refunds,
      'expenses': await sum('SELECT COALESCE(SUM(amount_minor), 0) AS value FROM expenses WHERE business_id = ?', [businessId]),
      'products': await count('products', 'business_id = ? AND active = 1', [businessId]),
      'salesCount': await count('sales', 'business_id = ?', [businessId]),
      'pendingEvents': await count('sync_outbox', "business_id = ? AND status = 'pending'", [businessId]),
    };
  }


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
    required int openingStock, required String currencyCode, required String eventId, String unit = 'pcs',
  }) async {
    if (priceMinor < 0 || openingStock < 0 || sku.trim().isEmpty || name.trim().isEmpty) {
      throw ArgumentError('Product details, price, and opening stock are invalid.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.insert('products', {
        'id': id, 'business_id': businessId, 'outlet_id': outletId,
        'sku': sku.trim(), 'name': name.trim(), 'unit': unit,
        'price_minor': priceMinor, 'currency_code': currencyCode,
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
        'productId': id, 'outletId': outletId, 'sku': sku.trim(),
        'name': name.trim(), 'unit': unit, 'priceMinor': priceMinor,
        'costMinor': 0, 'currencyCode': currencyCode, 'trackInventory': true,
        'openingStock': openingStock,
      });
      await txn.insert('sync_outbox', {
        'event_id': eventId, 'business_id': businessId,
        'aggregate_type': 'product', 'aggregate_id': id,
        'event_type': 'ProductCreated', 'schema_version': 1,
        'payload_json': payload,
        'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '${id}_created', 'business_id': businessId, 'action': 'product.created',
        'entity_type': 'product', 'entity_id': id,
        'metadata_json': payload, 'occurred_at_utc': now,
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
        'shiftId': shiftId, 'amountMinor': total, 'currencyCode': currency, 'reason': reason.trim(),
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


  Future<void> completeCashSale({
    required String saleId,
    required String receiptNumber,
    required String paymentId,
    required String eventId,
    required String businessId,
    required String outletId,
    required String currencyCode,
    required List<Map<String, Object>> cartLines,
    required int cashReceivedMinor,
  }) async {
    if (cartLines.isEmpty) throw ArgumentError('Cart is empty.');
    final businessRows = await database.query('businesses', where: 'id = ?', whereArgs: [businessId], limit: 1);
    if (businessRows.isEmpty) throw StateError('Business workspace was not found.');
    final stockPolicy = businessRows.first['stock_policy'] as String;
    final now = DateTime.now().toUtc().toIso8601String();

    await database.transaction((txn) async {
      final activeShifts = await txn.query('shifts', where: 'business_id = ? AND outlet_id = ? AND status = ?', whereArgs: [businessId, outletId, 'open'], limit: 1);
      if (activeShifts.isEmpty) throw StateError('Buka shift kasir sebelum menyelesaikan transaksi.');
      final shiftId = activeShifts.first['id'] as String;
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

      if (cashReceivedMinor < subtotal) throw StateError('Uang diterima kurang dari total transaksi.');
      final change = cashReceivedMinor - subtotal;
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

      await txn.insert('cash_movements', {
        'id': '$saleId-cash', 'shift_id': shiftId, 'movement_type': 'cash_sale',
        'amount_minor': subtotal, 'reason': 'Penjualan $receiptNumber', 'created_at_utc': now,
      });
      await txn.insert('payments', {
        'id': paymentId, 'sale_id': saleId, 'method': 'cash',
        'amount_minor': subtotal, 'currency_code': currencyCode,
        'status': 'completed', 'created_at_utc': now,
      });

      final payload = jsonEncode({
        'saleId': saleId, 'receiptNumber': receiptNumber, 'businessId': businessId,
        'outletId': outletId, 'shiftId': shiftId, 'currency': currencyCode, 'subtotalMinor': subtotal,
        'cashReceivedMinor': cashReceivedMinor, 'changeMinor': change,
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
    if (path == null || key == null) throw StateError('Database is not initialized.');
    await database.rawQuery('PRAGMA wal_checkpoint(FULL)');
    await database.close();
    _database = null;
    try {
      final bytes = await File(path).readAsBytes();
      await initialize();
      return (databaseBytes: Uint8List.fromList(bytes), databaseKey: key);
    } catch (_) {
      await initialize();
      rethrow;
    }
  }

  Future<void> replaceFromBackup(Uint8List bytes, String newDatabaseKey) async {
    final path = _databasePath;
    if (path == null) throw StateError('Database is not initialized.');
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
          version: 1,
          onConfigure: (db) async {
            await db.execute("PRAGMA key = '$escapedKey'");
            await db.execute('PRAGMA foreign_keys = ON');
          },
        ),
      );
      await validationDb.rawQuery('SELECT COUNT(*) FROM businesses');
    } finally {
      await validationDb?.close();
    }

    final oldKey = await _secureStorage.read(key: _keyName);
    await _database?.rawQuery('PRAGMA wal_checkpoint(FULL)');
    await _database?.close();
    _database = null;
    final target = File(path);
    if (await target.exists()) await target.copy(rollbackPath);
    try {
      await tempFile.copy(path);
      await _secureStorage.write(key: _keyName, value: newDatabaseKey);
      _databaseKey = newDatabaseKey;
      await initialize();
      await database.rawQuery('SELECT COUNT(*) FROM businesses');
      final rollback = File(rollbackPath);
      if (await rollback.exists()) await rollback.delete();
    } catch (_) {
      await _database?.close();
      _database = null;
      final rollback = File(rollbackPath);
      if (await rollback.exists()) await rollback.copy(path);
      if (oldKey != null) await _secureStorage.write(key: _keyName, value: oldKey);
      _databaseKey = oldKey;
      await initialize();
      rethrow;
    } finally {
      if (await tempFile.exists()) await tempFile.delete();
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
        'shiftId': activeShift?['id'],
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
      final payload = jsonEncode({
        'shiftId': shiftId, 'outletId': outletId,
        'openingFloatMinor': openingFloatMinor, 'openedAtUtc': now,
      });
      await txn.insert('sync_outbox', {
        'event_id': const Uuid().v4(), 'business_id': businessId,
        'aggregate_type': 'cash_shift', 'aggregate_id': shiftId,
        'event_type': 'ShiftOpened', 'schema_version': 1,
        'payload_json': payload,
        'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$shiftId-audit-open', 'business_id': businessId,
        'action': 'shift.opened', 'entity_type': 'shift', 'entity_id': shiftId,
        'metadata_json': payload, 'occurred_at_utc': now,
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
      final payload = jsonEncode({
        'shiftId': shiftId,
        'expectedMinor': expected,
        'closingCountMinor': closingCountMinor,
        'varianceMinor': variance,
        'closedAtUtc': now,
      });
      await txn.insert('sync_outbox', {
        'event_id': const Uuid().v4(), 'business_id': businessId,
        'aggregate_type': 'cash_shift', 'aggregate_id': shiftId,
        'event_type': 'ShiftClosed', 'schema_version': 1,
        'payload_json': payload,
        'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$shiftId-audit-close', 'business_id': businessId,
        'action': 'shift.closed', 'entity_type': 'shift', 'entity_id': shiftId,
        'metadata_json': payload, 'occurred_at_utc': now,
      });
      return {'expected': expected, 'counted': closingCountMinor, 'variance': variance};
    });
  }

  Future<void> close() async {
    await _database?.close();
    _database = null;
  }
}
)
        .hasMatch(normalizedId)) {
      throw ArgumentError('Masukkan device ID UUID milik perangkat lain yang sudah diverifikasi.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final business = await txn.query('businesses', columns: ['id'], where: 'id = ?', whereArgs: [businessId], limit: 1);
      if (business.isEmpty) throw StateError('Business workspace was not found.');
      await txn.insert('devices', {
        'id': '$businessId-$normalizedId',
        'business_id': businessId,
        'device_id': normalizedId,
        'device_name': deviceName.trim().isEmpty ? 'KaSheer device' : deviceName.trim(),
        'platform': platform.trim().isEmpty ? 'unknown' : platform.trim(),
        'status': 'active',
        'registered_at_utc': now,
        'last_seen_at_utc': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.insert('audit_logs', {
        'id': const Uuid().v4(),
        'business_id': businessId,
        'device_id': _deviceId,
        'action': 'device.trusted',
        'entity_type': 'device',
        'entity_id': normalizedId,
        'metadata_json': jsonEncode({'deviceName': deviceName.trim(), 'platform': platform.trim()}),
        'occurred_at_utc': now,
      });
    });
  }

  Future<void> revokeTrustedDevice({
    required String businessId,
    required String deviceId,
  }) async {
    if (deviceId == _deviceId) throw StateError('Perangkat yang sedang digunakan tidak dapat dicabut dari sini.');
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final result = await txn.update(
        'devices',
        {'status': 'revoked', 'last_seen_at_utc': now},
        where: 'business_id = ? AND device_id = ? AND status = ?',
        whereArgs: [businessId, deviceId, 'active'],
      );
      if (result == 0) throw StateError('Perangkat aktif tidak ditemukan.');
      await txn.insert('audit_logs', {
        'id': const Uuid().v4(),
        'business_id': businessId,
        'device_id': _deviceId,
        'action': 'device.revoked',
        'entity_type': 'device',
        'entity_id': deviceId,
        'metadata_json': '{}',
        'occurred_at_utc': now,
      });
    });
  }

  Future<String?> getSyncCursor(String businessId, String transportId) async {
    final rows = await database.query(
      'sync_cursors',
      columns: ['cursor'],
      where: 'business_id = ? AND transport_id = ?',
      whereArgs: [businessId, transportId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['cursor'] as String?;
  }

  Future<void> saveSyncCursor({
    required String businessId,
    required String transportId,
    required String? cursor,
  }) async {
    await database.insert(
      'sync_cursors',
      {
        'business_id': businessId,
        'transport_id': transportId,
        'cursor': cursor,
        'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Persist a pulled batch before advancing its cursor. Replayed event IDs are
  /// idempotent; conflicting origin sequence reuse is rejected by the unique
  /// index and must be investigated rather than silently overwritten.
  Future<int> storeIncomingSyncEvents(List<Map<String, Object?>> events) async {
    if (events.isEmpty) return 0;
    final now = DateTime.now().toUtc().toIso8601String();
    return database.transaction((txn) async {
      var inserted = 0;
      for (final event in events) {
        final eventId = event['eventId'];
        final businessId = event['businessId'];
        final aggregateType = event['aggregateType'];
        final aggregateId = event['aggregateId'];
        final eventType = event['eventType'];
        final schemaVersion = event['schemaVersion'];
        final originDeviceId = event['originDeviceId'];
        final originSequence = event['originSequence'];
        final payloadJson = event['payloadJson'];
        final payloadHash = event['payloadHash'];
        if (eventId is! String || eventId.isEmpty ||
            businessId is! String || businessId.isEmpty ||
            aggregateType is! String || aggregateType.isEmpty ||
            aggregateId is! String || aggregateId.isEmpty ||
            eventType is! String || eventType.isEmpty ||
            schemaVersion is! int || schemaVersion != 1 ||
            originDeviceId is! String || originDeviceId.isEmpty ||
            originSequence is! int || originSequence <= 0 ||
            payloadJson is! String || payloadHash is! String) {
          throw const FormatException('Incoming sync event has an invalid envelope.');
        }
        if (sha256.convert(utf8.encode(payloadJson)).toString() != payloadHash) {
          throw const FormatException('Incoming sync event payload hash is invalid.');
        }
        final business = await txn.query(
          'businesses', columns: ['id'], where: 'id = ?', whereArgs: [businessId], limit: 1,
        );
        if (business.isEmpty) {
          throw StateError('Incoming event belongs to an unknown business workspace.');
        }
        final pairedDevice = await txn.query(
          'devices',
          columns: ['device_id'],
          where: 'business_id = ? AND device_id = ? AND status = ?',
          whereArgs: [businessId, originDeviceId, 'active'],
          limit: 1,
        );
        if (pairedDevice.isEmpty) {
          throw StateError('Incoming event came from an unpaired or revoked device.');
        }
        final existing = await txn.query(
          'sync_inbox', columns: ['event_id'],
          where: 'event_id = ?', whereArgs: [eventId], limit: 1,
        );
        if (existing.isNotEmpty) continue;
        await txn.insert('sync_inbox', {
          'event_id': eventId,
          'business_id': businessId,
          'aggregate_type': aggregateType,
          'aggregate_id': aggregateId,
          'event_type': eventType,
          'schema_version': schemaVersion,
          'origin_device_id': originDeviceId,
          'origin_sequence': originSequence,
          'payload_json': payloadJson,
          'payload_hash': payloadHash,
          'created_at_utc': event['createdAtUtc'] as String?,
          'received_at_utc': now,
          'status': 'received',
        });
        inserted++;
      }
      return inserted;
    });
  }

  Future<List<Map<String, Object?>>> listIncomingSyncEvents({
    String? businessId,
    int limit = 100,
  }) async {
    return database.query(
      'sync_inbox',
      where: businessId == null ? 'status = ?' : 'business_id = ? AND status = ?',
      whereArgs: businessId == null ? ['received'] : [businessId, 'received'],
      orderBy: 'received_at_utc ASC',
      limit: limit,
    );
  }

  /// Applies supported incoming business events exactly once. Each event's
  /// business effects, audit record and inbox status are committed atomically.
  /// Unsupported or inconsistent events are preserved as open conflicts.
  Future<Map<String, int>> applyPendingSyncEvents({
    required String businessId,
    int limit = 100,
  }) async {
    final pending = await database.query(
      'sync_inbox',
      where: 'business_id = ? AND status = ?',
      whereArgs: [businessId, 'received'],
      orderBy: 'origin_device_id ASC, origin_sequence ASC',
      limit: limit,
    );
    var applied = 0;
    var conflicted = 0;

    for (final event in pending) {
      final eventId = event['event_id'] as String;
      final payloadJson = event['payload_json'] as String;
      final originDeviceId = event['origin_device_id'] as String;
      final eventType = event['event_type'] as String;
      final aggregateType = event['aggregate_type'] as String;
      final aggregateId = event['aggregate_id'] as String;
      final occurredAt = (event['created_at_utc'] as String?) ??
          (event['received_at_utc'] as String);
      try {
        final decoded = jsonDecode(payloadJson);
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('Event payload must be a JSON object.');
        }
        final payload = decoded;
        String stringValue(String key) {
          final value = payload[key];
          if (value is! String || value.isEmpty) {
            throw FormatException('Missing or invalid $key in $eventType.');
          }
          return value;
        }
        int intValue(String key) {
          final value = payload[key];
          if (value is! int) throw FormatException('Missing or invalid $key in $eventType.');
          return value;
        }

        await database.transaction((txn) async {
          final current = await txn.query(
            'sync_inbox',
            columns: ['status'],
            where: 'event_id = ?',
            whereArgs: [eventId],
            limit: 1,
          );
          if (current.isEmpty || current.first['status'] != 'received') return;

          switch (eventType) {
            case 'ProductCreated':
              final productId = stringValue('productId');
              final outletId = stringValue('outletId');
              final existing = await txn.query('products', where: 'id = ?', whereArgs: [productId], limit: 1);
              if (existing.isNotEmpty) throw StateError('Product ID already exists.');
              await txn.insert('products', {
                'id': productId,
                'business_id': businessId,
                'outlet_id': outletId,
                'sku': stringValue('sku'),
                'name': stringValue('name'),
                'unit': (payload['unit'] as String?) ?? 'pcs',
                'price_minor': intValue('priceMinor'),
                'cost_minor': (payload['costMinor'] as int?) ?? 0,
                'currency_code': stringValue('currencyCode'),
                'track_inventory': payload['trackInventory'] == false ? 0 : 1,
                'created_at_utc': occurredAt,
                'updated_at_utc': occurredAt,
              });
              final openingStock = (payload['openingStock'] as int?) ?? 0;
              if (openingStock < 0) throw StateError('Opening stock cannot be negative.');
              if (openingStock > 0) {
                await txn.insert('inventory_movements', {
                  'id': '$productId-opening',
                  'business_id': businessId,
                  'outlet_id': outletId,
                  'product_id': productId,
                  'movement_type': 'opening_balance',
                  'quantity_scaled': openingStock,
                  'quantity_scale': 1,
                  'reference_type': 'product',
                  'reference_id': productId,
                  'occurred_at_utc': occurredAt,
                });
              }
              break;

            case 'InventoryAdjusted':
              final productId = stringValue('productId');
              final outletId = stringValue('outletId');
              final movementId = stringValue('movementId');
              final product = await txn.query(
                'products',
                where: 'id = ? AND business_id = ?',
                whereArgs: [productId, businessId],
                limit: 1,
              );
              if (product.isEmpty) throw StateError('Inventory adjustment references an unknown product.');
              final delta = intValue('quantityDelta');
              if (delta == 0) throw StateError('Inventory adjustment cannot be zero.');
              final policyRows = await txn.query('businesses', columns: ['stock_policy'], where: 'id = ?', whereArgs: [businessId], limit: 1);
              if (policyRows.first['stock_policy'] == 'block_negative') {
                final balanceRows = await txn.rawQuery(
                  'SELECT COALESCE(SUM(quantity_scaled), 0) AS balance FROM inventory_movements WHERE product_id = ? AND outlet_id = ?',
                  [productId, outletId],
                );
                final balance = (balanceRows.first['balance'] as int?) ?? 0;
                if (balance + delta < 0) throw StateError('Remote inventory adjustment would make stock negative.');
              }
              await txn.insert('inventory_movements', {
                'id': movementId,
                'business_id': businessId,
                'outlet_id': outletId,
                'product_id': productId,
                'movement_type': 'adjustment',
                'quantity_scaled': delta,
                'quantity_scale': 1,
                'reference_type': 'remote_adjustment',
                'reference_id': eventId,
                'occurred_at_utc': occurredAt,
              });
              break;

            case 'CustomerCreated':
              await txn.insert('customers', {
                'id': stringValue('customerId'),
                'business_id': businessId,
                'name': stringValue('name'),
                'phone': payload['phone'],
                'email': payload['email'],
                'created_at_utc': occurredAt,
              });
              break;

            case 'SupplierCreated':
              await txn.insert('suppliers', {
                'id': stringValue('supplierId'),
                'business_id': businessId,
                'name': stringValue('name'),
                'phone': payload['phone'],
                'email': payload['email'],
                'created_at_utc': occurredAt,
              });
              break;

            case 'ShiftOpened':
              final shiftId = stringValue('shiftId');
              final outletId = stringValue('outletId');
              final opening = intValue('openingFloatMinor');
              if (opening < 0) throw StateError('Opening float cannot be negative.');
              await txn.insert('shifts', {
                'id': shiftId,
                'business_id': businessId,
                'outlet_id': outletId,
                'opening_float_minor': opening,
                'status': 'open',
                'opened_at_utc': (payload['openedAtUtc'] as String?) ?? occurredAt,
              });
              await txn.insert('cash_movements', {
                'id': '$shiftId-opening',
                'shift_id': shiftId,
                'movement_type': 'opening_float',
                'amount_minor': opening,
                'reason': 'Remote shift opening',
                'created_at_utc': occurredAt,
              });
              break;

            case 'ShiftClosed':
              final shiftId = stringValue('shiftId');
              final shifts = await txn.query(
                'shifts',
                where: 'id = ? AND business_id = ? AND status = ?',
                whereArgs: [shiftId, businessId, 'open'],
                limit: 1,
              );
              if (shifts.isEmpty) throw StateError('Shift close arrived without its opening event.');
              final counted = intValue('closingCountMinor');
              final expected = intValue('expectedMinor');
              final variance = intValue('varianceMinor');
              if (counted < 0 || counted - expected != variance) {
                throw StateError('Shift close reconciliation values are inconsistent.');
              }
              await txn.update('shifts', {
                'closing_count_minor': counted,
                'variance_minor': variance,
                'status': 'closed',
                'closed_at_utc': (payload['closedAtUtc'] as String?) ?? occurredAt,
              }, where: 'id = ?', whereArgs: [shiftId]);
              await txn.insert('cash_movements', {
                'id': '$shiftId-closing',
                'shift_id': shiftId,
                'movement_type': 'closing_count',
                'amount_minor': counted,
                'reason': 'Remote shift closing',
                'created_at_utc': occurredAt,
              });
              break;

            case 'CashMovementRecorded':
              final shiftId = stringValue('shiftId');
              final shift = await txn.query('shifts', where: 'id = ? AND business_id = ?', whereArgs: [shiftId, businessId], limit: 1);
              if (shift.isEmpty) throw StateError('Cash movement references an unknown shift.');
              await txn.insert('cash_movements', {
                'id': stringValue('movementId'),
                'shift_id': shiftId,
                'movement_type': stringValue('movementType'),
                'amount_minor': intValue('amountMinor'),
                'reason': stringValue('reason'),
                'created_at_utc': occurredAt,
              });
              break;

            case 'SaleCompleted':
              final saleId = stringValue('saleId');
              final outletId = stringValue('outletId');
              final shiftId = stringValue('shiftId');
              final currency = stringValue('currency');
              final subtotal = intValue('subtotalMinor');
              final shift = await txn.query('shifts', where: 'id = ? AND business_id = ?', whereArgs: [shiftId, businessId], limit: 1);
              if (shift.isEmpty) throw StateError('Sale arrived before its cash shift opening.');
              final lines = payload['lines'];
              if (lines is! List || lines.isEmpty) throw StateError('Sale has no line items.');
              await txn.insert('sales', {
                'id': saleId,
                'business_id': businessId,
                'outlet_id': outletId,
                'receipt_number': stringValue('receiptNumber'),
                'status': 'completed',
                'subtotal_minor': subtotal,
                'discount_minor': 0,
                'tax_minor': 0,
                'total_minor': subtotal,
                'currency_code': currency,
                'created_at_utc': occurredAt,
              });
              var lineIndex = 0;
              for (final rawLine in lines) {
                if (rawLine is! Map<String, dynamic>) throw StateError('Sale line is invalid.');
                lineIndex++;
                final productId = rawLine['productId'] as String?;
                final quantity = rawLine['quantity'] as int;
                final price = rawLine['price'] as int;
                final lineTotal = rawLine['lineTotal'] as int;
                final tracks = rawLine['tracksInventory'] == true;
                await txn.insert('sale_lines', {
                  'id': '$saleId-line-$lineIndex',
                  'sale_id': saleId,
                  'product_id': productId,
                  'description_snapshot': rawLine['name'] as String,
                  'quantity_scaled': quantity,
                  'quantity_scale': 1,
                  'unit_price_minor': price,
                  'line_total_minor': lineTotal,
                  'currency_code': currency,
                });
                if (tracks) {
                  if (productId == null) throw StateError('Tracked sale line has no product reference.');
                  final policyRows = await txn.query('businesses', columns: ['stock_policy'], where: 'id = ?', whereArgs: [businessId], limit: 1);
                  if (policyRows.first['stock_policy'] == 'block_negative') {
                    final balanceRows = await txn.rawQuery(
                      'SELECT COALESCE(SUM(quantity_scaled), 0) AS balance FROM inventory_movements WHERE product_id = ? AND outlet_id = ?',
                      [productId, outletId],
                    );
                    final balance = (balanceRows.first['balance'] as int?) ?? 0;
                    if (balance < quantity) throw StateError('Remote sale would make stock negative for product $productId.');
                  }
                  await txn.insert('inventory_movements', {
                    'id': '$saleId-stock-$lineIndex',
                    'business_id': businessId,
                    'outlet_id': outletId,
                    'product_id': productId,
                    'movement_type': 'sale',
                    'quantity_scaled': -quantity,
                    'quantity_scale': 1,
                    'reference_type': 'sale',
                    'reference_id': saleId,
                    'occurred_at_utc': occurredAt,
                  });
                }
              }
              await txn.insert('payments', {
                'id': '$saleId-payment-remote',
                'sale_id': saleId,
                'method': 'cash',
                'amount_minor': subtotal,
                'currency_code': currency,
                'status': 'completed',
                'created_at_utc': occurredAt,
              });
              await txn.insert('cash_movements', {
                'id': '$saleId-cash',
                'shift_id': shiftId,
                'movement_type': 'cash_sale',
                'amount_minor': subtotal,
                'reason': 'Remote sale $saleId',
                'created_at_utc': occurredAt,
              });
              break;

            case 'ExpenseRecorded':
              final expenseId = stringValue('expenseId');
              final outletId = stringValue('outletId');
              final amount = intValue('amountMinor');
              final paymentMethod = stringValue('paymentMethod');
              await txn.insert('expenses', {
                'id': expenseId,
                'business_id': businessId,
                'outlet_id': outletId,
                'category': stringValue('category'),
                'amount_minor': amount,
                'currency_code': stringValue('currencyCode'),
                'description': stringValue('description'),
                'occurred_at_utc': occurredAt,
              });
              if (paymentMethod == 'cash') {
                final shiftId = stringValue('shiftId');
                final shift = await txn.query('shifts', where: 'id = ? AND business_id = ?', whereArgs: [shiftId, businessId], limit: 1);
                if (shift.isEmpty) throw StateError('Cash expense arrived before its shift opening.');
                await txn.insert('cash_movements', {
                  'id': '$expenseId-cash',
                  'shift_id': shiftId,
                  'movement_type': 'cash_out',
                  'amount_minor': -amount,
                  'reason': 'Remote expense: ${stringValue('description')}',
                  'created_at_utc': occurredAt,
                });
              }
              break;

            case 'SaleRefunded':
              final refundId = stringValue('refundId');
              final saleId = stringValue('saleId');
              final sales = await txn.query('sales', where: 'id = ? AND business_id = ? AND status = ?', whereArgs: [saleId, businessId, 'completed'], limit: 1);
              if (sales.isEmpty) throw StateError('Refund arrived without its completed sale.');
              final amount = intValue('amountMinor');
              final method = stringValue('method');
              final refundLines = payload['lines'];
              if (refundLines is! List) throw StateError('Refund lines are invalid.');
              await txn.insert('refunds', {
                'id': refundId,
                'sale_id': saleId,
                'amount_minor': amount,
                'reason': stringValue('reason'),
                'status': 'completed',
                'created_at_utc': occurredAt,
              });
              var refundIndex = 0;
              for (final rawLine in refundLines) {
                if (rawLine is! Map<String, dynamic>) throw StateError('Refund line is invalid.');
                refundIndex++;
                final saleLineId = '$saleId-line-$refundIndex';
                final productId = rawLine['productId'] as String?;
                final quantity = rawLine['quantity'] as int;
                final lineAmount = rawLine['amountMinor'] as int;
                await txn.insert('refund_lines', {
                  'id': '$refundId-line-$refundIndex',
                  'refund_id': refundId,
                  'sale_line_id': saleLineId,
                  'product_id': productId,
                  'quantity_scaled': quantity,
                  'amount_minor': lineAmount,
                });
                if (payload['restockItems'] == true && productId != null) {
                  await txn.insert('inventory_movements', {
                    'id': '$refundId-stock-$refundIndex',
                    'business_id': businessId,
                    'outlet_id': (payload['outletId'] as String?) ?? (sales.first['outlet_id'] as String),
                    'product_id': productId,
                    'movement_type': 'customer_return',
                    'quantity_scaled': quantity,
                    'quantity_scale': 1,
                    'reference_type': 'refund',
                    'reference_id': refundId,
                    'occurred_at_utc': occurredAt,
                  });
                }
              }
              await txn.insert('refund_payments', {
                'id': '$refundId-payment',
                'refund_id': refundId,
                'method': method,
                'amount_minor': amount,
                'currency_code': stringValue('currencyCode'),
                'status': 'completed',
                'created_at_utc': occurredAt,
              });
              if (method == 'cash') {
                final shiftId = stringValue('shiftId');
                final shift = await txn.query('shifts', where: 'id = ? AND business_id = ?', whereArgs: [shiftId, businessId], limit: 1);
                if (shift.isEmpty) throw StateError('Cash refund arrived before its shift opening.');
                await txn.insert('cash_movements', {
                  'id': '$refundId-cash',
                  'shift_id': shiftId,
                  'movement_type': 'cash_out',
                  'amount_minor': -amount,
                  'reason': 'Remote refund $refundId',
                  'created_at_utc': occurredAt,
                });
              }
              await txn.update('sales', {'status': 'refunded'}, where: 'id = ?', whereArgs: [saleId]);
              break;

            default:
              throw StateError('Unsupported sync event type: $eventType');
          }

          await txn.insert('audit_logs', {
            'id': '$eventId-remote-audit',
            'business_id': businessId,
            'device_id': originDeviceId,
            'action': 'sync.event_applied',
            'entity_type': aggregateType,
            'entity_id': aggregateId,
            'metadata_json': payloadJson,
            'occurred_at_utc': occurredAt,
          });
          await txn.update('sync_inbox', {
            'status': 'applied',
            'applied_at_utc': DateTime.now().toUtc().toIso8601String(),
          }, where: 'event_id = ? AND status = ?', whereArgs: [eventId, 'received']);
        });
        applied++;
      } catch (error) {
        await database.transaction((txn) async {
          await txn.insert('sync_conflicts', {
            'id': const Uuid().v4(),
            'business_id': businessId,
            'event_id': eventId,
            'aggregate_type': aggregateType,
            'aggregate_id': aggregateId,
            'reason': error.toString(),
            'payload_json': payloadJson,
            'status': 'open',
            'created_at_utc': DateTime.now().toUtc().toIso8601String(),
          });
          await txn.update('sync_inbox', {'status': 'conflict'}, where: 'event_id = ? AND status = ?', whereArgs: [eventId, 'received']);
        });
        conflicted++;
      }
    }
    return {'applied': applied, 'conflict': conflicted};
  }

  Future<void> retrySyncConflict(String conflictId) async {
    await database.transaction((txn) async {
      final conflicts = await txn.query(
        'sync_conflicts',
        where: 'id = ? AND status = ?',
        whereArgs: [conflictId, 'open'],
        limit: 1,
      );
      if (conflicts.isEmpty) throw StateError('Conflict record was not found.');
      final eventId = conflicts.first['event_id'] as String;
      await txn.update(
        'sync_inbox',
        {'status': 'received'},
        where: 'event_id = ? AND status = ?',
        whereArgs: [eventId, 'conflict'],
      );
      await txn.delete('sync_conflicts', where: 'id = ?', whereArgs: [conflictId]);
    });
  }

  Future<List<Map<String, Object?>>> listSyncConflicts(String businessId) async {
    return database.query(
      'sync_conflicts',
      where: 'business_id = ? AND status = ?',
      whereArgs: [businessId, 'open'],
      orderBy: 'created_at_utc DESC',
      limit: 100,
    );
  }

  Future<Map<String, int>> getSyncInboxSummary(String businessId) async {
    final rows = await database.rawQuery(
      'SELECT status, COUNT(*) AS total FROM sync_inbox WHERE business_id = ? GROUP BY status',
      [businessId],
    );
    final summary = <String, int>{'received': 0, 'applied': 0, 'conflict': 0, 'quarantined': 0};
    for (final row in rows) {
      summary[row['status'] as String] = row['total'] as int;
    }
    return summary;
  }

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
      final rows = await database.rawQuery('SELECT COUNT(*) AS value FROM $table WHERE $where', args);
      return (rows.first['value'] as int?) ?? 0;
    }
    Future<int> sum(String sql, List<Object?> args) async {
      final rows = await database.rawQuery(sql, args);
      return (rows.first['value'] as int?) ?? 0;
    }
    final grossSales = await sum(
      'SELECT COALESCE(SUM(total_minor), 0) AS value FROM sales WHERE business_id = ?',
      [businessId],
    );
    final refunds = await sum(
      'SELECT COALESCE(SUM(r.amount_minor), 0) AS value FROM refunds r JOIN sales s ON s.id = r.sale_id WHERE s.business_id = ?',
      [businessId],
    );
    return {
      'grossSales': grossSales,
      'refunds': refunds,
      'netSales': grossSales - refunds,
      'expenses': await sum('SELECT COALESCE(SUM(amount_minor), 0) AS value FROM expenses WHERE business_id = ?', [businessId]),
      'products': await count('products', 'business_id = ? AND active = 1', [businessId]),
      'salesCount': await count('sales', 'business_id = ?', [businessId]),
      'pendingEvents': await count('sync_outbox', "business_id = ? AND status = 'pending'", [businessId]),
    };
  }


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
    required int openingStock, required String currencyCode, required String eventId, String unit = 'pcs',
  }) async {
    if (priceMinor < 0 || openingStock < 0 || sku.trim().isEmpty || name.trim().isEmpty) {
      throw ArgumentError('Product details, price, and opening stock are invalid.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.insert('products', {
        'id': id, 'business_id': businessId, 'outlet_id': outletId,
        'sku': sku.trim(), 'name': name.trim(), 'unit': unit,
        'price_minor': priceMinor, 'currency_code': currencyCode,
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
        'productId': id, 'outletId': outletId, 'sku': sku.trim(),
        'name': name.trim(), 'unit': unit, 'priceMinor': priceMinor,
        'costMinor': 0, 'currencyCode': currencyCode, 'trackInventory': true,
        'openingStock': openingStock,
      });
      await txn.insert('sync_outbox', {
        'event_id': eventId, 'business_id': businessId,
        'aggregate_type': 'product', 'aggregate_id': id,
        'event_type': 'ProductCreated', 'schema_version': 1,
        'payload_json': payload,
        'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '${id}_created', 'business_id': businessId, 'action': 'product.created',
        'entity_type': 'product', 'entity_id': id,
        'metadata_json': payload, 'occurred_at_utc': now,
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
        'shiftId': shiftId, 'amountMinor': total, 'currencyCode': currency, 'reason': reason.trim(),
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


  Future<void> completeCashSale({
    required String saleId,
    required String receiptNumber,
    required String paymentId,
    required String eventId,
    required String businessId,
    required String outletId,
    required String currencyCode,
    required List<Map<String, Object>> cartLines,
    required int cashReceivedMinor,
  }) async {
    if (cartLines.isEmpty) throw ArgumentError('Cart is empty.');
    final businessRows = await database.query('businesses', where: 'id = ?', whereArgs: [businessId], limit: 1);
    if (businessRows.isEmpty) throw StateError('Business workspace was not found.');
    final stockPolicy = businessRows.first['stock_policy'] as String;
    final now = DateTime.now().toUtc().toIso8601String();

    await database.transaction((txn) async {
      final activeShifts = await txn.query('shifts', where: 'business_id = ? AND outlet_id = ? AND status = ?', whereArgs: [businessId, outletId, 'open'], limit: 1);
      if (activeShifts.isEmpty) throw StateError('Buka shift kasir sebelum menyelesaikan transaksi.');
      final shiftId = activeShifts.first['id'] as String;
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

      if (cashReceivedMinor < subtotal) throw StateError('Uang diterima kurang dari total transaksi.');
      final change = cashReceivedMinor - subtotal;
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

      await txn.insert('cash_movements', {
        'id': '$saleId-cash', 'shift_id': shiftId, 'movement_type': 'cash_sale',
        'amount_minor': subtotal, 'reason': 'Penjualan $receiptNumber', 'created_at_utc': now,
      });
      await txn.insert('payments', {
        'id': paymentId, 'sale_id': saleId, 'method': 'cash',
        'amount_minor': subtotal, 'currency_code': currencyCode,
        'status': 'completed', 'created_at_utc': now,
      });

      final payload = jsonEncode({
        'saleId': saleId, 'receiptNumber': receiptNumber, 'businessId': businessId,
        'outletId': outletId, 'shiftId': shiftId, 'currency': currencyCode, 'subtotalMinor': subtotal,
        'cashReceivedMinor': cashReceivedMinor, 'changeMinor': change,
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
    if (path == null || key == null) throw StateError('Database is not initialized.');
    await database.rawQuery('PRAGMA wal_checkpoint(FULL)');
    await database.close();
    _database = null;
    try {
      final bytes = await File(path).readAsBytes();
      await initialize();
      return (databaseBytes: Uint8List.fromList(bytes), databaseKey: key);
    } catch (_) {
      await initialize();
      rethrow;
    }
  }

  Future<void> replaceFromBackup(Uint8List bytes, String newDatabaseKey) async {
    final path = _databasePath;
    if (path == null) throw StateError('Database is not initialized.');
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
          version: 1,
          onConfigure: (db) async {
            await db.execute("PRAGMA key = '$escapedKey'");
            await db.execute('PRAGMA foreign_keys = ON');
          },
        ),
      );
      await validationDb.rawQuery('SELECT COUNT(*) FROM businesses');
    } finally {
      await validationDb?.close();
    }

    final oldKey = await _secureStorage.read(key: _keyName);
    await _database?.rawQuery('PRAGMA wal_checkpoint(FULL)');
    await _database?.close();
    _database = null;
    final target = File(path);
    if (await target.exists()) await target.copy(rollbackPath);
    try {
      await tempFile.copy(path);
      await _secureStorage.write(key: _keyName, value: newDatabaseKey);
      _databaseKey = newDatabaseKey;
      await initialize();
      await database.rawQuery('SELECT COUNT(*) FROM businesses');
      final rollback = File(rollbackPath);
      if (await rollback.exists()) await rollback.delete();
    } catch (_) {
      await _database?.close();
      _database = null;
      final rollback = File(rollbackPath);
      if (await rollback.exists()) await rollback.copy(path);
      if (oldKey != null) await _secureStorage.write(key: _keyName, value: oldKey);
      _databaseKey = oldKey;
      await initialize();
      rethrow;
    } finally {
      if (await tempFile.exists()) await tempFile.delete();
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
        'shiftId': activeShift?['id'],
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
      final payload = jsonEncode({
        'shiftId': shiftId, 'outletId': outletId,
        'openingFloatMinor': openingFloatMinor, 'openedAtUtc': now,
      });
      await txn.insert('sync_outbox', {
        'event_id': const Uuid().v4(), 'business_id': businessId,
        'aggregate_type': 'cash_shift', 'aggregate_id': shiftId,
        'event_type': 'ShiftOpened', 'schema_version': 1,
        'payload_json': payload,
        'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$shiftId-audit-open', 'business_id': businessId,
        'action': 'shift.opened', 'entity_type': 'shift', 'entity_id': shiftId,
        'metadata_json': payload, 'occurred_at_utc': now,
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
      final payload = jsonEncode({
        'shiftId': shiftId,
        'expectedMinor': expected,
        'closingCountMinor': closingCountMinor,
        'varianceMinor': variance,
        'closedAtUtc': now,
      });
      await txn.insert('sync_outbox', {
        'event_id': const Uuid().v4(), 'business_id': businessId,
        'aggregate_type': 'cash_shift', 'aggregate_id': shiftId,
        'event_type': 'ShiftClosed', 'schema_version': 1,
        'payload_json': payload,
        'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
        'status': 'pending', 'created_at_utc': now,
      });
      await txn.insert('audit_logs', {
        'id': '$shiftId-audit-close', 'business_id': businessId,
        'action': 'shift.closed', 'entity_type': 'shift', 'entity_id': shiftId,
        'metadata_json': payload, 'occurred_at_utc': now,
      });
      return {'expected': expected, 'counted': closingCountMinor, 'variance': variance};
    });
  }

  Future<void> close() async {
    await _database?.close();
    _database = null;
  }
}
