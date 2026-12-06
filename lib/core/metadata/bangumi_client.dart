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
        'User-Agent':
            'OmniVerse/0.1 (https://github.com/tao1801050815-debug/OmniVerse)',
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

    final types = _typesFor(channel);

    final resp = await _dio.post<dynamic>(
      '/v0/search/subjects',
      queryParameters: {'limit': limit, 'offset': 0},
      data: {
        'keyword': q,
        'sort': 'match',
        'filter': {'type': types},
      },
    );

    return parseSubjectListPayload(resp.data, hintChannel: channel);
  }

  /// 按标签检索（调用 `/v0/search/subjects` 的 `filter.tag`）。
  ///
  /// [tag] 为 Bangumi 题材标签（如「奇幻」「治愈」「科幻」），
  /// [channel] 限定条目类型，[limit] 为返回上限。
  static Future<List<Work>> searchByTag(
    String tag, {
    MediaChannel? channel,
    int limit = 24,
  }) async {
    final normalizedTag = tag.trim();
    if (normalizedTag.isEmpty) return const [];

    final resp = await _dio.post<dynamic>(
      '/v0/search/subjects',
      queryParameters: {'limit': limit <= 0 ? 24 : limit, 'offset': 0},
      data: {
        'keyword': '',
        'sort': 'heat',
        'filter': {
          'tag': [normalizedTag],
          'type': _typesFor(channel),
        },
      },
    );
    return parseSubjectListPayload(resp.data, hintChannel: channel);
  }

  /// 首页「近期热播新片」推荐（不再推送老番 / 旧作）。
  ///
  /// - 动漫：当季每日放送（`/calendar`）+ 近 1 年高热度新番（`sort: heat`）
  /// - 漫画 / 小说：近 2 年高热新作
  /// - 影视：近 1 年高热剧集
  ///
  /// 任一数据源失败都会安全降级，最终按年份、评分去重排序后截取 [limit]。
  static Future<List<Work>> fetchRecentHotWorks({
    required MediaChannel channel,
    int limit = 20,
  }) async {
    final safeLimit = limit <= 0 ? 20 : limit;

    if (channel == MediaChannel.anime) {
      final collected = <Work>[];
      try {
        final days = await fetchCalendar();
        for (final day in days) {
          collected.addAll(day.items);
        }
      } catch (_) {}

      try {
        collected.addAll(
          await _searchRecentSubjects(
            type: 2,
            yearsBack: 1,
            limit: safeLimit * 2,
            channel: channel,
          ),
        );
      } catch (_) {}

      return _recentSorted(
        collected,
        channel: channel,
        maxAgeYears: 1,
        limit: safeLimit,
      );
    }

    final type = channel == MediaChannel.video ? 6 : 1;
    final yearsBack = channel == MediaChannel.video ? 1 : 2;
    final collected = <Work>[];
    try {
      collected.addAll(
        await _searchRecentSubjects(
          type: type,
          yearsBack: yearsBack,
          limit: safeLimit * 2,
          channel: channel,
        ),
      );
    } catch (_) {}

    return _recentSorted(
      collected,
      channel: channel,
      maxAgeYears: yearsBack,
      limit: safeLimit,
    );
  }

  static List<int> _typesFor(MediaChannel? channel) {
    return switch (channel) {
      MediaChannel.anime => [2],
      MediaChannel.comic || MediaChannel.novel => [1],
      MediaChannel.video => [6],
      null => [2, 1, 6],
    };
  }

  /// 按放送日期区间 + 热度检索，规避老番 / 旧作。
  static Future<List<Work>> _searchRecentSubjects({
    required int type,
    required int yearsBack,
    required int limit,
    required MediaChannel channel,
  }) async {
    final now = DateTime.now();
    final from = DateTime(now.year - yearsBack);
    final to = DateTime(now.year + 1);
    final filters = {
      'type': [type],
      'air_date': ['>=${_dateOnly(from)}', '<${_dateOnly(to)}'],
    };

    for (final sort in const ['heat', 'rank']) {
      try {
        final resp = await _dio.post<dynamic>(
          '/v0/search/subjects',
          queryParameters: {'limit': limit, 'offset': 0},
          data: {
            'keyword': '',
            'sort': sort,
            'filter': filters,
          },
        );
        final works = parseSubjectListPayload(resp.data, hintChannel: channel);
        if (works.isNotEmpty) return works;
      } catch (_) {
        // heat 排序不可用时继续尝试 rank，全部失败则交由调用方降级
      }
    }
    return const [];
  }

  static List<Work> _recentSorted(
    List<Work> works, {
    required MediaChannel channel,
    required int maxAgeYears,
    required int limit,
  }) {
    final minYear = DateTime.now().year - maxAgeYears;
    final byId = <String, Work>{};
    for (final work in works) {
      if (work.channel != channel) continue;
      if (work.year != null && work.year! < minYear) continue;
      final key =
          work.bangumiId?.isNotEmpty == true ? work.bangumiId! : work.id;
      byId.putIfAbsent(key, () => work);
    }

    final sorted = byId.values.toList()
      ..sort((a, b) {
        final yearCompare = (b.year ?? 0).compareTo(a.year ?? 0);
        if (yearCompare != 0) return yearCompare;
        final ratingCompare = b.publicRating.compareTo(a.publicRating);
        if (ratingCompare != 0) return ratingCompare;
        return a.title.compareTo(b.title);
      });
    return sorted.take(limit).toList();
  }

  static String _dateOnly(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }

  /// 获取条目完整详情（补全简介、标签、年份等）
  static Future<Work?> fetchSubjectDetail(String bangumiId) async {
    final resp = await _dio.get<dynamic>('/v0/subjects/$bangumiId');
    final data = resp.data;
    if (data is! Map) return null;
    return parseSubjectJson(data);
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
    final year =
        airDate.length >= 4 ? int.tryParse(airDate.substring(0, 4)) : null;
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
      tags: _tagsWithFallback(raw, const ['新番放送', 'Bangumi']),
      publicRating: score,
      updatedAtMs: now,
    );
  }

  /// 解析 Bangumi `/v0/search/subjects` 响应体（纯函数，便于离线单测）。
  static List<Work> parseSubjectListPayload(
    dynamic body, {
    MediaChannel? hintChannel,
    int? nowMs,
  }) {
    if (body is! Map || body['data'] is! List) return const [];
    final timestamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return (body['data'] as List)
        .whereType<Map>()
        .map(
          (m) => parseSubjectJson(
            m,
            hintChannel: hintChannel,
            nowMs: timestamp,
          ),
        )
        .whereType<Work>()
        .toList();
  }

  /// 解析单个 Bangumi Subject JSON（纯函数，便于离线单测）。
  ///
  /// [hintChannel] 用于锁定频道；[nowMs] 便于测试时固定 `updatedAtMs`。
  static Work? parseSubjectJson(
    Map raw, {
    MediaChannel? hintChannel,
    int? nowMs,
  }) {
    final id = (raw['id'] ?? '').toString();
    if (id.isEmpty) return null;
    final type = (raw['type'] as num?)?.toInt() ?? 2;
    final nameCn = (raw['name_cn'] ?? '').toString().trim();
    final nameOrig = (raw['name'] ?? '').toString().trim();
    final ratingMap = raw['rating'] as Map?;
    final score = (ratingMap?['score'] as num?)?.toDouble() ?? 0.0;
    final dateStr = (raw['date'] ?? '').toString();
    final year =
        dateStr.length >= 4 ? int.tryParse(dateStr.substring(0, 4)) : null;
    final poster = _pickImage(raw['images'] as Map?);
    final tags = extractTagsFromSubjectJson(raw);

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
      updatedAtMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 从 Bangumi Subject JSON 提取真实高权重题材标签。
  ///
  /// - 按 `tags[].count` 降序取前 [limit] 个（默认 8 个）；
  /// - 过滤纯年份 / 纯数字 / 超长噪声标签；
  /// - 同时保留 `meta_tags`（去重后最多额外 4 个）。
  static List<String> extractTagsFromSubjectJson(
    Map raw, {
    int limit = 8,
  }) {
    final maxPrimary = limit <= 0 ? 8 : limit;
    final results = <String>[];
    final seen = <String>{};

    bool add(dynamic rawTag) {
      final tag =
          (rawTag is Map ? (rawTag['name'] ?? '') : rawTag).toString().trim();
      if (!_isMeaningfulTag(tag)) return false;
      if (!seen.add(tag.toLowerCase())) return false;
      results.add(tag);
      return true;
    }

    final rawTags = raw['tags'];
    if (rawTags is List) {
      final candidates = rawTags.whereType<Map>().toList()
        ..sort((a, b) {
          final countA = (a['count'] as num?)?.toInt() ?? 0;
          final countB = (b['count'] as num?)?.toInt() ?? 0;
          return countB.compareTo(countA);
        });
      for (final entry in candidates) {
        add(entry);
        if (results.length >= maxPrimary) break;
      }
    } else if (rawTags is String) {
      for (final part in rawTags.split(RegExp(r'[,，/]'))) {
        add(part);
        if (results.length >= maxPrimary) break;
      }
    }

    final metaTags = raw['meta_tags'];
    if (metaTags is List) {
      var extra = 0;
      for (final entry in metaTags) {
        if (add(entry)) extra++;
        if (extra >= 4) break;
      }
    }
    return results;
  }

  static List<String> _tagsWithFallback(Map raw, List<String> fallback) {
    final tags = extractTagsFromSubjectJson(raw);
    return tags.isEmpty ? fallback : tags;
  }

  static bool _isMeaningfulTag(String tag) {
    if (tag.isEmpty) return false;
    if (tag.runes.length > 16) return false;
    // 纯数字 / 纯年份 / 日期型元数据不是题材标签
    if (RegExp(r'^\d{1,4}$').hasMatch(tag)) return false;
    if (RegExp(r'^(19|20)\d{2}[-/.]?\d{0,2}[-/.]?\d{0,2}$').hasMatch(tag)) {
      return false;
    }
    return true;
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
