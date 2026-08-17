import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cmms_river/services/auth_client.dart';
import 'package:cmms_river/services/auth_service.dart';

import 'auth_service_test.dart' show FakeTokenStore;

const _profile = {
  'user_id': 'mis.river',
  'full_name': 'Arnob Moy Paul',
  'role_code': 'FIELD_SUPERVISOR',
  'permissions': ['FEED_VIEW'],
  'force_password_change': false,
  'has_pin': true,
};

/// Logs an AuthService in with a known token pair; [onRefresh] answers any
/// non-login call the service makes (i.e. POST /api/auth/refresh).
Future<AuthService> _loggedInAuth(
  String accessToken,
  String refreshToken, {
  required Future<http.Response> Function(http.Request) onRefresh,
}) async {
  final auth = AuthService(
    baseUrl: 'http://api.test',
    storage: FakeTokenStore(),
    client: MockClient((request) async {
      if (request.url.path == '/api/auth/login') {
        return http.Response(
            jsonEncode({
              'access_token': accessToken,
              'refresh_token': refreshToken,
              'expires_in': 900,
              'user': _profile,
            }),
            200);
      }
      return onRefresh(request);
    }),
  );
  await auth.login('mis.river', 'Passw0rd!');
  return auth;
}

http.Response _refreshedOk() => http.Response(
    jsonEncode({
      'access_token': 'new-token',
      'refresh_token': 'refresh-2',
      'expires_in': 900,
      'user': _profile,
    }),
    200);

void main() {
  test('injects the current bearer token into outgoing requests', () async {
    final auth = await _loggedInAuth('access-1', 'refresh-1',
        onRefresh: (_) async => http.Response('{}', 200));
    http.BaseRequest? captured;
    final inner = MockClient((request) async {
      captured = request;
      return http.Response('ok', 200);
    });
    final client = AuthClient(inner: inner, auth: auth);

    final response = await client.get(Uri.parse('http://api.test/api/feed'));
    expect(response.statusCode, 200);
    expect(captured!.headers['Authorization'], 'Bearer access-1');
  });

  test('401 triggers one refresh + retry, then succeeds', () async {
    final auth = await _loggedInAuth('old-token', 'refresh-1',
        onRefresh: (request) async {
      expect(jsonDecode(request.body), {'refresh_token': 'refresh-1'});
      return _refreshedOk();
    });
    var calls = 0;
    final inner = MockClient((request) async {
      calls++;
      if (request.headers['Authorization'] == 'Bearer old-token') {
        return http.Response('unauthorized', 401);
      }
      expect(request.headers['Authorization'], 'Bearer new-token');
      return http.Response('ok', 200);
    });
    final client = AuthClient(inner: inner, auth: auth);

    final response = await client.get(Uri.parse('http://api.test/api/feed'));
    expect(response.statusCode, 200);
    expect(calls, 2); // one 401, one retried success
    expect(auth.accessToken, 'new-token');
  });

  test('failed refresh logs out and calls onSessionExpired', () async {
    final auth = await _loggedInAuth('old-token', 'refresh-1',
        onRefresh: (_) async => http.Response('{"error":"bad"}', 401));
    var sessionExpired = false;
    final inner = MockClient((_) async => http.Response('unauthorized', 401));
    final client = AuthClient(
        inner: inner, auth: auth, onSessionExpired: () => sessionExpired = true);

    final response = await client.get(Uri.parse('http://api.test/api/feed'));
    expect(response.statusCode, 401);
    expect(sessionExpired, isTrue);
    expect(auth.isLoggedIn, isFalse);
  });

  test('a multipart request is not retried after a 401 refresh', () async {
    final auth = await _loggedInAuth('old-token', 'refresh-1',
        onRefresh: (_) async => _refreshedOk());
    var calls = 0;
    final inner = MockClient((request) async {
      calls++;
      return http.Response('unauthorized', 401);
    });
    final client = AuthClient(inner: inner, auth: auth);

    final request =
        http.MultipartRequest('POST', Uri.parse('http://api.test/api/reports'));
    final streamed = await client.send(request);
    expect(streamed.statusCode, 401);
    expect(calls, 1); // no retry attempted...
    expect(auth.accessToken, 'new-token'); // ...but the refresh still ran
  });

  test('concurrent 401s share a single refresh call', () async {
    var refreshCalls = 0;
    final auth = await _loggedInAuth('old-token', 'refresh-1',
        onRefresh: (_) async {
      refreshCalls++;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return _refreshedOk();
    });
    final inner = MockClient((request) async {
      if (request.headers['Authorization'] == 'Bearer old-token') {
        return http.Response('unauthorized', 401);
      }
      return http.Response('ok', 200);
    });
    final client = AuthClient(inner: inner, auth: auth);

    final results = await Future.wait([
      client.get(Uri.parse('http://api.test/api/feed')),
      client.get(Uri.parse('http://api.test/api/feed')),
    ]);
    expect(results.every((r) => r.statusCode == 200), isTrue);
    expect(refreshCalls, 1);
  });
}
