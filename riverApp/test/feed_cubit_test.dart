import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:cmms_river/data/local/database/app_database.dart';
import 'package:cmms_river/presentation/cubit/feed_cubit.dart';

Map<String, Object?> report(String uuid) => {
      'report_uuid': uuid,
      'user_id': 'mis.river',
      'user_name': 'Arnob Moy Paul',
      'shelter_code': 'GOP-002',
      'shelter_name': 'Gopalganj Shelter 2',
      'major_task_name': 'Preparation of Building Works',
      'sub_task_names': ['A', 'B'],
      'comments': 'on going',
      'photo_urls': ['/uploads/x.jpg'],
      'uploaded_at': '2026-07-07T19:55:47.000Z',
      'latitude': '23.00000000',
      'longitude': '89.80000000',
    };

/// Wait until the cubit's initial/paged load settles (bounded, not flaky:
/// a fixed delay races the first in-memory DB open + master-data seed).
Future<void> settle(FeedCubit cubit) async {
  for (var i = 0;
      i < 100 && (cubit.state.isLoading || cubit.state.isLoadingMore);
      i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    AppDatabase.overridePath = inMemoryDatabasePath;
  });
  tearDown(() => AppDatabase.instance.close());

  test('loadFeed parses reports and caches them; offline falls back',
      () async {
    var calls = 0;
    final cubit = FeedCubit(
      baseUrl: 'http://x',
      client: MockClient((req) async {
        calls++;
        expect(req.url.path, '/api/feed');
        return http.Response(
            jsonEncode({'reports': [report('u1')], 'has_more': false}), 200);
      }),
    );
    await settle(cubit);
    expect(cubit.state.isLoading, false);
    expect(cubit.state.reports, hasLength(1));
    expect(cubit.state.reports.first.userName, 'Arnob Moy Paul');
    expect(cubit.state.hasMore, false);
    expect(calls, 1);
    await cubit.close();

    // Second cubit: network down → cached report + offline flag.
    final offline = FeedCubit(
      baseUrl: 'http://x',
      client: MockClient((_) async => throw http.ClientException('down')),
    );
    await settle(offline);
    expect(offline.state.offline, true);
    expect(offline.state.reports, hasLength(1),
        reason: 'cache should survive the network failure');
    await offline.close();
  });

  test('clearing a filter while offline falls back to cached default view',
      () async {
    var online = true;
    final cubit = FeedCubit(
      baseUrl: 'http://x',
      client: MockClient((req) async {
        if (!online) throw http.ClientException('down');
        return http.Response(
            jsonEncode({'reports': [report('u1')], 'has_more': false}), 200);
      }),
    );
    await settle(cubit); // online load populates the cache
    expect(cubit.state.reports, hasLength(1));

    online = false;
    await cubit.filterByShelter('GOP-002'); // clears list, fetch fails
    expect(cubit.state.offline, true);
    expect(cubit.state.reports, isEmpty);

    await cubit.clearFilter(); // clears list again — must restore cache
    expect(cubit.state.offline, true);
    expect(cubit.state.reports, hasLength(1),
        reason: 'default view must fall back to cache when offline');
    await cubit.close();
  });

  test('loadMore appends and pages', () async {
    var page = 0;
    final cubit = FeedCubit(
      baseUrl: 'http://x',
      client: MockClient((req) async {
        page = int.parse(req.url.queryParameters['page']!);
        return http.Response(
            jsonEncode({
              'reports': [report('p$page')],
              'has_more': page < 2,
            }),
            200);
      }),
    );
    await settle(cubit);
    expect(cubit.state.hasMore, true);
    await cubit.loadMore();
    expect(page, 2);
    expect(cubit.state.reports.map((r) => r.reportUuid), ['p1', 'p2']);
    expect(cubit.state.hasMore, false);
    await cubit.close();
  });
}
