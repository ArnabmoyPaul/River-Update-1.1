import 'dart:async';

import 'package:http/http.dart' as http;

import 'auth_service.dart';

/// Injects the Bearer access token into every request. On a 401 it attempts
/// one token refresh (shared across concurrent 401s) and retries once; if
/// the refresh itself fails, it logs out and calls [onSessionExpired].
class AuthClient extends http.BaseClient {
  AuthClient({http.Client? inner, AuthService? auth, void Function()? onSessionExpired})
      : _inner = inner ?? http.Client(),
        _auth = auth ?? AuthService.instance,
        _onSessionExpired = onSessionExpired ?? globalOnSessionExpired;

  /// Set once at app startup (see main.dart) so every default-constructed
  /// `AuthClient()` throughout the app — SyncService, HqService, FeedCubit —
  /// can route back to login on a dead session without each call site
  /// wiring its own callback.
  static void Function()? globalOnSessionExpired;

  final http.Client _inner;
  final AuthService _auth;
  final void Function()? _onSessionExpired;

  Future<bool>? _refreshInFlight;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _sendWithAuth(request);
    if (response.statusCode != 401) return response;

    final refreshed = await (_refreshInFlight ??=
        _auth.refreshTokens().whenComplete(() => _refreshInFlight = null));
    if (!refreshed) {
      await _auth.logout();
      _onSessionExpired?.call();
      return response;
    }
    // Retrying replays the request body. A plain Request keeps its bytes in
    // memory and can be rebuilt safely; a MultipartRequest streams photo
    // files from disk and can't be replayed here — SyncService already
    // retries failed uploads on the next sync pass, and by then the token
    // this refresh just installed will make that attempt succeed.
    if (request is http.Request) {
      return _sendWithAuth(_copyRequest(request));
    }
    return response;
  }

  Future<http.StreamedResponse> _sendWithAuth(http.BaseRequest request) {
    final token = _auth.accessToken;
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    return _inner.send(request);
  }

  // A BaseRequest can only be finalized (sent) once; the retry needs a
  // fresh instance carrying the same method/url/headers/body.
  http.Request _copyRequest(http.Request request) => http.Request(
      request.method, request.url)
    ..headers.addAll(request.headers)
    ..bodyBytes = request.bodyBytes
    ..followRedirects = request.followRedirects
    ..maxRedirects = request.maxRedirects
    ..persistentConnection = request.persistentConnection;
}
