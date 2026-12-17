import 'dart:math';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SecureStorageService {
  final _storage = const FlutterSecureStorage();

  static const _tokenKey = 'jwt_token';
  static const _usernameKey = 'username';
  static const _schemaKey = 'selected_x3_schema';
  static const _siteCodeKey = 'site_code';
  static const _dbEncryptionKey = 'local_db_aes256_key';

  Future<void> saveToken(String token) async {
    await _storage.write(key: _tokenKey, value: token);
  }

  Future<String?> getToken() async {
    return await _storage.read(key: _tokenKey);
  }

  Future<void> saveUsername(String username) async {
    await _storage.write(key: _usernameKey, value: username);
  }

  Future<String?> getUsername() async {
    return await _storage.read(key: _usernameKey);
  }

  Future<void> saveSchema(String schema) async {
    await _storage.write(key: _schemaKey, value: schema);
  }

  Future<String?> getSchema() async {
    return await _storage.read(key: _schemaKey);
  }

  Future<void> saveSiteCode(String siteCode) async {
    await _storage.write(key: _siteCodeKey, value: siteCode);
  }

  Future<String?> getSiteCode() async {
    return await _storage.read(key: _siteCodeKey);
  }

  /// Returns a persistent, per-device 256-bit (64 hex chars) AES encryption key
  /// stored in hardware-backed Android Keystore / iOS Keychain.
  /// Intentionally preserved across user logouts so offline SQLite records
  /// (cached credentials and unsynced transactions) remain accessible.
  Future<String> getOrCreateDatabaseKey() async {
    final existing = await _storage.read(key: _dbEncryptionKey);
    if (existing != null && existing.length == 64) {
      return existing;
    }

    final random = Random.secure();
    final keyBytes = List<int>.generate(32, (_) => random.nextInt(256));
    final hexKey = keyBytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    await _storage.write(key: _dbEncryptionKey, value: hexKey);
    return hexKey;
  }

  /// Clears user session credentials on logout while preserving the device's
  /// hardware-backed SQLite AES-256 key.
  Future<void> deleteAll() async {
    await Future.wait([
      _storage.delete(key: _tokenKey),
      _storage.delete(key: _usernameKey),
      _storage.delete(key: _schemaKey),
      _storage.delete(key: _siteCodeKey),
    ]);
  }
}
