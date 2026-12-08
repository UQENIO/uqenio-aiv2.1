import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SecureSettings {
  SecureSettings({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _urlKey = 'uqenio.api_url';
  static const _tokenKey = 'uqenio.api_token';
  static const _tokenUrlKey = 'uqenio.token_url';
  static const _installKey = 'uqenio.install_id';

  Future<String?> readUrl() => _storage.read(key: _urlKey);
  Future<String?> readToken() => _storage.read(key: _tokenKey);
  Future<String?> readTokenUrl() => _storage.read(key: _tokenUrlKey);
  Future<String?> readInstallId() => _storage.read(key: _installKey);

  Future<void> saveConnection({required String url, required String token}) async {
    await _storage.write(key: _urlKey, value: url);
    await _storage.write(key: _tokenKey, value: token);
    await _storage.write(key: _tokenUrlKey, value: url);
  }

  Future<void> saveInstallId(String value) => _storage.write(key: _installKey, value: value);

  Future<void> disconnect() async {
    await _storage.delete(key: _urlKey);
    await _storage.delete(key: _tokenKey);
    await _storage.delete(key: _tokenUrlKey);
    // Installation ID is intentionally retained; it is not an authentication secret.
  }
}
