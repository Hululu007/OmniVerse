import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/models/media_channel.dart';
import 'package:omniverse/core/models/progress.dart';
import 'package:omniverse/core/models/source_config.dart';
import 'package:omniverse/core/models/work.dart';
import 'package:omniverse/core/services/cloud_sync_service.dart';

void main() {
  group('云同步白名单打包', () {
    test('导出 JSON 绝不含任何敏感字段名与真实值', () {
      const work = Work(
        id: 'work_1',
        channel: MediaChannel.video,
        title: '沙丘 2',
        originalTitle: 'Dune: Part Two',
        summary: '保罗·厄崔迪的复仇之路',
        year: 2024,
        tmdbId: '693134',
        tags: ['科幻', '冒险'],
        publicRating: 8.5,
        personalRating: 9.0,
        status: WorkStatus.done,
        updatedAtMs: 1700000000100,
      );

      const progress = MediaProgress(
        workId: 'work_1',
        episodeIndex: 2,
        episodeLabel: '第 3 集',
        positionSec: 1200,
        durationSec: 5400,
        updatedAtMs: 1700000000200,
      );

      const source = SourceConfig(
        id: 'src_1',
        kind: SourceKind.maccms,
        name: '示例聚合源',
        channels: {MediaChannel.video, MediaChannel.anime},
        // 规则源配置可能内嵌凭证与 Cookie，必须被白名单排除
        configJson:
            '{"tmdbReadToken":"tmdb-secret-value","dandanAppId":"dandan-id-value",'
            '"dandanAppSecret":"dandan-secret-value","aiApiKey":"sk-secret-value",'
            '"syncGistToken":"ghp-secret-value","appLockPinHash":"pin-hash-value",'
            '"cookie":"session=secret-cookie"}',
        enabled: true,
        sortOrder: 1,
        version: '1.0.0',
        updatedAtMs: 1700000000300,
      );

      final payload = CloudSyncService.buildSafePayload(
        works: const [work],
        progress: const [progress],
        sources: const [source],
        ruleRepos: const ['https://github.com/example/rules'],
        anime4kMode: 'hq',
        autoCheckUpdate: false,
        exportedAtMs: 1700000000400,
      );
      final json = payload.toJsonString();

      // 敏感字段名一律不得出现
      for (final key in const [
        'tmdbReadToken',
        'dandanAppId',
        'dandanAppSecret',
        'aiApiKey',
        'syncGistToken',
        'appLockPinHash',
        'cookie',
      ]) {
        expect(json.contains(key), isFalse, reason: '导出 JSON 不应包含字段 $key');
      }

      // 敏感值同样不得出现（含规则源 configJson 内嵌值）
      for (final value in const [
        'tmdb-secret-value',
        'dandan-id-value',
        'dandan-secret-value',
        'sk-secret-value',
        'ghp-secret-value',
        'pin-hash-value',
        'session=secret-cookie',
      ]) {
        expect(json.contains(value), isFalse, reason: '导出 JSON 不应包含值 $value');
      }

      // 白名单字段完整保留
      expect(payload.schemaVersion, CloudSyncPayload.currentSchemaVersion);
      expect(payload.exportedAtMs, 1700000000400);
      expect(payload.works.single['id'], 'work_1');
      expect(payload.works.single['title'], '沙丘 2');
      expect(payload.progress.single['positionSec'], 1200);
      expect(payload.sources.single['id'], 'src_1');
      expect(payload.sources.single.containsKey('configJson'), isFalse);
      expect(payload.ruleRepos, ['https://github.com/example/rules']);
      expect(payload.anime4kMode, 'hq');
      expect(payload.autoCheckUpdate, isFalse);
    });

    test('载荷 JSON 可往返解析', () {
      const work = Work(
        id: 'work_2',
        channel: MediaChannel.anime,
        title: '葬送的芙莉莲',
        tags: ['奇幻'],
        updatedAtMs: 100,
      );
      final payload = CloudSyncService.buildSafePayload(
        works: const [work],
        progress: const [],
        sources: const [],
        ruleRepos: const ['https://example.com/rules.json'],
        anime4kMode: 'fast',
      );

      final restored = CloudSyncPayload.fromJson(
        jsonDecode(payload.toJsonString()) as Map<String, dynamic>,
      );
      expect(restored.works.length, 1);
      expect(restored.works.single['channel'], 'anime');
      expect(restored.ruleRepos, ['https://example.com/rules.json']);
      expect(restored.anime4kMode, 'fast');

      final works = CloudSyncService.worksFromPayload(restored);
      expect(works.single.title, '葬送的芙莉莲');
      expect(works.single.tags, ['奇幻']);
    });
  });

  group('云同步合并逻辑', () {
    test('作品按 updatedAtMs 取新并互补空字段', () {
      const local = Work(
        id: 'w1',
        channel: MediaChannel.video,
        title: '本地旧标题',
        posterUrl: 'https://img.example.com/local.jpg',
        updatedAtMs: 100,
      );
      const remote = Work(
        id: 'w1',
        channel: MediaChannel.video,
        title: '云端新标题',
        summary: '云端简介',
        updatedAtMs: 200,
      );
      const localNewer = Work(
        id: 'w2',
        channel: MediaChannel.anime,
        title: '本地较新',
        updatedAtMs: 300,
      );
      const remoteOlder = Work(
        id: 'w2',
        channel: MediaChannel.anime,
        title: '云端较旧',
        updatedAtMs: 50,
      );

      final merged = CloudSyncService.mergeWorks(
        const [local, localNewer],
        const [remote, remoteOlder],
      );
      expect(merged.length, 2);

      final w1 = merged.firstWhere((w) => w.id == 'w1');
      expect(w1.title, '云端新标题');
      expect(w1.summary, '云端简介');
      expect(w1.posterUrl, 'https://img.example.com/local.jpg');

      final w2 = merged.firstWhere((w) => w.id == 'w2');
      expect(w2.title, '本地较新');
    });

    test('进度取时间戳较新，同时间戳取更靠后位置', () {
      const local = MediaProgress(
        workId: 'w1',
        episodeIndex: 1,
        positionSec: 300,
        updatedAtMs: 100,
      );
      const remoteNewer = MediaProgress(
        workId: 'w1',
        episodeIndex: 2,
        positionSec: 50,
        updatedAtMs: 200,
      );
      const remoteSameTime = MediaProgress(
        workId: 'w1',
        episodeIndex: 3,
        positionSec: 900,
        updatedAtMs: 100,
      );

      final merged = CloudSyncService.mergeProgress(
        const [local],
        const [remoteNewer],
      );
      expect(merged.single.episodeIndex, 2);
      expect(merged.single.positionSec, 50);

      final mergedSame = CloudSyncService.mergeProgress(
        const [local],
        const [remoteSameTime],
      );
      expect(mergedSame.single.episodeIndex, 3);
      expect(mergedSame.single.positionSec, 900);
    });

    test('源按 id 合并，空配置时保留本机 configJson', () {
      const local = SourceConfig(
        id: 'src_1',
        kind: SourceKind.maccms,
        name: '本机源',
        channels: {MediaChannel.video},
        configJson: '{"api":"https://local.example.com"}',
        updatedAtMs: 100,
      );
      const remote = SourceConfig(
        id: 'src_1',
        kind: SourceKind.maccms,
        name: '云端新名称',
        channels: {MediaChannel.video},
        configJson: '{}',
        updatedAtMs: 200,
      );

      final merged = CloudSyncService.mergeSources(
        const [local],
        const [remote],
      );
      expect(merged.single.name, '云端新名称');
      expect(merged.single.configJson, '{"api":"https://local.example.com"}');
    });

    test('规则仓库地址取并集去重', () {
      final merged = CloudSyncService.mergeRuleRepos(
        const ['https://a.example.com/rules.json', ''],
        const [
          'https://a.example.com/rules.json',
          'https://b.example.com/rules.json',
        ],
      );
      expect(merged, [
        'https://a.example.com/rules.json',
        'https://b.example.com/rules.json',
      ]);
    });
  });
}
