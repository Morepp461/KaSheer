import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import 'sync_coordinator.dart';

/// HTTPS transport for a customer-operated KaSheer relay or LAN peer.
/// TLS certificate validation remains enabled.
class AuthenticatedHttpSyncTransport implements SyncTransport {
  AuthenticatedHttpSyncTransport({
    required Uri endpoint,
    required String bearerToken,
    required String signingSecret,
    HttpClient? httpClient,
    this.timeout = const Duration(seconds: 20),
  })  : _endpoint = endpoint,
        _bearerToken = bearerToken,
        _signingSecret = signingSecret,
        _client = httpClient ?? HttpClient() {
    if (_endpoint.scheme != 'https') {
      throw ArgumentError('KaSheer sync endpoints must use HTTPS.');
    }
    if (_bearerToken.trim().length < 24 || _signingSecret.length < 32) {
      throw ArgumentError('Sync credentials do not meet the minimum length.');
    }
  }

  final Uri _endpoint;
  final String _bearerToken;
  final String _signingSecret;
  final HttpClient _client;
  final Duration timeout;
  final Map<String, int> _seenResponseNonces = {};

  @override
  String get transportId => 'https://${_endpoint.host}:${_endpoint.port}${_endpoint.path}';

  @override
  Future<SyncPushResult> push(List<SyncEnvelope> events) async {
    if (events.isEmpty) return const SyncPushResult();
    final body = jsonEncode({
      'protocolVersion': 1,
      'events': events.map(_serialize).toList(growable: false),
    });
    final response = await _send(method: 'POST', path: '/v1/sync/push', body: body);
    final decoded = _decodeObject(response);
    final acknowledged = (decoded['acknowledgedEventIds'] as List<dynamic>? ?? const [])
        .whereType<String>().toList(growable: false);
    final rejected = <String, String>{};
    final rejectedRaw = decoded['rejectedEvents'];
    if (rejectedRaw is Map<String, dynamic>) {
      for (final entry in rejectedRaw.entries) {
        if (entry.value is String) rejected[entry.key] = entry.value as String;
      }
    }
    return SyncPushResult(acknowledgedEventIds: acknowledged, rejectedEvents: rejected);
  }

  @override
  Future<SyncPullResult> pull({required String businessId, String? cursor}) async {
    final query = <String, String>{'businessId': businessId};
    if (cursor != null && cursor.isNotEmpty) query['cursor'] = cursor;
    final decoded = _decodeObject(await _send(
      method: 'GET', path: '/v1/sync/pull', query: query,
    ));
    final rawEvents = decoded['events'];
    if (rawEvents is! List) {
      throw const FormatException('Sync relay response is missing the events list.');
    }
    final events = rawEvents.map((item) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('Sync relay returned an invalid event envelope.');
      }
      return _deserialize(item);
    }).toList(growable: false);
    return SyncPullResult(events: events, nextCursor: decoded['nextCursor'] as String?);
  }

  Future<String> _send({
    required String method,
    required String path,
    String body = '',
    Map<String, String>? query,
  }) async {
    final basePath = _endpoint.path.endsWith('/')
        ? _endpoint.path.substring(0, _endpoint.path.length - 1)
        : _endpoint.path;
    final uri = _endpoint.replace(path: basePath + path, queryParameters: query);
    if (utf8.encode(body).length > 8 * 1024 * 1024) {
      throw const FormatException('Sync request exceeds the 8 MiB safety limit.');
    }
    final timestamp = DateTime.now().toUtc().millisecondsSinceEpoch.toString();
    final nonce = const Uuid().v4();
    final request = await _client.openUrl(method, uri).timeout(timeout);
    request.headers
      ..set(HttpHeaders.acceptHeader, 'application/json')
      ..set(HttpHeaders.authorizationHeader, 'Bearer ' + _bearerToken)
      ..set('X-KaSheer-Timestamp', timestamp)
      ..set('X-KaSheer-Nonce', nonce)
      ..set('X-KaSheer-Signature', _signRequest(method, uri.path + (uri.hasQuery ? '?' + uri.query : ''), timestamp, nonce, body));
    if (body.isNotEmpty) {
      request.headers.contentType = ContentType.json;
      request.write(body);
    }
    final response = await request.close().timeout(timeout);
    final bodyBytes = BytesBuilder(copy: false);
    var totalBytes = 0;
    await for (final chunk in response.timeout(timeout)) {
      totalBytes += chunk.length;
      if (totalBytes > 8 * 1024 * 1024) {
        throw const FormatException('Sync relay response exceeds the 8 MiB safety limit.');
      }
      bodyBytes.add(chunk);
    }
    final responseBody = utf8.decode(bodyBytes.takeBytes());
    final responseTimestamp = response.headers.value('X-KaSheer-Timestamp');
    final responseNonce = response.headers.value('X-KaSheer-Nonce');
    final responseSignature = response.headers.value('X-KaSheer-Signature');
    if (responseTimestamp == null || responseNonce == null || responseSignature == null) {
      throw const HttpException('Sync relay response is not authenticated.');
    }
    final parsedTimestamp = int.tryParse(responseTimestamp);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    _seenResponseNonces.removeWhere((_, seenAt) => now - seenAt > const Duration(minutes: 5).inMilliseconds);
    if (_seenResponseNonces.containsKey(responseNonce)) {
      throw const HttpException('Sync relay response nonce was replayed.');
    }
    if (parsedTimestamp == null || (now - parsedTimestamp).abs() > const Duration(minutes: 5).inMilliseconds) {
      throw const HttpException('Sync relay response timestamp is stale or invalid.');
    }
    final expected = _signResponse(response.statusCode, responseTimestamp, responseNonce, responseBody);
    if (!_constantTimeEquals(expected, responseSignature)) {
      throw const HttpException('Sync relay response signature is invalid.');
    }
    if (_seenResponseNonces.length >= 4096) {
      throw const HttpException('Sync response nonce cache limit reached; reconnect before continuing.');
    }
    _seenResponseNonces[responseNonce] = parsedTimestamp;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('Sync relay returned HTTP ' + response.statusCode.toString() + '.');
    }
    return responseBody;
  }

  String _signRequest(String method, String path, String timestamp, String nonce, String body) {
    final digest = sha256.convert(utf8.encode(body)).toString();
    final canonical = timestamp + '\n' + nonce + '\n' + method.toUpperCase() + '\n' + path + '\n' + digest;
    return Hmac(sha256, utf8.encode(_signingSecret)).convert(utf8.encode(canonical)).toString();
  }

  String _signResponse(int status, String timestamp, String nonce, String body) {
    final digest = sha256.convert(utf8.encode(body)).toString();
    final canonical = timestamp + '\n' + nonce + '\n' + status.toString() + '\n' + digest;
    return Hmac(sha256, utf8.encode(_signingSecret)).convert(utf8.encode(canonical)).toString();
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return difference == 0;
  }

  Map<String, dynamic> _decodeObject(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Sync relay response must be a JSON object.');
    }
    return decoded;
  }

  Map<String, Object?> _serialize(SyncEnvelope event) => {
    'eventId': event.eventId,
    'businessId': event.businessId,
    'aggregateType': event.aggregateType,
    'aggregateId': event.aggregateId,
    'eventType': event.eventType,
    'schemaVersion': event.schemaVersion,
    'originDeviceId': event.originDeviceId,
    'originSequence': event.originSequence,
    'aggregateVersion': event.aggregateVersion,
    'payload': event.payload,
    'payloadJson': event.payloadJson,
    'payloadHash': event.payloadHash,
    'createdAtUtc': event.createdAtUtc,
  };

  SyncEnvelope _deserialize(Map<String, dynamic> value) {
    final payload = value['payload'];
    final payloadJson = value['payloadJson'];
    if (payload is! Map<String, dynamic> || payloadJson is! String ||
        sha256.convert(utf8.encode(payloadJson)).toString() != value['payloadHash']) {
      throw const FormatException('Sync event payload or hash is invalid.');
    }
    return SyncEnvelope(
      eventId: value['eventId'] as String,
      businessId: value['businessId'] as String,
      aggregateType: value['aggregateType'] as String,
      aggregateId: value['aggregateId'] as String,
      eventType: value['eventType'] as String,
      schemaVersion: value['schemaVersion'] as int,
      originDeviceId: value['originDeviceId'] as String,
      originSequence: value['originSequence'] as int,
      aggregateVersion: value['aggregateVersion'] as int,
      payload: payload,
      payloadJson: payloadJson,
      payloadHash: value['payloadHash'] as String,
      createdAtUtc: value['createdAtUtc'] as String,
    );
  }

  void close({bool force = false}) => _client.close(force: force);
}
