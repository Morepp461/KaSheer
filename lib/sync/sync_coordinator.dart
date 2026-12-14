import 'dart:convert';
import 'dart:math';

import '../data/local_database.dart';

class SyncEnvelope {
  const SyncEnvelope({
    required this.eventId,
    required this.businessId,
    required this.aggregateType,
    required this.aggregateId,
    required this.eventType,
    required this.schemaVersion,
    required this.payload,
    required this.payloadHash,
    required this.createdAtUtc,
  });

  final String eventId;
  final String businessId;
  final String aggregateType;
  final String aggregateId;
  final String eventType;
  final int schemaVersion;
  final Map<String, dynamic> payload;
  final String payloadHash;
  final String createdAtUtc;

  factory SyncEnvelope.fromRow(Map<String, Object?> row) {
    return SyncEnvelope(
      eventId: row['event_id'] as String,
      businessId: row['business_id'] as String,
      aggregateType: row['aggregate_type'] as String,
      aggregateId: row['aggregate_id'] as String,
      eventType: row['event_type'] as String,
      schemaVersion: row['schema_version'] as int,
      payload: jsonDecode(row['payload_json'] as String) as Map<String, dynamic>,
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
  });

  final int sent;
  final int acknowledged;
  final int quarantined;
  final int retrying;
  final String? error;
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

    final envelopes = rows.map(SyncEnvelope.fromRow).toList(growable: false);
    final ids = envelopes.map((event) => event.eventId).toList(growable: false);
    await _database.markOutboxSending(ids);

    try {
      final result = await _transport.push(envelopes);
      final acknowledged = result.acknowledgedEventIds.toSet();
      final rejected = result.rejectedEvents;
      await _database.markOutboxAcknowledged(acknowledged.toList());

      var retrying = 0;
      for (final event in envelopes) {
        if (acknowledged.contains(event.eventId)) continue;
        final rejection = rejected[event.eventId];
        if (rejection != null) {
          await _database.markOutboxQuarantined(event.eventId, rejection);
        } else {
          await _database.markOutboxRetry(
            event.eventId,
            'Transport did not acknowledge the event.',
            _retryDelay(0),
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

  Duration _retryDelay(int attempts) {
    final exponent = min(attempts, 11);
    return Duration(seconds: min(3600, 1 << exponent));
  }
}
