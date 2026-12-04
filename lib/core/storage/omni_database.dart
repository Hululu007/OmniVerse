import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../models/media_channel.dart';
import '../models/progress.dart';
import '../models/source_config.dart';
import '../models/work.dart';

/// OmniVerse 跨平台 SQLite 数据库（移动端原生 sqflite + Windows/Linux FFI）
class OmniDatabase {
  OmniDatabase._();
  static final OmniDatabase instance = OmniDatabase._();

  static bool _ffiInitialized = false;
  static Database? _database;

  /// 在桌面端初始化 SQLite FFI（单元测试也可调用）
  static void ensureInitialized() {
    if (_ffiInitialized) return;
    if (Platform.isWindows || Platform.isLinux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    _ffiInitialized = true;
  }

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _open();
    return _database!;
  }

  Future<Database> _open() async {
    ensureInitialized();
    final String dbDir;
    if (Platform.isWindows || Platform.isLinux) {
      final supportDir = await getApplicationSupportDirectory();
      dbDir = supportDir.path;
    } else {
      dbDir = await getDatabasesPath();
    }
    final dbPath = p.join(dbDir, 'omniverse.db');
    return openDatabase(
      dbPath,
      version: 1,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await createSchema(db);
      },
    );
  }

  /// 建表逻辑独立暴露，便于单元测试使用内存数据库验证完整 Schema
  static Future<void> createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE works (
        id TEXT PRIMARY KEY,
        channel TEXT NOT NULL,
        title TEXT NOT NULL,
        originalTitle TEXT,
        posterUrl TEXT,
        backdropUrl TEXT,
        summary TEXT,
        year INTEGER,
        tmdbId TEXT,
        bangumiId TEXT,
        tags TEXT,
        publicRating REAL DEFAULT 0.0,
        personalRating REAL DEFAULT 0.0,
        status TEXT DEFAULT 'none',
        isMetadataLocked INTEGER DEFAULT 0,
        updatedAtMs INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE work_sources (
        id TEXT PRIMARY KEY,
        workId TEXT NOT NULL REFERENCES works(id) ON DELETE CASCADE,
        sourceId TEXT NOT NULL,
        remoteKey TEXT NOT NULL,
        isPreferred INTEGER DEFAULT 0,
        latestEpisodeLabel TEXT,
        updatedAtMs INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE progress (
        workId TEXT PRIMARY KEY REFERENCES works(id) ON DELETE CASCADE,
        episodeIndex INTEGER DEFAULT 0,
        episodeLabel TEXT,
        positionSec INTEGER DEFAULT 0,
        durationSec INTEGER DEFAULT 0,
        pageIndex INTEGER DEFAULT 0,
        scrollOffset REAL DEFAULT 0.0,
        updatedAtMs INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE cross_links (
        fromWorkId TEXT NOT NULL,
        toWorkId TEXT NOT NULL,
        relation TEXT DEFAULT '同系列',
        PRIMARY KEY (fromWorkId, toWorkId)
      )
    ''');

    await db.execute('''
      CREATE TABLE sources (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        name TEXT NOT NULL,
        channels TEXT NOT NULL,
        configJson TEXT NOT NULL,
        enabled INTEGER DEFAULT 1,
        sortOrder INTEGER DEFAULT 0,
        repoUrl TEXT,
        version TEXT,
        updatedAtMs INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE downloads (
        id TEXT PRIMARY KEY,
        workId TEXT NOT NULL,
        channel TEXT NOT NULL,
        title TEXT NOT NULL,
        episodeLabel TEXT,
        status TEXT NOT NULL,
        totalUnits INTEGER DEFAULT 0,
        completedUnits INTEGER DEFAULT 0,
        localPath TEXT NOT NULL,
        errorMessage TEXT,
        createdAtMs INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE bookmarks (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        url TEXT NOT NULL,
        siteKey TEXT,
        folder TEXT,
        notes TEXT,
        createdAtMs INTEGER NOT NULL
      )
    ''');
  }

  // ---- Works CRUD ----

  Future<void> upsertWork(Work work) async {
    final db = await database;
    await db.insert(
      'works',
      work.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Work>> listWorks({
    MediaChannel? channel,
    WorkStatus? status,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final whereArgs = <Object?>[];
    if (channel != null) {
      whereParts.add('channel = ?');
      whereArgs.add(channel.key);
    }
    if (status != null) {
      whereParts.add('status = ?');
      whereArgs.add(status.key);
    }
    final rows = await db.query(
      'works',
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'updatedAtMs DESC',
    );
    return rows.map(Work.fromDbMap).toList();
  }

  Future<void> deleteWork(String workId) async {
    final db = await database;
    await db.delete('works', where: 'id = ?', whereArgs: [workId]);
  }

  // ---- WorkSourceBinding CRUD（官方源 / 规则源链接绑定）----

  Future<void> upsertWorkSource(WorkSourceBinding binding) async {
    final db = await database;
    await db.insert(
      'work_sources',
      binding.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<WorkSourceBinding>> listWorkSources(String workId) async {
    final db = await database;
    final rows = await db.query(
      'work_sources',
      where: 'workId = ?',
      whereArgs: [workId],
      orderBy: 'isPreferred DESC, updatedAtMs DESC',
    );
    return rows.map(WorkSourceBinding.fromDbMap).toList();
  }

  // ---- Progress CRUD ----

  Future<void> upsertProgress(MediaProgress progress) async {
    final db = await database;
    await db.insert(
      'progress',
      progress.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<MediaProgress?> getProgress(String workId) async {
    final db = await database;
    final rows = await db.query(
      'progress',
      where: 'workId = ?',
      whereArgs: [workId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return MediaProgress.fromDbMap(rows.first);
  }

  Future<List<MediaProgress>> listProgress() async {
    final db = await database;
    final rows = await db.query('progress', orderBy: 'updatedAtMs DESC');
    return rows.map(MediaProgress.fromDbMap).toList();
  }

  // ---- CrossLink CRUD ----

  Future<void> upsertCrossLink(CrossLink link) async {
    final db = await database;
    await db.insert(
      'cross_links',
      link.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<CrossLink>> listCrossLinks(String workId) async {
    final db = await database;
    final rows = await db.query(
      'cross_links',
      where: 'fromWorkId = ? OR toWorkId = ?',
      whereArgs: [workId, workId],
    );
    return rows.map(CrossLink.fromDbMap).toList();
  }

  // ---- Sources CRUD ----

  Future<void> upsertSource(SourceConfig source) async {
    final db = await database;
    await db.insert(
      'sources',
      source.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<SourceConfig>> listSources() async {
    final db = await database;
    final rows =
        await db.query('sources', orderBy: 'sortOrder ASC, updatedAtMs DESC');
    return rows.map(SourceConfig.fromDbMap).toList();
  }

  Future<void> deleteSource(String id) async {
    final db = await database;
    await db.delete('sources', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Downloads CRUD（M3U8 离线缓存任务）----

  Future<void> upsertDownload(DownloadRecord record) async {
    final db = await database;
    await db.insert(
      'downloads',
      record.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<DownloadRecord>> listDownloads() async {
    final db = await database;
    final rows = await db.query('downloads', orderBy: 'createdAtMs DESC');
    return rows.map(DownloadRecord.fromDbMap).toList();
  }

  Future<DownloadRecord?> getDownload(String id) async {
    final db = await database;
    final rows = await db.query(
      'downloads',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return DownloadRecord.fromDbMap(rows.first);
  }

  Future<void> deleteDownload(String id) async {
    final db = await database;
    await db.delete('downloads', where: 'id = ?', whereArgs: [id]);
  }
}
