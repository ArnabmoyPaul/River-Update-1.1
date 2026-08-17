import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cmms_river/services/admin_service.dart';

void main() {
  test('listUsers parses the roster', () async {
    final service = AdminService(
      baseUrl: 'http://api.test',
      client: MockClient((_) async => http.Response(
          jsonEncode([
            {
              'username': 'mis.river',
              'full_name': 'Arnob Moy Paul',
              'role_code': 'FIELD_SUPERVISOR',
              'is_active': 1,
              'force_password_change': 0,
            },
          ]),
          200)),
    );
    final users = await service.listUsers();
    expect(users, hasLength(1));
    expect(users.single.username, 'mis.river');
    expect(users.single.isActive, isTrue);
    expect(users.single.forcePasswordChange, isFalse);
  });

  test('createUser posts the expected fields, omitting pin when absent',
      () async {
    late http.Request captured;
    final service = AdminService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        captured = request;
        return http.Response('{"ok":true}', 200);
      }),
    );
    expect(
        await service.createUser(
          username: 'hq.new',
          fullName: 'New HQ',
          roleCode: 'HQ_USER',
          password: 'Passw0rd!',
        ),
        isTrue);
    expect(captured.url.toString(), 'http://api.test/api/users');
    final body = jsonDecode(captured.body) as Map;
    expect(body['username'], 'hq.new');
    expect(body['role_code'], 'HQ_USER');
    expect(body.containsKey('pin'), isFalse);
  });

  test('setActive/resetPassword/resetPin/changeRole all PATCH with the right body',
      () async {
    final captured = <Map<String, Object?>>[];
    final service = AdminService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        captured.add(jsonDecode(request.body) as Map<String, Object?>);
        return http.Response('{"ok":true}', 200);
      }),
    );
    await service.setActive('u', false);
    await service.resetPassword('u', 'NewPassw0rd!');
    await service.resetPin('u', '4321');
    await service.changeRole('u', 'LAB_TECH');

    expect(captured, [
      {'is_active': false},
      {'password': 'NewPassw0rd!'},
      {'pin': '4321'},
      {'role_code': 'LAB_TECH'},
    ]);
  });

  test('shelter assignment: list, assign, unassign', () async {
    final requests = <http.Request>[];
    final service = AdminService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') {
          return http.Response(jsonEncode(['GOP-002']), 200);
        }
        return http.Response('{"ok":true}', 200);
      }),
    );
    expect(await service.listShelters('u'), ['GOP-002']);
    expect(await service.assignShelters('u', ['KUR-001']), isTrue);
    expect(await service.unassignShelter('u', 'GOP-002'), isTrue);

    expect(requests[0].url.path, '/api/users/u/shelters');
    expect(jsonDecode(requests[1].body), {'shelter_codes': ['KUR-001']});
    expect(requests[2].method, 'DELETE');
    expect(requests[2].url.path, '/api/users/u/shelters/GOP-002');
  });
}
