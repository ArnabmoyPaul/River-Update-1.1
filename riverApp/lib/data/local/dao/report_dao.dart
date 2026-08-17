import 'package:sqflite/sqflite.dart';

import '../../models/report.dart';
import '../database/app_database.dart';

class ReportDao {
  Future<Database> get _db => AppDatabase.instance.database;

  /// Insert or fully replace a report and its sub-task links.
  Future<void> upsert(Report report) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.insert('reports', report.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.delete('report_sub_tasks',
          where: 'report_uuid = ?', whereArgs: [report.uuid]);
      for (final id in report.subTaskIds) {
        await txn.insert(
            'report_sub_tasks', {'report_uuid': report.uuid, 'sub_task_id': id});
      }
    });
  }

  /// Submitted but not yet synced — the send-to-server queue.
  Future<List<Report>> getPending() =>
      _getByStatus(ReportStatus.submitted.name);

  Future<List<Report>> _getByStatus(String status) async {
    final db = await _db;
    final rows = await db.query('reports',
        where: 'status = ?', whereArgs: [status], orderBy: 'created_at');
    return [
      for (final row in rows)
        Report.fromMap(row,
            subTaskIds: await _subTaskIds(db, row['uuid'] as String)),
    ];
  }

  Future<List<int>> _subTaskIds(Database db, String reportUuid) async {
    final rows = await db.query('report_sub_tasks',
        columns: ['sub_task_id'],
        where: 'report_uuid = ?',
        whereArgs: [reportUuid]);
    return [for (final r in rows) r['sub_task_id'] as int];
  }

  Future<void> markSynced(String uuid) async {
    final db = await _db;
    await db.update(
      'reports',
      {
        'status': ReportStatus.synced.name,
        'synced_at': DateTime.now().toIso8601String(),
      },
      where: 'uuid = ?',
      whereArgs: [uuid],
    );
  }

  /// Cascades to report_sub_tasks and photos.
  Future<void> delete(String uuid) async {
    final db = await _db;
    await db.delete('reports', where: 'uuid = ?', whereArgs: [uuid]);
  }
}
