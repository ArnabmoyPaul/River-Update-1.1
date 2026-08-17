import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../config/constants.dart';

/// Minimal seam over FlutterSecureStorage so tests can fake persistence
/// without a platform channel.
abstract class TokenStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> deleteAll();
}

class SecureTokenStore implements TokenStore {
  const SecureTokenStore();
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
  @override
  Future<void> deleteAll() => _storage.deleteAll();
}

/// Identity + token store for the whole app: login/refresh/logout, PIN
/// verification, and the permission set the rest of the UI gates on via
/// [can]. AuthClient (lib/services/auth_client.dart) uses [accessToken] and
/// calls [refreshTokens]/[logout] on 401s.
class AuthService {
  AuthService({http.Client? client, TokenStore? storage, String? baseUrl})
      : _client = client ?? http.Client(),
        _storage = storage ?? const SecureTokenStore(),
        _baseUrl = baseUrl ?? apiBaseUrl;

  /// App-wide instance. Tests construct their own AuthService(...) instead
  /// of touching this — see SyncService/HqService for the same DI pattern.
  static AuthService instance = AuthService();

  final http.Client _client;
  final TokenStore _storage;
  final String _baseUrl;

  String? _accessToken;
  String? _refreshToken;
  Map<String, Object?>? _profile; // user_id, full_name, role_code,
  // permissions, force_password_change, has_pin — see routes/auth.js profileOf

  // PIN-unlock state is in-memory only: a fresh process always starts
  // locked (see app.dart's launch flow), so nothing needs persisting here.
  DateTime? _pinVerifiedAt;
  static const _pinValidity = Duration(hours: 8);

  String? get accessToken => _accessToken;
  bool get isLoggedIn => _refreshToken != null;
  String? get userId => _profile?['user_id'] as String?;
  String? get fullName => _profile?['full_name'] as String?;
  String? get roleCode => _profile?['role_code'] as String?;
  bool get forcePasswordChange => _profile?['force_password_change'] == true;
  bool get hasPin => _profile?['has_pin'] == true;
  bool get pinLockActive => _pinVerifiedAt == null ||
      DateTime.now().difference(_pinVerifiedAt!) > _pinValidity;

  /// Headers for one-off requests that can't go through AuthClient (e.g.
  /// Image.network, which takes headers but not an http.Client). Unlike
  /// AuthClient this never auto-refreshes on a 401 — fine for photos, which
  /// already show a broken-image fallback.
  Map<String, String> get authHeaders => _accessToken == null
      ? const {}
      : {'Authorization': 'Bearer $_accessToken'};

  bool can(String permission) =>
      (_profile?['permissions'] as List?)?.contains(permission) ?? false;

  /// Loads persisted tokens/profile at app start. Call once before runApp.
  Future<void> load() async {
    _accessToken = await _storage.read('access_token');
    _refreshToken = await _storage.read('refresh_token');
    final rawProfile = await _storage.read('profile');
    _profile = rawProfile == null
        ? null
        : jsonDecode(rawProfile) as Map<String, Object?>;
  }

  Future<bool> login(String username, String password) async {
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/auth/login'),
            headers: const {'Content-Type': 'application/json'},
            body:
                jsonEncode({'username': username, 'password': password}))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) return false;
    await _applyAuthResponse(jsonDecode(response.body) as Map<String, Object?>);
    return true;
  }

  /// Rotates the refresh token; false means the caller should treat the
  /// session as dead (expired/reused/revoked refresh token) and log out.
  Future<bool> refreshTokens() async {
    final refreshToken = _refreshToken;
    if (refreshToken == null) return false;
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/auth/refresh'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'refresh_token': refreshToken}))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) return false;
    await _applyAuthResponse(jsonDecode(response.body) as Map<String, Object?>);
    return true;
  }

  Future<bool> verifyPin(String pin) async {
    final token = _accessToken;
    if (token == null) return false;
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/auth/verify-pin'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({'pin': pin}))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) return false;
    _pinVerifiedAt = DateTime.now();
    return true;
  }

  Future<bool> changePassword(String currentPassword, String newPassword) async {
    final token = _accessToken;
    if (token == null) return false;
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/auth/change-password'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'current_password': currentPassword,
              'new_password': newPassword,
              'refresh_token': _refreshToken,
            }))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) return false;
    final profile = _profile;
    if (profile != null) {
      _profile = {...profile, 'force_password_change': false};
      await _storage.write('profile', jsonEncode(_profile));
    }
    return true;
  }

  /// Cold-start biometric unlock has no server round trip to confirm with —
  /// this just records that local_auth already succeeded.
  void markUnlockedByBiometrics() => _pinVerifiedAt = DateTime.now();

  /// Forces pinLockActive back to true — used when the app has spent too
  /// long backgrounded, ahead of the normal 8h PIN-unlock validity window.
  void forceLock() => _pinVerifiedAt = null;

  Future<void> logout() async {
    final refreshToken = _refreshToken;
    _accessToken = null;
    _refreshToken = null;
    _profile = null;
    _pinVerifiedAt = null;
    await _storage.deleteAll();
    if (refreshToken != null) {
      // Best-effort — the app logs out locally regardless of network state.
      unawaited(_client
          .post(Uri.parse('$_baseUrl/api/auth/logout'),
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({'refresh_token': refreshToken}))
          .timeout(const Duration(seconds: 10))
          .catchError((_) => http.Response('', 0)));
    }
  }

  Future<void> _applyAuthResponse(Map<String, Object?> body) async {
    final accessToken = body['access_token'] as String;
    final refreshToken = body['refresh_token'] as String;
    final profile = body['user'] as Map<String, Object?>;
    _accessToken = accessToken;
    _refreshToken = refreshToken;
    _profile = profile;
    await _storage.write('access_token', accessToken);
    await _storage.write('refresh_token', refreshToken);
    await _storage.write('profile', jsonEncode(profile));
  }
}
