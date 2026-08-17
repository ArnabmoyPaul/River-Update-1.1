import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:cmms_river/data/local/dao/photo_dao.dart';
import 'package:cmms_river/data/local/dao/report_dao.dart';
import 'package:cmms_river/data/local/dao/shelter_dao.dart';
import 'package:cmms_river/data/local/dao/task_dao.dart';
import 'package:cmms_river/data/local/database/app_database.dart';
import 'package:cmms_river/data/models/photo.dart';
import 'package:cmms_river/data/models/report.dart';
import 'package:cmms_river/data/models/shelter.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    AppDatabase.overridePath = inMemoryDatabasePath;
  });

  // Fresh in-memory database per test.
  setUp(() => AppDatabase.instance.close());

  test('seeds task master data and sample shelters', () async {
    final tasks = TaskDao();
    final majors = await tasks.getAllMajorTasks();
    expect(majors, hasLength(32));
    expect(majors.first.taskName, 'Preparation of Building Works');
    expect(majors.last.taskName, 'Miscellaneous /Others');
    expect(await tasks.getSubTasksByMajor(1), hasLength(11));

    // 268 sub-tasks total; File Complaints (28) and DRM (31) have none.
    final counts = await tasks.getSubTaskCounts();
    expect(counts.values.fold<int>(0, (a, b) => a + b), 268);
    expect(counts.containsKey(28), isFalse);
    expect(counts.containsKey(31), isFalse);

    // Only the two obstacle sub-tasks of Site Handover require a comment.
    final handover = await tasks.getSubTasksByMajor(4);
    expect(handover, hasLength(4));
    expect(
      handover.where((s) => s.requiresComment).map((s) => s.subTaskName),
      [
        'Minor obstacle - (Provide details in Comments)',
        'Major obstacle - (Provide details in Comments)',
      ],
    );

    final shelters = ShelterDao();
    expect(await shelters.search('GOP'), hasLength(4));
    expect((await shelters.getByCode('FEP292'))?.shelterCode, 'FEP292');
  });

  test('shelter upsert replaces existing rows and search filters', () async {
    final dao = ShelterDao();
    await dao.upsertAll(const [
      Shelter(id: 100, shelterCode: 'XYZ-001', shelterName: 'Test Shelter'),
      Shelter(id: 101, shelterCode: 'XYZ-002', isActive: false),
    ]);
    expect(await dao.search('XYZ'), hasLength(1)); // inactive filtered out
    expect(await dao.search('Test Shelter'), hasLength(1)); // name match
  });

  test('report round-trips with sub-tasks, syncs, and cascades', () async {
    final reports = ReportDao();
    final photos = PhotoDao();
    final created = DateTime(2026, 7, 6, 10, 30);

    await reports.upsert(Report(
      uuid: 'r-1',
      userId: 'mis.river',
      shelterCode: 'FEP292',
      majorTaskId: 1,
      subTaskIds: const [1, 2, 3],
      comments: 'Palisading works ongoing',
      status: ReportStatus.submitted,
      createdAt: created,
    ));
    await photos.upsert(Photo(
      id: 'p-1',
      reportUuid: 'r-1',
      localPath: '/photos/p-1.jpg',
      caption: 'Caption 1',
      latitude: 23.81,
      longitude: 90.41,
      timestamp: created,
    ));

    final pending = await reports.getPending();
    expect(pending, hasLength(1));
    expect(pending.first.subTaskIds, [1, 2, 3]);
    expect(pending.first.comments, 'Palisading works ongoing');
    expect(pending.first.createdAt, created);

    await photos.markUploaded('p-1', 'https://x/p-1.jpg');
    final photo = (await photos.getByReport('r-1')).single;
    expect(photo.isUploaded, isTrue);
    expect(photo.uploadedUrl, 'https://x/p-1.jpg');

    await reports.markSynced('r-1');
    expect(await reports.getPending(), isEmpty);

    await reports.delete('r-1');
    expect(await photos.getByReport('r-1'), isEmpty); // FK cascade
  });
}
