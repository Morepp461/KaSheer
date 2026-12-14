import 'package:flutter_test/flutter_test.dart';
import 'package:kasheer/sync/authenticated_http_sync_transport.dart';

void main() {
  group('AuthenticatedHttpSyncTransport configuration', () {
    test('requires HTTPS for LAN and remote endpoints', () {
      expect(
        () => AuthenticatedHttpSyncTransport(
          endpoint: Uri.parse('http://192.168.1.10:8443'),
          bearerToken: List.filled(32, 'a').join(),
          signingSecret: List.filled(64, 'b').join(),
        ),
        throwsArgumentError,
      );
    });

    test('rejects weak credentials', () {
      expect(
        () => AuthenticatedHttpSyncTransport(
          endpoint: Uri.parse('https://sync.example.test'),
          bearerToken: 'short',
          signingSecret: 'b' * 64,
        ),
        throwsArgumentError,
      );
      expect(
        () => AuthenticatedHttpSyncTransport(
          endpoint: Uri.parse('https://sync.example.test'),
          bearerToken: 'a' * 32,
          signingSecret: 'short',
        ),
        throwsArgumentError,
      );
    });
  });
}
