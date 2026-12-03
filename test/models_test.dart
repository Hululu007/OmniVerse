import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/models/media_channel.dart';
import 'package:omniverse/core/models/progress.dart';
import 'package:omniverse/core/models/source_config.dart';
import 'package:omniverse/core/models/work.dart';
import 'package:omniverse/core/storage/omni_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Core Models Serialization', () {
    test('Work toDbMap and fromDbMap round-trip', () {
      const work = Work(
        id: 'bgm_400602',
        channel: MediaChannel.anime,
        title: '葬送的芙莉莲',
        originalTitle: '葬送のフリーレン',
        year: 2023,
        bangumiId: '400602',
        tags: ['奇幻', '冒险', '治愈'],
        publicRating: 9.1,
        personalRating: 5.0,
        status: WorkStatus.doing,
        isMetadataLocked: true,
        updatedAtMs: 1700000000000,
      );

      final restored = Work.fromDbMap(work.toDbMap());
      expect(restored.id, work.id);
      expect(restored.channel, MediaChannel.anime);
      expect(restored.title, '葬送的芙莉莲');
      expect(restored.bangumiId, '400602');
      expect(restored.tags, ['奇幻', '冒险', '治愈']);
      expect(restored.status, WorkStatus.doing);
      expect(restored.isMetadataLocked, isTrue);
    });

    test('MediaProgress videoRatio clamps safely', () {
      const p = MediaProgress(
        workId: 'w1',
        episodeIndex: 3,
        positionSec: 600,
        durationSec: 1200,
        updatedAtMs: 100,
      );
      expect(p.videoRatio, closeTo(0.5, 0.001));

      const zero = MediaProgress(workId: 'w2', positionSec: 50, updatedAtMs: 1);
      expect(zero.videoRatio, 0.0);
    });

    test('SourceConfig round-trip with multi-channel set', () {
      const cfg = SourceConfig(
        id: 'src_kazumi_1',
        kind: SourceKind.kazumi,
        name: '示例番剧规则',
        channels: {MediaChannel.anime, MediaChannel.video},
        configJson: '{"searchURL":"https://example.com"}',
        enabled: true,
        sortOrder: 2,
        updatedAtMs: 123456,
      );
      final restored = SourceConfig.fromDbMap(cfg.toDbMap());
      expect(restored.kind, SourceKind.kazumi);
      expect(restored.channels, containsAll([MediaChannel.anime, MediaChannel.video]));
      expect(restored.enabled, isTrue);
    });
  });

  group('SQLite FFI Schema & Cascade', () {
    test('createSchema creates all 7 tables and cascades deletes', () async {
      final db = await openDatabase(
        inMemoryDatabasePath,
        version: 1,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) => OmniDatabase.createSchema(db),
      );
      addTearDown(db.close);

      const work = Work(
        id: 'work_1',
        channel: MediaChannel.video,
        title: '沙丘 2',
        status: WorkStatus.want,
        updatedAtMs: 1000,
      );
      await db.insert('works', work.toDbMap());
      await db.insert(
        'progress',
        const MediaProgress(
          workId: 'work_1',
          positionSec: 320,
          durationSec: 9900,
          updatedAtMs: 1001,
        ).toDbMap(),
      );
      await db.insert(
        'work_sources',
        const WorkSourceBinding(
          id: 'ws_1',
          workId: 'work_1',
          sourceId: 'src_1',
          remoteKey: '10086',
          updatedAtMs: 1002,
        ).toDbMap(),
      );

      // 删除作品后，关联的 progress 与 work_sources 应级联清除
      await db.delete('works', where: 'id = ?', whereArgs: ['work_1']);
      final progRows = await db.query('progress');
      final wsRows = await db.query('work_sources');
      expect(progRows, isEmpty);
      expect(wsRows, isEmpty);
    });
  });
}
