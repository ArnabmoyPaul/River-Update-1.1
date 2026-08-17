import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:cmms_river/data/local/dao/task_dao.dart';
import 'package:cmms_river/data/local/database/app_database.dart';
import 'package:cmms_river/presentation/cubit/tasks_cubit.dart';
import 'package:cmms_river/presentation/report_draft.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    AppDatabase.overridePath = inMemoryDatabasePath;
  });

  setUp(() async {
    await AppDatabase.instance.close();
    ReportDraft.instance.reset();
  });

  test('canProceed needs one major and 2+ of its sub-tasks', () async {
    final cubit = TasksCubit();
    final loaded = await cubit.stream.firstWhere((s) => !s.isLoading);
    expect(loaded.error, isNull);
    expect(loaded.majorTasks, hasLength(32));
    expect(loaded.canProceed, isFalse);

    final subs = await cubit.getSubTasks(1);
    cubit.selectSubTasks(1, [subs.first]);
    expect(cubit.state.canProceed, isFalse); // only 1 selected

    cubit.selectSubTasks(1, subs.take(2).toList());
    expect(cubit.state.canProceed, isTrue);

    cubit.removeSubTask(1, subs.first.id);
    expect(cubit.state.canProceed, isFalse); // chip X dropped it below 2

    cubit.selectSubTasks(1, subs.take(3).toList());
    cubit.saveToDraft();
    expect(ReportDraft.instance.majorTaskId, 1);
    expect(ReportDraft.instance.subTaskIds, subs.take(3).map((s) => s.id));
    await cubit.close();
  });

  test('restores an in-progress draft on load', () async {
    // The two obstacle sub-tasks of Site Handover (major 4).
    final obstacles = (await TaskDao().getSubTasksByMajor(4))
        .where((s) => s.requiresComment)
        .map((s) => s.id)
        .toList();
    expect(obstacles, hasLength(2));
    ReportDraft.instance
      ..majorTaskId = 4
      ..subTaskIds.addAll(obstacles);

    final cubit = TasksCubit();
    final loaded = await cubit.stream.firstWhere((s) => !s.isLoading);
    expect(loaded.selectedMajorTaskId, 4);
    expect(loaded.selectedForCurrent.map((s) => s.id), obstacles);
    expect(loaded.canProceed, isTrue);
    await cubit.close();
  });
}
