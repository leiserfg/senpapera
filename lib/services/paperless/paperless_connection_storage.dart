import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class PaperlessConnection {
  const PaperlessConnection({
    required this.serverUrl,
    required this.token,
    this.username,
    this.password,
  });

  final String serverUrl;
  final String token;
  final String? username;
  final String? password;
}

abstract interface class PaperlessConnectionStorage {
  Future<PaperlessConnection?> read();
  Future<void> save(PaperlessConnection connection);
  Future<void> clear();
}

class SecurePaperlessConnectionStorage implements PaperlessConnectionStorage {
  SecurePaperlessConnectionStorage({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _serverUrlKey = 'paperless.server_url';
  static const _tokenKey = 'paperless.api_token';
  static const _usernameKey = 'paperless.username';
  static const _passwordKey = 'paperless.password';

  final FlutterSecureStorage _storage;

  @override
  Future<PaperlessConnection?> read() async {
    final values = await Future.wait([
      _storage.read(key: _serverUrlKey),
      _storage.read(key: _tokenKey),
      _storage.read(key: _usernameKey),
      _storage.read(key: _passwordKey),
    ]);
    final serverUrl = values[0];
    final token = values[1];
    if (serverUrl == null || token == null) return null;
    return PaperlessConnection(
      serverUrl: serverUrl,
      token: token,
      username: values[2],
      password: values[3],
    );
  }

  @override
  Future<void> save(PaperlessConnection connection) async {
    await _storage.write(key: _serverUrlKey, value: connection.serverUrl);
    await _storage.write(key: _tokenKey, value: connection.token);
    if (connection.username != null) {
      await _storage.write(key: _usernameKey, value: connection.username);
    } else {
      await _storage.delete(key: _usernameKey);
    }
    if (connection.password != null) {
      await _storage.write(key: _passwordKey, value: connection.password);
    } else {
      await _storage.delete(key: _passwordKey);
    }
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _serverUrlKey);
    await _storage.delete(key: _tokenKey);
    await _storage.delete(key: _usernameKey);
    await _storage.delete(key: _passwordKey);
  }
}
