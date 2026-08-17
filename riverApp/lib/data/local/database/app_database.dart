import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import 'seed_tasks.dart';

class AppDatabase {
  AppDatabase._();

  static final AppDatabase instance = AppDatabase._();

  /// Set to [inMemoryDatabasePath] in tests before first use.
  static String? overridePath;

  Database? _db;

  Future<Database> get database async => _db ??= await _open();

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  Future<Database> _open() async {
    final path =
        overridePath ?? join(await getDatabasesPath(), 'cmms_river.db');
    return openDatabase(
      path,
      version: 3, // v3: feed_cache for offline feed
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: _create,
      onUpgrade: _upgrade,
    );
  }

  Future<void> _upgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      // Task master data is server-owned reference data — drop and reseed.
      await db.execute('DROP TABLE IF EXISTS sub_tasks');
      await db.execute('DROP TABLE IF EXISTS major_tasks');
      await _createTaskTables(db);
      await _seedTasks(db);
    }
    if (oldVersion < 3) {
      await _createFeedCache(db);
    }
  }

  Future<void> _create(Database db, int version) async {
    await db.execute('''
      CREATE TABLE shelters(
        id INTEGER PRIMARY KEY,
        shelter_code TEXT UNIQUE NOT NULL,
        shelter_name TEXT,
        district TEXT,
        division TEXT,
        is_active INTEGER NOT NULL DEFAULT 1
      )''');
    await _createTaskTables(db);
    await db.execute('''
      CREATE TABLE reports(
        uuid TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        shelter_code TEXT NOT NULL,
        major_task_id INTEGER NOT NULL,
        comments TEXT,
        status TEXT NOT NULL DEFAULT 'draft',
        created_at TEXT NOT NULL,
        synced_at TEXT
      )''');
    await db.execute('''
      CREATE TABLE report_sub_tasks(
        report_uuid TEXT NOT NULL
          REFERENCES reports(uuid) ON DELETE CASCADE,
        sub_task_id INTEGER NOT NULL,
        PRIMARY KEY(report_uuid, sub_task_id)
      )''');
    await db.execute('''
      CREATE TABLE photos(
        id TEXT PRIMARY KEY,
        report_uuid TEXT NOT NULL
          REFERENCES reports(uuid) ON DELETE CASCADE,
        local_path TEXT NOT NULL,
        caption TEXT,
        latitude REAL,
        longitude REAL,
        timestamp TEXT NOT NULL,
        uploaded_url TEXT,
        is_uploaded INTEGER NOT NULL DEFAULT 0
      )''');
    await _createFeedCache(db);
    await _seedTasks(db);
    await _seedShelters(db);
  }

  Future<void> _createFeedCache(Database db) async {
    await db.execute('''
      CREATE TABLE feed_cache(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        report_uuid TEXT UNIQUE NOT NULL,
        json_data TEXT NOT NULL,
        cached_at TEXT NOT NULL
      )''');
  }

  Future<void> _createTaskTables(Database db) async {
    await db.execute('''
      CREATE TABLE major_tasks(
        id INTEGER PRIMARY KEY,
        task_name TEXT NOT NULL,
        task_code TEXT,
        display_order INTEGER NOT NULL DEFAULT 0
      )''');
    await db.execute('''
      CREATE TABLE sub_tasks(
        id INTEGER PRIMARY KEY,
        major_task_id INTEGER NOT NULL
          REFERENCES major_tasks(id) ON DELETE CASCADE,
        sub_task_name TEXT NOT NULL,
        sub_task_code TEXT,
        display_order INTEGER NOT NULL DEFAULT 0,
        requires_comment INTEGER NOT NULL DEFAULT 0
      )''');
  }

  /// Full task master data from the 24-06-2025 task document; ids match the
  /// MySQL seed (riverBackend/schema.sql) so synced reports reference the
  /// same rows.
  Future<void> _seedTasks(Database db) async {
    final batch = db.batch();
    for (final (id, name, _) in seedMajorTasks) {
      batch.insert(
          'major_tasks', {'id': id, 'task_name': name, 'display_order': id});
    }
    for (final (id, majorId, order, name, requiresComment) in seedSubTasks) {
      batch.insert('sub_tasks', {
        'id': id,
        'major_task_id': majorId,
        'sub_task_name': name,
        'display_order': order,
        'requires_comment': requiresComment ? 1 : 0,
      });
    }
    await batch.commit(noResult: true);
  }

  Future<void> _seedShelters(Database db) async {
    // ponytail: dev seed so screens work before the API exists; "Refresh
    // Data" server sync (Phase 6/7) replaces all of this.
    const shelterCodes = [
      'GOP-002', 'GOP-003', 'GOP-004', 'GOP-005', //
      'FEP292', 'FEP293', 'BP120', 'CTGP1201',
    ];
    final batch = db.batch();
    for (final (i, code) in shelterCodes.indexed) {
      batch.insert('shelters', {'id': i + 1, 'shelter_code': code});
    }
    await batch.commit(noResult: true);
  }
}
