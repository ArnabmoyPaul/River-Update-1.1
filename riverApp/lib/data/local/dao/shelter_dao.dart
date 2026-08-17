import 'package:sqflite/sqflite.dart';

import '../../models/shelter.dart';
import '../database/app_database.dart';

class ShelterDao {
  Future<Database> get _db => AppDatabase.instance.database;

  /// Cache shelters fetched from the server (insert or replace).
  Future<void> upsertAll(List<Shelter> shelters) async {
    final db = await _db;
    final batch = db.batch();
    for (final s in shelters) {
      batch.insert('shelters', s.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  /// Full sync from the server: stale local rows (old dev seeds, removed
  /// shelters) disappear. Callers must not pass an empty list.
  Future<void> replaceAll(List<Shelter> shelters) async {
    final db = await _db;
    final batch = db.batch()..delete('shelters');
    for (final s in shelters) {
      batch.insert('shelters', s.toMap());
    }
    await batch.commit(noResult: true);
  }

  Future<List<Shelter>> search(String query, {int limit = 50}) async {
    final db = await _db;
    final rows = await db.query(
      'shelters',
      where: '(shelter_code LIKE ? OR shelter_name LIKE ?) AND is_active = 1',
      whereArgs: ['%$query%', '%$query%'],
      orderBy: 'shelter_code',
      limit: limit,
    );
    return rows.map(Shelter.fromMap).toList();
  }

  Future<Shelter?> getByCode(String code) async {
    final db = await _db;
    final rows = await db
        .query('shelters', where: 'shelter_code = ?', whereArgs: [code]);
    return rows.isEmpty ? null : Shelter.fromMap(rows.first);
  }
}
