import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasheer/data/local_database.dart';
import 'package:kasheer/sync/sync_coordinator.dart';

class _FakeDatabase extends LocalDatabase {
  _FakeDatabase(this.rows);

  final List<Map<String, Object?>> rows;
  final Set<String> acknowledged = {};
  final Map<String, String> quarantined = {};
  final Set<String> retried = {};
  String? storedCursor;
  int storedIncoming = 0;

  @override
  Future<String?> getSyncCursor(String businessId, String transportId) async => storedCursor;

  @override
  Future<int> storeIncomingSyncEvents(List<Map<String, Object?>> events) async {
    storedIncoming += events.length;
    return events.length;
  }

  @override
  Future<void> saveSyncCursor({
    required String businessId,
    required String transportId,
    required String? cursor,
  }) async {
    storedCursor = cursor;
  }

  @override
  Future<Map<String, int>> applyPendingSyncEvents({required String businessId, int limit = 100}) async =>
      {'applied': 0, 'conflict': 0};

  @override
  Future<Map<String, int>> getSyncInboxSummary(String businessId) async =>
      {'received': storedIncoming, 'applied': 0, 'conflict': 0, 'quarantined': 0};

  @override
  Future<List<Map<String, Object?>>> pendingOutboxEvents({int limit = 50}) async => rows;

  @override
  Future<void> markOutboxSending(List<String> eventIds) async {}

  @override
  Future<void> markOutboxAcknowledged(List<String> eventIds) async {
    acknowledged.addAll(eventIds);
  }

  @override
  Future<void> markOutboxRetry(String eventId, String error, Duration delay) async {
    retried.add(eventId);
  }

  @override
  Future<void> markOutboxQuarantined(String eventId, String error) async {
    quarantined[eventId] = error;
  }
}

class _FakeTransport implements SyncTransport {
  _FakeTransport({this.pullResult = const SyncPullResult()});
  final SyncPullResult pullResult;

  @override
  String get transportId => 'test';

  @override
  Future<SyncPushResult> push(List<SyncEnvelope> events) async =>
      SyncPushResult(acknowledgedEventIds: events.map((event) => event.eventId).toList());

  @override
  Future<SyncPullResult> pull({required String businessId, String? cursor}) async => pullResult;
}

Map<String, Object?> _event(String id, String payload) => {
  'event_id': id,
  'business_id': 'business-1',
  'aggregate_type': 'sale',
  'aggregate_id': 'sale-1',
  'event_type': 'SaleCompleted',
  'schema_version': 1,
  'origin_device_id': 'device-1',
  'origin_sequence': 1,
  'aggregate_version': 1,
  'payload_json': payload,
  'payload_hash': sha256.convert(utf8.encode(payload)).toString(),
  'created_at_utc': DateTime.utc(2026).toIso8601String(),
  'attempt_count': 0,
};

void main() {
  test('valid events are acknowledged by the configured transport', () async {
    final database = _FakeDatabase([_event('event-1', '{"total":100}')]);
    final coordinator = SyncCoordinator(database: database, transport: _FakeTransport());

    final result = await coordinator.synchronizeOutbox();

    expect(result.acknowledged, 1);
    expect(database.acknowledged, contains('event-1'));
  });


  test('stores incoming events before advancing the pull cursor', () async {
    const payload = {'customerId': 'customer-1', 'name': 'Test'};
    final payloadJson = jsonEncode(payload);
    final envelope = SyncEnvelope(
      eventId: 'incoming-1',
      businessId: 'business-1',
      aggregateType: 'customer',
      aggregateId: 'customer-1',
      eventType: 'CustomerCreated',
      schemaVersion: 1,
      originDeviceId: 'paired-device',
      originSequence: 7,
      aggregateVersion: 1,
      payload: payload,
      payloadJson: payloadJson,
      payloadHash: sha256.convert(utf8.encode(payloadJson)).toString(),
      createdAtUtc: DateTime.utc(2026).toIso8601String(),
    );
    final database = _FakeDatabase([]);
    final transport = _FakeTransport(
      pullResult: SyncPullResult(events: [envelope], nextCursor: 'cursor-8'),
    );
    final coordinator = SyncCoordinator(database: database, transport: transport);

    final result = await coordinator.synchronizeBusiness(businessId: 'business-1');

    expect(result.received, 1);
    expect(result.pendingIncoming, 1);
    expect(database.storedIncoming, 1);
    expect(database.storedCursor, 'cursor-8');
  });

  test('events with invalid payload hashes are quarantined', () async {
    final row = _event('event-2', '{"total":100}')..['payload_hash'] = 'invalid';
    final database = _FakeDatabase([row]);
    final coordinator = SyncCoordinator(database: database, transport: _FakeTransport());

    final result = await coordinator.synchronizeOutbox();

    expect(result.quarantined, 1);
    expect(database.quarantined, contains('event-2'));
    expect(database.acknowledged, isEmpty);
  });
}
