import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/progress.dart';
import '../models/source_config.dart';
import '../models/work.dart';
import '../storage/omni_database.dart';
import '../storage/settings_repository.dart';

/// 云同步结果
class CloudSyncResult {
  final bool success;
  final String message;
  final int worksCount;
  final int progressCount;
  final int sourcesCount;
  final String? resolvedGistId;

  const CloudSyncResult({
    required this.success,
    required this.message,
    this.worksCount = 0,
    this.progressCount = 0,
    this.sourcesCount = 0,
    this.resolvedGistId,
  });
}

/// 云端同步载荷：**显式白名单**，绝不携带任何 API 凭证、Token、密码哈希或 Cookie。
class CloudSyncPayload {
  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final int exportedAtMs;
  final List<Map<String, dynamic>> works;
  final List<Map<String, dynamic>> progress;
  final List<Map<String, dynamic>> sources;
  final List<String> ruleRepos;
  final String anime4kMode;
  final bool autoCheckUpdate;

  const CloudSyncPayload({
    required this.schemaVersion,
    required this.exportedAtMs,
    required this.works,
    required this.progress,
    required this.sources,
    required this.ruleRepos,
    required this.anime4kMode,
    required this.autoCheckUpdate,
  });

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'exportedAtMs': exportedAtMs,
        'works': works,
        'progress': progress,
        'sources': sources,
        'ruleRepos': ruleRepos,
        'anime4kMode': anime4kMode,
        'autoCheckUpdate': autoCheckUpdate,
      };

  String toJsonString() => jsonEncode(toJson());

  factory CloudSyncPayload.fromJson(Map<String, dynamic> json) {
    List<Map<String, dynamic>> parseList(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }

    final rawRepos = json['ruleRepos'];
    final repos = <String>[];
    if (rawRepos is List) {
      for (final item in rawRepos) {
        final url = (item ?? '').toString().trim();
        if (url.isEmpty || repos.contains(url)) continue;
        repos.add(url);
      }
    }

    return CloudSyncPayload(
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ??
          currentSchemaVersion,
      exportedAtMs: (json['exportedAtMs'] as num?)?.toInt() ?? 0,
      works: parseList(json['works']),
      progress: parseList(json['progress']),
      sources: parseList(json['sources']),
      ruleRepos: repos,
      anime4kMode: (json['anime4kMode'] ?? 'off').toString(),
      autoCheckUpdate: json['autoCheckUpdate'] as bool? ?? true,
    );
  }
}

/// GitHub Gist 多端云同步服务
class CloudSyncService {
  CloudSyncService._();

  static final CloudSyncService instance = CloudSyncService._();

  static const String syncFileName = 'omniverse_sync.json';

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 25),
      followRedirects: true,
    ),
  );

  /// 纯白名单打包：只序列化非敏感字段。
  ///
  /// 刻意排除：`tmdbReadToken`、`dandanAppId`、`dandanAppSecret`、`aiApiKey`、
  /// `syncGistToken`、`appLockPinHash`、任何 Cookie 以及源的 `configJson`
  /// （规则源配置可能内嵌鉴权信息）。
  static CloudSyncPayload buildSafePayload({
    required List<Work> works,
    required List<MediaProgress> progress,
    required List<SourceConfig> sources,
    List<String> ruleRepos = const [],
    String anime4kMode = 'off',
    bool autoCheckUpdate = true,
    int? exportedAtMs,
  }) {
    final workMaps = <Map<String, dynamic>>[];
    for (final work in works) {
      workMaps.add({
        'id': work.id,
        'channel': work.channel.key,
        'title': work.title,
        'originalTitle': work.originalTitle,
        'posterUrl': work.posterUrl,
        'backdropUrl': work.backdropUrl,
        'summary': work.summary,
        'year': work.year,
        'tmdbId': work.tmdbId,
        'bangumiId': work.bangumiId,
        'tags': jsonEncode(work.tags),
        'publicRating': work.publicRating,
        'personalRating': work.personalRating,
        'status': work.status.key,
        'isMetadataLocked': work.isMetadataLocked ? 1 : 0,
        'updatedAtMs': work.updatedAtMs,
      });
    }

    final progressMaps = <Map<String, dynamic>>[];
    for (final item in progress) {
      progressMaps.add({
        'workId': item.workId,
        'episodeIndex': item.episodeIndex,
        'episodeLabel': item.episodeLabel,
        'positionSec': item.positionSec,
        'durationSec': item.durationSec,
        'pageIndex': item.pageIndex,
        'scrollOffset': item.scrollOffset,
        'updatedAtMs': item.updatedAtMs,
      });
    }

    final sourceMaps = <Map<String, dynamic>>[];
    for (final source in sources) {
      sourceMaps.add({
        'id': source.id,
        'kind': source.kind.key,
        'name': source.name,
        'channels': jsonEncode(source.channels.map((e) => e.key).toList()),
        'enabled': source.enabled ? 1 : 0,
        'sortOrder': source.sortOrder,
        'version': source.version,
        'updatedAtMs': source.updatedAtMs,
      });
    }

    return CloudSyncPayload(
      schemaVersion: CloudSyncPayload.currentSchemaVersion,
      exportedAtMs: exportedAtMs ?? DateTime.now().millisecondsSinceEpoch,
      works: workMaps,
      progress: progressMaps,
      sources: sourceMaps,
      ruleRepos: List<String>.unmodifiable(ruleRepos),
      anime4kMode: anime4kMode,
      autoCheckUpdate: autoCheckUpdate,
    );
  }

  static List<Work> worksFromPayload(CloudSyncPayload payload) {
    final result = <Work>[];
    for (final raw in payload.works) {
      try {
        result.add(Work.fromDbMap(Map<String, Object?>.from(raw)));
      } catch (_) {}
    }
    return result;
  }

  static List<MediaProgress> progressFromPayload(CloudSyncPayload payload) {
    final result = <MediaProgress>[];
    for (final raw in payload.progress) {
      try {
        result.add(MediaProgress.fromDbMap(Map<String, Object?>.from(raw)));
      } catch (_) {}
    }
    return result;
  }

  static List<SourceConfig> sourcesFromPayload(CloudSyncPayload payload) {
    final result = <SourceConfig>[];
    for (final raw in payload.sources) {
      try {
        final map = Map<String, Object?>.from(raw);
        map['configJson'] = map['configJson'] ?? '{}';
        result.add(SourceConfig.fromDbMap(map));
      } catch (_) {}
    }
    return result;
  }

  /// 按 `updatedAtMs` 合并作品（新者优先，空字段互补）
  static List<Work> mergeWorks(List<Work> local, List<Work> remote) {
    final map = <String, Work>{for (final work in local) work.id: work};
    for (final r in remote) {
      final l = map[r.id];
      if (l == null) {
        map[r.id] = r;
        continue;
      }
      final newer = r.updatedAtMs > l.updatedAtMs ? r : l;
      final older = identical(newer, r) ? l : r;
      map[r.id] = newer.copyWith(
        posterUrl: (newer.posterUrl ?? '').isEmpty ? older.posterUrl : null,
        backdropUrl: (newer.backdropUrl ?? '').isEmpty ? older.backdropUrl : null,
        summary: (newer.summary ?? '').isEmpty ? older.summary : null,
        tmdbId: (newer.tmdbId ?? '').isEmpty ? older.tmdbId : null,
        bangumiId: (newer.bangumiId ?? '').isEmpty ? older.bangumiId : null,
        personalRating:
            newer.personalRating > 0 ? null : older.personalRating,
        tags: newer.tags.isEmpty ? older.tags : null,
      );
    }
    final merged = map.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return merged;
  }

  /// 按 `updatedAtMs` 合并进度；同时间戳取更靠后的播放/阅读位置
  static List<MediaProgress> mergeProgress(
    List<MediaProgress> local,
    List<MediaProgress> remote,
  ) {
    final map = <String, MediaProgress>{
      for (final item in local) item.workId: item,
    };
    for (final r in remote) {
      final l = map[r.workId];
      if (l == null) {
        map[r.workId] = r;
        continue;
      }
      if (r.updatedAtMs > l.updatedAtMs) {
        map[r.workId] = r;
        continue;
      }
      if (r.updatedAtMs < l.updatedAtMs) continue;
      map[r.workId] = l.copyWith(
        episodeIndex:
            r.episodeIndex > l.episodeIndex ? r.episodeIndex : null,
        positionSec: r.positionSec > l.positionSec ? r.positionSec : null,
        durationSec: r.durationSec > l.durationSec ? r.durationSec : null,
        pageIndex: r.pageIndex > l.pageIndex ? r.pageIndex : null,
        scrollOffset:
            r.scrollOffset > l.scrollOffset ? r.scrollOffset : null,
      );
    }
    return map.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
  }

  /// 按 `updatedAtMs` 合并源；远端配置为空时保留本机 configJson
  static List<SourceConfig> mergeSources(
    List<SourceConfig> local,
    List<SourceConfig> remote,
  ) {
    final map = <String, SourceConfig>{
      for (final source in local) source.id: source,
    };
    for (final r in remote) {
      final l = map[r.id];
      if (l == null) {
        map[r.id] = r;
        continue;
      }
      final newer = r.updatedAtMs > l.updatedAtMs ? r : l;
      final older = identical(newer, r) ? l : r;
      map[r.id] = newer.copyWith(
        configJson: newer.configJson.trim().isEmpty ||
                newer.configJson.trim() == '{}'
            ? older.configJson
            : null,
      );
    }
    return map.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
  }

  static List<String> mergeRuleRepos(List<String> local, List<String> remote) {
    final result = <String>[];
    for (final url in [...local, ...remote]) {
      final trimmed = url.trim();
      if (trimmed.isEmpty || result.contains(trimmed)) continue;
      result.add(trimmed);
    }
    return result;
  }

  /// 导出当前本机数据为安全载荷
  Future<CloudSyncPayload> exportLocalPayload({
    required OmniSettings settings,
  }) async {
    final works = await OmniDatabase.instance.listWorks();
    final progress = await OmniDatabase.instance.listProgress();
    final sources = await OmniDatabase.instance.listSources();
    return buildSafePayload(
      works: works,
      progress: progress,
      sources: sources,
      ruleRepos: settings.ruleRepos,
      anime4kMode: settings.anime4kMode,
      autoCheckUpdate: settings.autoCheckUpdate,
    );
  }

  /// 新建或更新私有 Gist（文件名固定为 `omniverse_sync.json`）
  Future<CloudSyncResult> pushToGist({
    required String token,
    String? gistId,
    required CloudSyncPayload payload,
  }) async {
    final trimmedToken = token.trim();
    if (trimmedToken.isEmpty) {
      return const CloudSyncResult(
        success: false,
        message: '请先填写 GitHub Token（仅需 gist 权限）',
      );
    }
    final headers = _headers(trimmedToken);
    final content = payload.toJsonString();

    try {
      var resolvedId = (gistId ?? '').trim();
      if (resolvedId.isEmpty) {
        final resp = await _dio.post<Map<String, dynamic>>(
          'https://api.github.com/gists',
          options: Options(headers: headers),
          data: {
            'description': 'OmniVerse 多端云同步数据（不含任何凭证）',
            'public': false,
            'files': {
              syncFileName: {'content': content},
            },
          },
        );
        resolvedId = (resp.data?['id'] ?? '').toString();
      } else {
        await _dio.patch<Map<String, dynamic>>(
          'https://api.github.com/gists/$resolvedId',
          options: Options(headers: headers),
          data: {
            'files': {
              syncFileName: {'content': content},
            },
          },
        );
      }

      return CloudSyncResult(
        success: true,
        message:
            '已备份到私有 Gist：作品 ${payload.works.length} 部 · 进度 ${payload.progress.length} 条 · 源 ${payload.sources.length} 个',
        worksCount: payload.works.length,
        progressCount: payload.progress.length,
        sourcesCount: payload.sources.length,
        resolvedGistId: resolvedId,
      );
    } on DioException catch (e) {
      return CloudSyncResult(
        success: false,
        message: _dioMessage(e),
      );
    } catch (e) {
      return CloudSyncResult(success: false, message: '云端备份异常：$e');
    }
  }

  /// 拉取云端快照并按时间戳合并入本地 SQLite 与规则仓库
  Future<CloudSyncResult> pullFromGist({
    required String token,
    required String gistId,
    SettingsRepository? settingsRepository,
  }) async {
    final trimmedToken = token.trim();
    final trimmedId = gistId.trim();
    if (trimmedToken.isEmpty || trimmedId.isEmpty) {
      return const CloudSyncResult(
        success: false,
        message: '请先填写 GitHub Token 与 Gist ID',
      );
    }

    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        'https://api.github.com/gists/$trimmedId',
        options: Options(headers: _headers(trimmedToken)),
      );
      final content = await _extractGistContent(
        resp.data,
        token: trimmedToken,
      );
      if (content == null || content.trim().isEmpty) {
        return const CloudSyncResult(
          success: false,
          message: '云端 Gist 中没有找到同步数据文件',
        );
      }

      final decoded = jsonDecode(content);
      if (decoded is! Map<String, dynamic>) {
        return const CloudSyncResult(
          success: false,
          message: '云端同步数据格式不正确',
        );
      }
      final payload = CloudSyncPayload.fromJson(decoded);

      final localWorks = await OmniDatabase.instance.listWorks();
      final localProgress = await OmniDatabase.instance.listProgress();
      final localSources = await OmniDatabase.instance.listSources();

      final mergedWorks = mergeWorks(localWorks, worksFromPayload(payload));
      final mergedProgress =
          mergeProgress(localProgress, progressFromPayload(payload));
      final mergedSources =
          mergeSources(localSources, sourcesFromPayload(payload));

      for (final work in mergedWorks) {
        await OmniDatabase.instance.upsertWork(work);
      }
      for (final item in mergedProgress) {
        await OmniDatabase.instance.upsertProgress(item);
      }
      for (final source in mergedSources) {
        await OmniDatabase.instance.upsertSource(source);
      }

      final repo = settingsRepository ?? SettingsRepository();
      final settings = await repo.load();
      final mergedRepos =
          mergeRuleRepos(settings.ruleRepos, payload.ruleRepos);
      await repo.save(
        settings.copyWith(
          ruleRepos: mergedRepos,
          anime4kMode: settings.anime4kMode == 'off'
              ? payload.anime4kMode
              : settings.anime4kMode,
          autoCheckUpdate: payload.autoCheckUpdate,
        ),
      );

      return CloudSyncResult(
        success: true,
        message:
            '已合并云端数据：作品 ${mergedWorks.length} 部 · 进度 ${mergedProgress.length} 条 · 源 ${mergedSources.length} 个',
        worksCount: mergedWorks.length,
        progressCount: mergedProgress.length,
        sourcesCount: mergedSources.length,
        resolvedGistId: trimmedId,
      );
    } on DioException catch (e) {
      return CloudSyncResult(success: false, message: _dioMessage(e));
    } catch (e) {
      return CloudSyncResult(success: false, message: '云端恢复异常：$e');
    }
  }

  Future<String?> _extractGistContent(
    Map<String, dynamic>? data, {
    required String token,
  }) async {
    if (data == null) return null;
    final files = data['files'];
    if (files is! Map || files[syncFileName] is! Map) return null;
    final file = files[syncFileName] as Map;
    if (file['truncated'] == true && file['raw_url'] != null) {
      final raw = await _dio.get<String>(
        file['raw_url'].toString(),
        options: Options(
          headers: {
            'Authorization': 'Bearer $token',
            'Accept': 'application/vnd.github.raw',
          },
          responseType: ResponseType.plain,
        ),
      );
      return raw.data;
    }
    return file['content']?.toString();
  }

  static Map<String, String> _headers(String token) => {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
      };

  static String _dioMessage(DioException e) {
    final code = e.response?.statusCode;
    if (code == 401 || code == 403) {
      return 'GitHub Token 无效或缺少 gist 权限，请检查后重试';
    }
    if (code == 404) {
      return '未找到对应的 Gist，请检查 Gist ID';
    }
    return 'GitHub 同步失败（HTTP ${code ?? '?'}）：${e.message ?? '网络异常'}';
  }
}
