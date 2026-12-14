import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SyncConnectionSettings {
  const SyncConnectionSettings({
    required this.endpoint,
    required this.bearerToken,
    required this.signingSecret,
  });

  final Uri endpoint;
  final String bearerToken;
  final String signingSecret;

  static const _endpointKey = 'kasheer.sync.endpoint.v1';
  static const _tokenKey = 'kasheer.sync.bearer_token.v1';
  static const _secretKey = 'kasheer.sync.signing_secret.v1';

  static Future<SyncConnectionSettings?> load({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) async {
    final values = await Future.wait([
      storage.read(key: _endpointKey),
      storage.read(key: _tokenKey),
      storage.read(key: _secretKey),
    ]);
    if (values.any((value) => value == null || value.isEmpty)) return null;
    final endpoint = Uri.tryParse(values[0]!);
    if (endpoint == null || endpoint.scheme != 'https' || endpoint.host.isEmpty) {
      return null;
    }
    return SyncConnectionSettings(
      endpoint: endpoint,
      bearerToken: values[1]!,
      signingSecret: values[2]!,
    );
  }

  static Future<void> save({
    required String endpoint,
    required String bearerToken,
    required String signingSecret,
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) async {
    final uri = Uri.tryParse(endpoint.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty || uri.fragment.isNotEmpty) {
      throw ArgumentError('Endpoint harus berupa URL HTTPS yang valid tanpa username/password.');
    }
    if (bearerToken.trim().length < 24 || signingSecret.length < 32) {
      throw ArgumentError('Token minimal 24 karakter dan signing secret minimal 32 karakter.');
    }
    await storage.write(key: _endpointKey, value: uri.toString());
    await storage.write(key: _tokenKey, value: bearerToken.trim());
    await storage.write(key: _secretKey, value: signingSecret);
  }

  static Future<void> clear({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) async {
    await storage.delete(key: _endpointKey);
    await storage.delete(key: _tokenKey);
    await storage.delete(key: _secretKey);
  }
}
