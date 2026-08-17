import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cmms_river/services/auth_service.dart';

/// In-memory TokenStore so these tests never touch a platform channel.
class FakeTokenStore implements TokenStore {
  final _data = <String, String>{};

  @override
  Future<String?> read(String key) async => _data[key];
  @override
  Future<void> write(String key, String value) async => _data[key] = value;
  @override
  Future<void> deleteAll() async => _data.clear();
}

const _loginBody = {
  'access_token': 'access-1',
  'refresh_token': 'refresh-1',
  'expires_in': 900,
  'user': {
    'user_id': 'mis.river',
    'full_name': 'Arnob Moy Paul',
    'role_code': 'FIELD_SUPERVISOR',
    'permissions': ['REPORT_CREATE', 'FEED_VIEW'],
    'force_password_change': false,
    'has_pin': true,
  },
};

void main() {
  test('login stores tokens + profile and wires can() to permissions',
      () async {
    final store = FakeTokenStore();
    late http.Request captured;
    final auth = AuthService(
      baseUrl: 'http://api.test',
      storage: store,
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode(_loginBody), 200);
      }),
    );

    expect(await auth.login('mis.river', 'Passw0rd!'), isTrue);
    expect(captured.url.toString(), 'http://api.test/api/auth/login');
    expect(jsonDecode(captured.body), {
      'username': 'mis.river',
      'password': 'Passw0rd!',
    });

    expect(auth.isLoggedIn, isTrue);
    expect(auth.accessToken, 'access-1');
    expect(auth.userId, 'mis.river');
    expect(auth.roleCode, 'FIELD_SUPERVISOR');
    expect(auth.hasPin, isTrue);
    expect(auth.forcePasswordChange, isFalse);
    expect(auth.can('REPORT_CREATE'), isTrue);
    expect(auth.can('USER_MANAGE'), isFalse);

    expect(await store.read('access_token'), 'access-1');
    expect(await store.read('refresh_token'), 'refresh-1');
  });

  test('login failure does not touch stored state', () async {
    final store = FakeTokenStore();
    final auth = AuthService(
      baseUrl: 'http://api.test',
      storage: store,
      client: MockClient((_) async => http.Response('{"error":"x"}', 401)),
    );

    expect(await auth.login('mis.river', 'wrong'), isFalse);
    expect(auth.isLoggedIn, isFalse);
    expect(await store.read('access_token'), isNull);
  });

  test('refreshTokens rotates the pair; no refresh token short-circuits',
      () async {
    final fresh = AuthService(
        baseUrl: 'http://api.test',
        client: MockClient((_) async => http.Response('{}', 200)));
    expect(await fresh.refreshTokens(), isFalse); // never logged in

    final store = FakeTokenStore();
    final auth = AuthService(
      baseUrl: 'http://api.test',
      storage: store,
      client: MockClient((request) async {
        if (request.url.path == '/api/auth/login') {
          return http.Response(jsonEncode(_loginBody), 200);
        }
        expect(jsonDecode(request.body), {'refresh_token': 'refresh-1'});
        return http.Response(jsonEncode({
          ..._loginBody,
          'access_token': 'access-2',
          'refresh_token': 'refresh-2',
        }), 200);
      }),
    );
    await auth.login('mis.river', 'Passw0rd!');
    expect(await auth.refreshTokens(), isTrue);
    expect(auth.accessToken, 'access-2');
    expect(await store.read('refresh_token'), 'refresh-2');
  });

  test('verifyPin unlocks on success and stays locked on failure', () async {
    final auth = AuthService(
      baseUrl: 'http://api.test',
      storage: FakeTokenStore(),
      client: MockClient((request) async {
        if (request.url.path == '/api/auth/login') {
          return http.Response(jsonEncode(_loginBody), 200);
        }
        final pin = (jsonDecode(request.body) as Map)['pin'];
        return pin == '1234'
            ? http.Response(jsonEncode({'pin_token': 'pt', 'expires_in': 28800}), 200)
            : http.Response('{"error":"invalid pin"}', 401);
      }),
    );
    await auth.login('mis.river', 'Passw0rd!');
    expect(auth.pinLockActive, isTrue); // fresh login, never unlocked

    expect(await auth.verifyPin('0000'), isFalse);
    expect(auth.pinLockActive, isTrue);

    expect(await auth.verifyPin('1234'), isTrue);
    expect(auth.pinLockActive, isFalse);
  });

  test('logout clears memory + storage and best-effort notifies the server',
      () async {
    final store = FakeTokenStore();
    var logoutCalled = false;
    final auth = AuthService(
      baseUrl: 'http://api.test',
      storage: store,
      client: MockClient((request) async {
        if (request.url.path == '/api/auth/login') {
          return http.Response(jsonEncode(_loginBody), 200);
        }
        logoutCalled = true;
        return http.Response('{"ok":true}', 200);
      }),
    );
    await auth.login('mis.river', 'Passw0rd!');
    await auth.logout();

    expect(auth.isLoggedIn, isFalse);
    expect(auth.accessToken, isNull);
    expect(auth.can('REPORT_CREATE'), isFalse);
    expect(await store.read('access_token'), isNull);

    // The server notification is fire-and-forget (logout must not block on
    // network) — give its microtask a turn before checking it fired.
    await Future<void>.delayed(Duration.zero);
    expect(logoutCalled, isTrue);
  });

  test('changePassword clears force_password_change on success, leaves it on failure',
      () async {
    final store = FakeTokenStore();
    final auth = AuthService(
      baseUrl: 'http://api.test',
      storage: store,
      client: MockClient((request) async {
        if (request.url.path == '/api/auth/login') {
          return http.Response(
              jsonEncode({
                ..._loginBody,
                'user': {..._loginBody['user'] as Map, 'force_password_change': true},
              }),
              200);
        }
        final body = jsonDecode(request.body) as Map;
        expect(body['refresh_token'], 'refresh-1');
        return body['current_password'] == 'Passw0rd!'
            ? http.Response('{"ok":true}', 200)
            : http.Response('{"error":"invalid credentials"}', 401);
      }),
    );
    await auth.login('mis.river', 'Passw0rd!');
    expect(auth.forcePasswordChange, isTrue);

    expect(await auth.changePassword('wrong', 'NewPassw0rd!'), isFalse);
    expect(auth.forcePasswordChange, isTrue);

    expect(await auth.changePassword('Passw0rd!', 'NewPassw0rd!'), isTrue);
    expect(auth.forcePasswordChange, isFalse);
    final persisted = jsonDecode((await store.read('profile'))!) as Map;
    expect(persisted['force_password_change'], isFalse);
  });

  test('load() restores persisted tokens/profile into a fresh instance',
      () async {
    final store = FakeTokenStore();
    await store.write('access_token', 'access-9');
    await store.write('refresh_token', 'refresh-9');
    await store.write('profile', jsonEncode(_loginBody['user']));

    final auth = AuthService(baseUrl: 'http://api.test', storage: store);
    await auth.load();

    expect(auth.isLoggedIn, isTrue);
    expect(auth.accessToken, 'access-9');
    expect(auth.userId, 'mis.river');
    expect(auth.can('FEED_VIEW'), isTrue);
  });
}
