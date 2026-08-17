import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cmms_river/services/hq_service.dart';

void main() {
  test('fetch hits /api/hq-comments with no user_id — server infers the owner',
      () async {
    late http.Request captured;
    final service = HqService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        captured = request;
        return http.Response(
            jsonEncode({
              'comments': [
                {
                  'id': 1,
                  'report_uuid': 'r-1',
                  'comment': 'looks good',
                  'commented_by': 'HQ Person',
                  'created_at': '2026-07-07T00:00:00.000Z',
                  'is_read': 0,
                  'shelter_code': 'GOP-002',
                  'major_task_name': 'Prep',
                },
              ],
              'unread': 1,
            }),
            200);
      }),
    );

    final (comments, unread) = await service.fetch();
    expect(captured.url.toString(), 'http://api.test/api/hq-comments');
    expect(captured.url.queryParameters, isEmpty); // no user_id anymore
    expect(comments, hasLength(1));
    expect(unread, 1);
  });

  test('unreadCount returns null (not throw) when the server is unreachable',
      () async {
    final service = HqService(
      baseUrl: 'http://api.test',
      client: MockClient((_) async => http.Response('boom', 500)),
    );
    expect(await service.unreadCount(), isNull);
  });

  test('markAllRead posts an empty body, not a user_id', () async {
    late http.Request captured;
    final service = HqService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        captured = request;
        return http.Response('{"ok":true}', 200);
      }),
    );
    await service.markAllRead();
    expect(captured.url.toString(), 'http://api.test/api/hq-comments/mark-read');
    expect(jsonDecode(captured.body), <String, Object?>{});
  });

  test('postComment posts report_uuid + comment and reports success', () async {
    late http.Request captured;
    final service = HqService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        captured = request;
        return http.Response('{"ok":true}', 200);
      }),
    );
    expect(await service.postComment('r-1', 'looks good'), isTrue);
    expect(captured.url.toString(), 'http://api.test/api/hq-comments');
    expect(jsonDecode(captured.body),
        {'report_uuid': 'r-1', 'comment': 'looks good'});
  });

  test('postComment returns false on a non-200 (e.g. 403 without COMMENT_ADD)',
      () async {
    final service = HqService(
      baseUrl: 'http://api.test',
      client: MockClient((_) async => http.Response('{"error":"forbidden"}', 403)),
    );
    expect(await service.postComment('r-1', 'x'), isFalse);
  });

  test('fetchForReport passes report_uuid as a query param', () async {
    late http.Request captured;
    final service = HqService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        captured = request;
        return http.Response(
            jsonEncode({
              'comments': [
                {
                  'id': 1,
                  'report_uuid': 'r-1',
                  'comment': 'thread comment',
                  'commented_by': 'HQ Person',
                  'created_at': '2026-07-07T00:00:00.000Z',
                  'is_read': 0,
                  'shelter_code': 'GOP-002',
                  'major_task_name': 'Prep',
                },
              ],
              'unread': 0,
            }),
            200);
      }),
    );
    final comments = await service.fetchForReport('r-1');
    expect(captured.url.toString(),
        'http://api.test/api/hq-comments?report_uuid=r-1');
    expect(comments, hasLength(1));
    expect(comments.single.comment, 'thread comment');
  });
}
