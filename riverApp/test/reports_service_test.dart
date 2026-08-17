import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cmms_river/services/reports_service.dart';

void main() {
  test('updateComments PUTs to /api/reports/:uuid with just comments',
      () async {
    late http.Request captured;
    final service = ReportsService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        captured = request;
        return http.Response('{"ok":true}', 200);
      }),
    );
    expect(await service.updateComments('r-1', 'edited'), isTrue);
    expect(captured.method, 'PUT');
    expect(captured.url.toString(), 'http://api.test/api/reports/r-1');
    expect(jsonDecode(captured.body), {'comments': 'edited'});
  });

  test('updateComments returns false on 403 (not owner, no _ANY)', () async {
    final service = ReportsService(
      baseUrl: 'http://api.test',
      client: MockClient((_) async => http.Response('{"error":"forbidden"}', 403)),
    );
    expect(await service.updateComments('r-1', 'edited'), isFalse);
  });

  test('delete DELETEs /api/reports/:uuid', () async {
    late http.Request captured;
    final service = ReportsService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        captured = request;
        return http.Response('{"ok":true}', 200);
      }),
    );
    expect(await service.delete('r-1'), isTrue);
    expect(captured.method, 'DELETE');
    expect(captured.url.toString(), 'http://api.test/api/reports/r-1');
  });
}
