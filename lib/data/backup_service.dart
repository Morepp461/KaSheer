import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'local_database.dart';

final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(ref.watch(localDatabaseProvider));
});

class BackupService {
  BackupService(this._database);

  final LocalDatabase _database;
  static const _format = 'kasheer.encrypted-backup';
  static const _version = 1;
  static const _iterations = 310000;

  Future<void> createBackup(String passphrase) async {
    _validatePassphrase(passphrase);
    final export = await _database.exportForBackup();
    final plaintext = utf8.encode(jsonEncode({
      'format': _format,
      'version': _version,
      'createdAtUtc': DateTime.now().toUtc().toIso8601String(),
      'databaseKey': export.databaseKey,
      'databaseBytes': base64Encode(export.databaseBytes),
    }));

    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final nonce = List<int>.generate(12, (_) => random.nextInt(256));
    final kdf = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: _iterations,
      bits: 256,
    );
    final derivedKey = await kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(passphrase)),
      nonce: salt,
    );
    final algorithm = AesGcm.with256bits();
    final encrypted = await algorithm.encrypt(
      plaintext,
      secretKey: derivedKey,
      nonce: nonce,
    );

    final envelope = utf8.encode(jsonEncode({
      'format': _format,
      'version': _version,
      'kdf': 'PBKDF2-HMAC-SHA256',
      'iterations': _iterations,
      'cipher': 'AES-256-GCM',
      'salt': base64Encode(salt),
      'nonce': base64Encode(encrypted.nonce),
      'mac': base64Encode(encrypted.mac.bytes),
      'ciphertext': base64Encode(encrypted.cipherText),
    }));
    final fileName = 'kasheer-backup-${DateTime.now().toUtc().toIso8601String().replaceAll(':', '-')}.kasheerbackup';

    if (Platform.isAndroid || Platform.isIOS) {
      final temporary = await getTemporaryDirectory();
      final file = File('${temporary.path}/$fileName');
      await file.writeAsBytes(envelope, flush: true);
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path)],
        title: 'KaSheer encrypted backup',
        text: 'Simpan file backup ini dan jaga kata sandinya.',
      ));
      return;
    }

    final destination = await getSaveLocation(suggestedName: fileName);
    if (destination == null) return;
    await File(destination.path).writeAsBytes(envelope, flush: true);
  }

  Future<void> restoreBackup(String passphrase) async {
    _validatePassphrase(passphrase);
    const backupType = XTypeGroup(
      label: 'KaSheer encrypted backup',
      extensions: ['kasheerbackup'],
      uniformTypeIdentifiers: ['public.data'],
    );
    final selected = await openFile(acceptedTypeGroups: [backupType]);
    if (selected == null) return;

    final envelope = jsonDecode(utf8.decode(await selected.readAsBytes())) as Map<String, dynamic>;
    if (envelope['format'] != _format || envelope['version'] != _version) {
      throw const FormatException('Format backup tidak didukung.');
    }
    if (envelope['kdf'] != 'PBKDF2-HMAC-SHA256' || envelope['cipher'] != 'AES-256-GCM') {
      throw const FormatException('Algoritma backup tidak didukung.');
    }

    final salt = base64Decode(envelope['salt'] as String);
    final nonce = base64Decode(envelope['nonce'] as String);
    final mac = base64Decode(envelope['mac'] as String);
    final ciphertext = base64Decode(envelope['ciphertext'] as String);
    final iterations = envelope['iterations'] as int;
    if (iterations < 100000 || iterations > 1000000) {
      throw const FormatException('Parameter keamanan backup tidak valid.');
    }

    final kdf = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256);
    final derivedKey = await kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(passphrase)),
      nonce: salt,
    );
    final decrypted = await AesGcm.with256bits().decrypt(
      SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
      secretKey: derivedKey,
    );
    final payload = jsonDecode(utf8.decode(decrypted)) as Map<String, dynamic>;
    if (payload['format'] != _format || payload['version'] != _version) {
      throw const FormatException('Isi backup tidak valid.');
    }
    final databaseBytes = Uint8List.fromList(base64Decode(payload['databaseBytes'] as String));
    final databaseKey = payload['databaseKey'] as String;
    if (databaseBytes.isEmpty || databaseKey.length < 40) {
      throw const FormatException('Data database pada backup tidak lengkap.');
    }
    await _database.replaceFromBackup(databaseBytes, databaseKey);
  }

  void _validatePassphrase(String passphrase) {
    if (passphrase.trim().length < 12) {
      throw ArgumentError('Kata sandi backup minimal 12 karakter.');
    }
  }
}
