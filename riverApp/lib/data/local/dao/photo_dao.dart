import 'package:sqflite/sqflite.dart';

import '../../models/photo.dart';
import '../database/app_database.dart';

class PhotoDao {
  Future<Database> get _db => AppDatabase.instance.database;

  Future<void> upsert(Photo photo) async {
    final db = await _db;
    await db.insert('photos', photo.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<Photo>> getByReport(String reportUuid) async {
    final db = await _db;
    final rows = await db.query('photos',
        where: 'report_uuid = ?', whereArgs: [reportUuid], orderBy: 'timestamp');
    return rows.map(Photo.fromMap).toList();
  }

  Future<void> markUploaded(String id, String uploadedUrl) async {
    final db = await _db;
    await db.update(
      'photos',
      {'is_uploaded': 1, 'uploaded_url': uploadedUrl},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> delete(String id) async {
    final db = await _db;
    await db.delete('photos', where: 'id = ?', whereArgs: [id]);
  }
}
