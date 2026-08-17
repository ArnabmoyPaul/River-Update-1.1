import 'package:sqflite/sqflite.dart';

import '../../models/task.dart';
import '../database/app_database.dart';

class TaskDao {
  Future<Database> get _db => AppDatabase.instance.database;

  Future<List<MajorTask>> getAllMajorTasks() async {
    final db = await _db;
    final rows = await db.query('major_tasks', orderBy: 'display_order');
    return rows.map(MajorTask.fromMap).toList();
  }

  Future<List<SubTask>> getSubTasksByMajor(int majorTaskId) async {
    final db = await _db;
    final rows = await db.query('sub_tasks',
        where: 'major_task_id = ?',
        whereArgs: [majorTaskId],
        orderBy: 'display_order');
    return rows.map(SubTask.fromMap).toList();
  }

  /// majorTaskId → how many sub-tasks exist. Majors absent from the map
  /// have none.
  Future<Map<int, int>> getSubTaskCounts() async {
    final db = await _db;
    final rows = await db.rawQuery(
        'SELECT major_task_id, COUNT(*) AS n FROM sub_tasks GROUP BY major_task_id');
    return {for (final r in rows) r['major_task_id'] as int: r['n'] as int};
  }

  /// Replace the cached task master data after a server refresh.
  Future<void> replaceAll(
      List<MajorTask> majorTasks, List<SubTask> subTasks) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.delete('major_tasks'); // cascades to sub_tasks
      final batch = txn.batch();
      for (final t in majorTasks) {
        batch.insert('major_tasks', t.toMap());
      }
      for (final t in subTasks) {
        batch.insert('sub_tasks', t.toMap());
      }
      await batch.commit(noResult: true);
    });
  }
}
