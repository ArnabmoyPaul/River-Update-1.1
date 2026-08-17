import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:cmms_river/data/local/dao/photo_dao.dart';
import 'package:cmms_river/data/local/dao/report_dao.dart';
import 'package:cmms_river/data/local/dao/shelter_dao.dart';
import 'package:cmms_river/data/local/dao/task_dao.dart';
import 'package:cmms_river/data/local/database/app_database.dart';
import 'package:cmms_river/data/models/photo.dart';
import 'package:cmms_river/data/models/report.dart';
import 'package:cmms_river/services/sync_service.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    AppDatabase.overridePath = inMemoryDatabasePath;
  });

  setUp(() => AppDatabase.instance.close());

  Future<Report> seedReport() async {
    final photoFile = File(
        '${(await Directory.systemTemp.createTemp('cmms')).path}/photo.jpg');
    await photoFile.writeAsBytes(List.filled(64, 0xAB));

    final report = Report(
      uuid: 'r-1',
      userId: 'mis.river',
      shelterCode: 'FEP292',
      majorTaskId: 1,
      subTaskIds: const [1, 2],
      comments: 'Palisading works ongoing',
      status: ReportStatus.submitted,
      createdAt: DateTime(2026, 7, 6),
    );
    await ReportDao().upsert(report);
    await PhotoDao().upsert(Photo(
      id: 'p-1',
      reportUuid: 'r-1',
      localPath: photoFile.path,
      caption: 'Caption 1',
      timestamp: DateTime(2026, 7, 6),
    ));
    return report;
  }

  test('trySend posts the multipart contract and marks synced on 200',
      () async {
    final report = await seedReport();

    late http.Request captured;
    final service = SyncService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        captured = request;
        return http.Response('{"success":true}', 200);
      }),
    );

    expect(await service.trySend(report), isTrue);

    expect(captured.url.toString(), 'http://api.test/api/reports');
    expect(captured.headers['content-type'], contains('multipart/form-data'));
    final body = utf8.decode(captured.bodyBytes, allowMalformed: true);
    expect(body, contains('r-1'));
    expect(body, contains('FEP292'));
    expect(body, contains('[1,2]'));
    expect(body, contains('Caption 1'));
    expect(body, contains('photo.jpg'));

    expect(await ReportDao().getPending(), isEmpty); // marked synced
  });

  test('failed send keeps the report queued', () async {
    await seedReport();

    final service = SyncService(
      baseUrl: 'http://api.test',
      client: MockClient((_) async => http.Response('boom', 500)),
    );

    expect(await service.syncPending(), 0);
    expect(await ReportDao().getPending(), hasLength(1));
  });

  final shelterPayload = jsonEncode([
    {'id': 1, 'shelter_code': 'KUR-001', 'shelter_name': 'Mogalkata GPS',
      'district': 'Kurigram'},
    {'id': 2, 'shelter_code': 'GOP-002',
      'shelter_name': '173 No. Purbo Vennabari GPS', 'district': 'Gopalganj'},
  ]);

  SyncService refresher(http.Response response, {http.Response? shelters}) =>
      SyncService(
        baseUrl: 'http://api.test',
        client: MockClient((req) async => switch (req.url.path) {
              '/api/tasks/all' => response,
              '/api/shelters' =>
                shelters ?? http.Response(shelterPayload, 200),
              _ => http.Response('', 404),
            }),
      );

  test('refreshTaskData replaces local master data from /api/tasks/all',
      () async {
    // Shape mirrors the Node route: mysql2 rows, TINYINTs as 0/1 numbers.
    final payload = jsonEncode([
      {
        'id': 1,
        'task_name': 'New Major',
        'task_code': null,
        'display_order': 1,
        'category': 'Building',
        'is_active': 1,
        'created_at': '2026-07-07T00:00:00.000Z',
        'sub_tasks': [
          {
            'id': 10,
            'major_task_id': 1,
            'sub_task_name': 'Needs comment',
            'sub_task_code': null,
            'display_order': 1,
            'requires_comment': 1,
            'is_active': 1,
          },
          {
            'id': 11,
            'major_task_id': 1,
            'sub_task_name': 'Plain',
            'sub_task_code': null,
            'display_order': 2,
            'requires_comment': 0,
            'is_active': 1,
          },
        ],
      },
      {
        'id': 2,
        'task_name': 'Empty Major',
        'task_code': null,
        'display_order': 2,
        'category': 'Admin',
        'is_active': 1,
        'created_at': '2026-07-07T00:00:00.000Z',
        'sub_tasks': [],
      },
    ]);

    expect(await refresher(http.Response(payload, 200)).refreshTaskData(),
        isTrue);

    final dao = TaskDao();
    final majors = await dao.getAllMajorTasks();
    expect(majors.map((m) => m.taskName), ['New Major', 'Empty Major']);
    final subs = await dao.getSubTasksByMajor(1);
    expect(subs.map((s) => s.id), [10, 11]);
    expect(subs.map((s) => s.requiresComment), [true, false]);

    // Shelters replaced too: server list in, 8-code dev seed gone.
    final shelters = await ShelterDao().search('');
    expect(shelters.map((s) => s.shelterCode), ['GOP-002', 'KUR-001']);
    expect((await ShelterDao().getByCode('FEP292')), isNull);
  });

  test('tasks OK but shelters failing leaves everything untouched', () async {
    final tasksOk = jsonEncode([
      {'id': 1, 'task_name': 'Only Major', 'display_order': 1, 'sub_tasks': []},
    ]);
    final service =
        refresher(http.Response(tasksOk, 200), shelters: http.Response('boom', 500));
    expect(await service.refreshTaskData(), isFalse);
    expect(await TaskDao().getAllMajorTasks(), hasLength(32));
    expect((await ShelterDao().getByCode('FEP292')), isNotNull);
  });

  test('failed or malformed refresh leaves the 32-task seed untouched',
      () async {
    for (final response in [
      http.Response('boom', 500),
      http.Response('not json', 200),
      http.Response('[]', 200), // empty payload must never wipe local data
    ]) {
      expect(await refresher(response).refreshTaskData(), isFalse);
      expect(await TaskDao().getAllMajorTasks(), hasLength(32));
    }
  });
}
