import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../models/feed_item.dart';
import '../database/app_database.dart';

/// First feed page, cached for offline viewing. Whole-cache replace on every
/// successful refresh — no per-row invalidation to get wrong.
class FeedCacheDao {
  Future<Database> get _db => AppDatabase.instance.database;

  Future<void> replaceAll(List<FeedItem> items) async {
    final db = await _db;
    final now = DateTime.now().toIso8601String();
    final batch = db.batch()..delete('feed_cache');
    for (final item in items) {
      batch.insert('feed_cache', {
        'report_uuid': item.reportUuid,
        'json_data': jsonEncode(item.toJson()),
        'cached_at': now,
      });
    }
    await batch.commit(noResult: true);
  }

  Future<List<FeedItem>> getAll() async {
    final db = await _db;
    final rows = await db.query('feed_cache', orderBy: 'id');
    return [
      for (final row in rows)
        FeedItem.fromJson(
            jsonDecode(row['json_data'] as String) as Map<String, Object?>)
    ];
  }
}
