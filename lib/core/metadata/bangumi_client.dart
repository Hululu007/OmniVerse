import 'package:dio/dio.dart';
import '../models/media_channel.dart';
import '../models/work.dart';

/// Bangumi（番组计划）同 IP 关联条目
class BangumiRelation {
  final Work work;
  final String relation; // 如：书籍 / 动画 / 续集 / 前传 / 衍生

  const BangumiRelation({
    required this.work,
    required this.relation,
  });
}

/// Bangumi 每日新番放送分组
class BangumiCalendarDay {
  final int weekdayId; // 1=周一 .. 7=周日
  final String weekdayCn;
  final List<Work> items;

  const BangumiCalendarDay({
    required this.weekdayId,
    required this.weekdayCn,
    required this.items,
  });
}

/// Bangumi 开放 API 客户端（无需 API Key，开箱即用）
class BangumiClient {
  static final Dio _dio = Dio(
    BaseOptions(
      baseUrl: 'https://api.bgm.tv',
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 12),
      headers: const {
        'User-Agent': 'OmniVerse/0.1 (https://github.com/tao1801050815-debug/OmniVerse)',
        'Accept': 'application/json',
      },
    ),
  );

  /// 拉取当季每日新番放送表（周一至周日）
  static Future<List<BangumiCalendarDay>> fetchCalendar() async {
    final resp = await _dio.get<dynamic>('/calendar');
    final data = resp.data;
    if (data is! List) return const [];

    final now = DateTime.now().millisecondsSinceEpoch;
    final days = <BangumiCalendarDay>[];
    for (final rawDay in data) {
      if (rawDay is! Map) continue;
      final weekday = rawDay['weekday'] as Map? ?? const {};
      final id = (weekday['id'] as num?)?.toInt() ?? 1;
      final cn = (weekday['cn'] ?? '星期$id').toString();
      final rawItems = rawDay['items'] as List? ?? const [];

      final works = <Work>[];
      for (final rawItem in rawItems) {
        if (rawItem is! Map) continue;
        works.add(_parseCalendarItem(rawItem, now));
      }
      days.add(BangumiCalendarDay(weekdayId: id, weekdayCn: cn, items: works));
    }
    return days;
  }

  /// 搜索 Bangumi 条目（支持动漫、漫画/轻小说、三次元剧集）
  static Future<List<Work>> searchSubjects(
    String keyword, {
    MediaChannel? channel,
    int limit = 20,
  }) async {
    final q = keyword.trim();
    if (q.isEmpty) return const [];

    final List<int> types = switch (channel) {
      MediaChannel.anime => [2],
      MediaChannel.comic || MediaChannel.novel => [1],
      MediaChannel.video => [6],
      null => [2, 1, 6],
    };

    final resp = await _dio.post<dynamic>(
      '/v0/search/subjects',
      queryParameters: {'limit': limit, 'offset': 0},
      data: {
        'keyword': q,
        'sort': 'match',
        'filter': {'type': types},
      },
    );

    final body = resp.data;
    if (body is! Map || body['data'] is! List) return const [];
    final now = DateTime.now().millisecondsSinceEpoch;
    return (body['data'] as List)
        .whereType<Map>()
        .map((m) => _parseV0Subject(m, now, hintChannel: channel))
        .toList();
  }

  /// 获取条目完整详情（补全简介、标签、年份等）
  static Future<Work?> fetchSubjectDetail(String bangumiId) async {
    final resp = await _dio.get<dynamic>('/v0/subjects/$bangumiId');
    final data = resp.data;
    if (data is! Map) return null;
    return _parseV0Subject(data, DateTime.now().millisecondsSinceEpoch);
  }

  /// 获取同 IP 关联作品（核心跨媒介互跳数据源：动画 ↔ 漫画 ↔ 轻小说 ↔ 剧场版）
  static Future<List<BangumiRelation>> fetchRelations(String bangumiId) async {
    final resp = await _dio.get<dynamic>('/v0/subjects/$bangumiId/relations');
    final data = resp.data;
    if (data is! List) return const [];

    final now = DateTime.now().millisecondsSinceEpoch;
    final results = <BangumiRelation>[];
    for (final raw in data) {
      if (raw is! Map) continue;
      final type = (raw['type'] as num?)?.toInt() ?? 2;
      // 只保留 书籍(1)、动画(2)、三次元(6)，过滤音乐/游戏
      if (type != 1 && type != 2 && type != 6) continue;

      final id = (raw['id'] ?? '').toString();
      if (id.isEmpty) continue;
      final nameCn = (raw['name_cn'] ?? '').toString().trim();
      final nameOrig = (raw['name'] ?? '').toString().trim();
      final relation = (raw['relation'] ?? '相关作品').toString();
      final images = raw['images'] as Map?;
      final poster = _pickImage(images);

      final channel = _inferChannel(
        type: type,
        title: '$nameCn $nameOrig $relation',
      );

      results.add(
        BangumiRelation(
          relation: relation,
          work: Work(
            id: 'bgm_$id',
            channel: channel,
            title: nameCn.isNotEmpty ? nameCn : nameOrig,
            originalTitle: nameOrig.isNotEmpty ? nameOrig : null,
            posterUrl: poster,
            backdropUrl: poster,
            bangumiId: id,
            tags: [relation, channel.label],
            updatedAtMs: now,
          ),
        ),
      );
    }
    return results;
  }

  static Work _parseCalendarItem(Map raw, int now) {
    final id = (raw['id'] ?? '').toString();
    final nameCn = (raw['name_cn'] ?? '').toString().trim();
    final nameOrig = (raw['name'] ?? '').toString().trim();
    final ratingMap = raw['rating'] as Map?;
    final score = (ratingMap?['score'] as num?)?.toDouble() ?? 0.0;
    final airDate = (raw['air_date'] ?? '').toString();
    final year = airDate.length >= 4 ? int.tryParse(airDate.substring(0, 4)) : null;
    final poster = _pickImage(raw['images'] as Map?);

    return Work(
      id: 'bgm_$id',
      channel: MediaChannel.anime,
      title: nameCn.isNotEmpty ? nameCn : nameOrig,
      originalTitle: nameOrig.isNotEmpty ? nameOrig : null,
      posterUrl: poster,
      backdropUrl: poster,
      summary: (raw['summary'] ?? '').toString().trim(),
      year: year,
      bangumiId: id,
      tags: const ['新番放送', 'Bangumi'],
      publicRating: score,
      updatedAtMs: now,
    );
  }

  static Work _parseV0Subject(
    Map raw,
    int now, {
    MediaChannel? hintChannel,
  }) {
    final id = (raw['id'] ?? '').toString();
    final type = (raw['type'] as num?)?.toInt() ?? 2;
    final nameCn = (raw['name_cn'] ?? '').toString().trim();
    final nameOrig = (raw['name'] ?? '').toString().trim();
    final ratingMap = raw['rating'] as Map?;
    final score = (ratingMap?['score'] as num?)?.toDouble() ?? 0.0;
    final dateStr = (raw['date'] ?? '').toString();
    final year = dateStr.length >= 4 ? int.tryParse(dateStr.substring(0, 4)) : null;
    final poster = _pickImage(raw['images'] as Map?);
    final rawTags = raw['tags'] as List? ?? const [];
    final tags = rawTags
        .whereType<Map>()
        .take(6)
        .map((t) => (t['name'] ?? '').toString())
        .where((s) => s.isNotEmpty)
        .toList();

    final channel = hintChannel ??
        _inferChannel(
          type: type,
          title: '$nameCn $nameOrig ${tags.join(" ")}',
        );

    return Work(
      id: 'bgm_$id',
      channel: channel,
      title: nameCn.isNotEmpty ? nameCn : nameOrig,
      originalTitle: nameOrig.isNotEmpty ? nameOrig : null,
      posterUrl: poster,
      backdropUrl: poster,
      summary: (raw['summary'] ?? '').toString().trim(),
      year: year,
      bangumiId: id,
      tags: tags,
      publicRating: score,
      updatedAtMs: now,
    );
  }

  static MediaChannel _inferChannel({
    required int type,
    required String title,
  }) {
    if (type == 2) return MediaChannel.anime;
    if (type == 6) return MediaChannel.video;
    if (type == 1) {
      final lower = title.toLowerCase();
      if (lower.contains('轻小说') ||
          lower.contains('小说') ||
          lower.contains('novel') ||
          lower.contains('文库')) {
        return MediaChannel.novel;
      }
      return MediaChannel.comic;
    }
    return MediaChannel.anime;
  }

  static String? _pickImage(Map? images) {
    if (images == null) return null;
    for (final key in ['large', 'common', 'medium', 'small']) {
      final val = images[key]?.toString().trim();
      if (val != null && val.isNotEmpty) {
        return val.startsWith('http://')
            ? val.replaceFirst('http://', 'https://')
            : val;
      }
    }
    return null;
  }
}
