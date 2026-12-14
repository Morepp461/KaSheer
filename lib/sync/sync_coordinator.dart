import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../data/local_database.dart';

class SyncEnvelope {
  const SyncEnvelope({
    required this.eventId,
    required this.businessId,
    required this.aggregateType,
    required this.aggregateId,
    required this.eventType,
    required this.schemaVersion,
    required this.originDeviceId,
    required this.originSequence,
    required this.aggregateVersion,
    required this.payload,
    required this.payloadJson,
    required this.payloadHash,
    required this.createdAtUtc,
  });

  final String eventId;
  final String businessId;
  final String aggregateType;
  final String aggregateId;
  final String eventType;
  final int schemaVersion;
  final String originDeviceId;
  final int originSequence;
  final int aggregateVersion;
  final Map<String, dynamic> payload;
  final String payloadJson;
  final String payloadHash;
  final String createdAtUtc;

  Map<String, Object?> toStorageMap() => {
        'eventId': eventId,
        'businessId': businessId,
        'aggregateType': aggregateType,
        'aggregateId': aggregateId,
        'eventType': eventType,
        'schemaVersion': schemaVersion,
        'originDeviceId': originDeviceId,
        'originSequence': originSequence,
        'aggregateVersion': aggregateVersion,
        'payload': payload,
        'payloadJson': payloadJson,
        'payloadHash': payloadHash,
        'createdAtUtc': createdAtUtc,
      };

  factory SyncEnvelope.fromRow(Map<String, Object?> row) {
    final payloadJson = row['payload_json'] as String;
    return SyncEnvelope(
      eventId: row['event_id'] as String,
      businessId: row['business_id'] as String,
      aggregateType: row['aggregate_type'] as String,
      aggregateId: row['aggregate_id'] as String,
      eventType: row['event_type'] as String,
      schemaVersion: row['schema_version'] as int,
      originDeviceId: row['origin_device_id'] as String,
      originSequence: row['origin_sequence'] as int,
      aggregateVersion: row['aggregate_version'] as int,
      payload: jsonDecode(payloadJson) as Map<String, dynamic>,
      payloadJson: payloadJson,
      payloadHash: row['payload_hash'] as String,
      createdAtUtc: row['created_at_utc'] as String,
    );
  }
}

class SyncPushResult {
  const SyncPushResult({this.acknowledgedEventIds = const [], this.rejectedEvents = const {}});
  final List<String> acknowledgedEventIds;
  final Map<String, String> rejectedEvents;
}

class SyncPullResult {
  const SyncPullResult({this.events = const [], this.nextCursor});
  final List<SyncEnvelope> events;
  final String? nextCursor;
}

abstract interface class SyncTransport {
  String get transportId;
  Future<SyncPushResult> push(List<SyncEnvelope> events);
  Future<SyncPullResult> pull({required String businessId, String? cursor});
}

class SyncRunSummary {
  const SyncRunSummary({
    required this.sent,
    required this.acknowledged,
    required this.quarantined,
    required this.retrying,
    this.error,
    this.received = 0,
    this.pendingIncoming = 0,
    this.appliedIncoming = 0,
    this.conflicts = 0,
  });

  final int sent;
  final int acknowledged;
  final int quarantined;
  final int retrying;
  final String? error;
  final int received;
  final int pendingIncoming;
  final int appliedIncoming;
  final int conflicts;
}

class SyncCoordinator {
  SyncCoordinator({required LocalDatabase database, required SyncTransport transport})
      : _database = database,
        _transport = transport;

  final LocalDatabase _database;
  final SyncTransport _transport;

  Future<SyncRunSummary> synchronizeOutbox({int batchSize = 50}) async {
    final rows = await _database.pendingOutboxEvents(limit: batchSize);
    if (rows.isEmpty) {
      return const SyncRunSummary(sent: 0, acknowledged: 0, quarantined: 0, retrying: 0);
    }

    final allEnvelopes = rows.map(SyncEnvelope.fromRow).toList(growable: false);
    final validEnvelopes = <SyncEnvelope>[];
    for (final event in allEnvelopes) {
      final actualHash = sha256.convert(utf8.encode(event.payloadJson)).toString();
      if (actualHash != event.payloadHash) {
        await _database.markOutboxQuarantined(event.eventId, 'Payload hash verification failed.');
      } else {
        validEnvelopes.add(event);
      }
    }
    if (validEnvelopes.isEmpty) {
      return SyncRunSummary(sent: 0, acknowledged: 0, quarantined: allEnvelopes.length, retrying: 0);
    }
    final envelopes = validEnvelopes;
    final ids = envelopes.map((event) => event.eventId).toList(growable: false);
    await _database.markOutboxSending(ids);

    try {
      final result = await _transport.push(envelopes);
      final batchIds = ids.toSet();
      final acknowledged = result.acknowledgedEventIds.where(batchIds.contains).toSet();
      final rejected = Map<String, String>.fromEntries(
        result.rejectedEvents.entries.where((entry) => batchIds.contains(entry.key)),
      );
      await _database.markOutboxAcknowledged(acknowledged.toList());

      var retrying = 0;
      for (final event in envelopes) {
        if (acknowledged.contains(event.eventId)) continue;
        final rejection = rejected[event.eventId];
        if (rejection != null) {
          await _database.markOutboxQuarantined(event.eventId, rejection);
        } else {
          final row = rows.firstWhere((item) => item['event_id'] == event.eventId);
          final attempts = (row['attempt_count'] as int?) ?? 0;
          await _database.markOutboxRetry(
            event.eventId,
            'Transport did not acknowledge the event.',
            _retryDelay(attempts),
          );
          retrying++;
        }
      }

      return SyncRunSummary(
        sent: envelopes.length,
        acknowledged: acknowledged.length,
        quarantined: rejected.length,
        retrying: retrying,
      );
    } catch (error) {
      for (final event in envelopes) {
        final attempts = (rows.firstWhere((row) => row['event_id'] == event.eventId)['attempt_count'] as int?) ?? 0;
        await _database.markOutboxRetry(
          event.eventId,
          error.toString(),
          _retryDelay(attempts),
        );
      }
      return SyncRunSummary(
        sent: envelopes.length,
        acknowledged: 0,
        quarantined: 0,
        retrying: envelopes.length,
        error: error.toString(),
      );
    }
  }

  /// Runs one bidirectional sync cycle for a single business workspace.
  /// Incoming events are durably stored before the remote cursor is advanced.
  /// Applying domain events remains separate until the receiver can safely
  /// commit each event's complete business effects.
  Future<SyncRunSummary> synchronizeBusiness({
    required String businessId,
    int batchSize = 50,
  }) async {
    final outgoing = await synchronizeOutbox(batchSize: batchSize);
    try {
      final cursor = await _database.getSyncCursor(businessId, _transport.transportId);
      final pulled = await _transport.pull(businessId: businessId, cursor: cursor);
      final received = await _database.storeIncomingSyncEvents(
        pulled.events.map((event) => event.toStorageMap()).toList(growable: false),
      );
      await _database.saveSyncCursor(
        businessId: businessId,
        transportId: _transport.transportId,
        cursor: pulled.nextCursor,
      );
      final application = await _database.applyPendingSyncEvents(businessId: businessId);
      final inbox = await _database.getSyncInboxSummary(businessId);
      return SyncRunSummary(
        sent: outgoing.sent,
        acknowledged: outgoing.acknowledged,
        quarantined: outgoing.quarantined,
        retrying: outgoing.retrying,
        error: outgoing.error,
        received: received,
        pendingIncoming: inbox['received'] ?? 0,
        appliedIncoming: application['applied'] ?? 0,
        conflicts: inbox['conflict'] ?? 0,
      );
    } catch (error) {
      final inbox = await _database.getSyncInboxSummary(businessId);
      return SyncRunSummary(
        sent: outgoing.sent,
        acknowledged: outgoing.acknowledged,
        quarantined: outgoing.quarantined,
        retrying: outgoing.retrying,
        error: error.toString(),
        received: 0,
        pendingIncoming: inbox['received'] ?? 0,
      );
    }
  }

  Duration _retryDelay(int attempts) {
    final exponent = min(attempts, 11);
    return Duration(seconds: min(3600, 1 << exponent));
  }
}
