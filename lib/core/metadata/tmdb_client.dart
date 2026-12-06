import 'package:dio/dio.dart';
import '../models/media_channel.dart';
import '../models/work.dart';

/// TMDB v3/v4 元数据客户端（在设置页填写个人 Read Token 后自动激活影视海报墙）
class TmdbClient {
  static const String _posterBase = 'https://image.tmdb.org/t/p/w500';
  static const String _backdropBase = 'https://image.tmdb.org/t/p/w1280';

  /// TMDB 题材 ID → 中文题材名（覆盖电影 + 剧集常见题材）
  static const Map<int, String> genreNamesZh = {
    28: '动作',
    12: '冒险',
    16: '动画',
    35: '喜剧',
    80: '犯罪',
    99: '纪录片',
    18: '剧情',
    10751: '家庭',
    14: '奇幻',
    36: '历史',
    27: '恐怖',
    10402: '音乐',
    9648: '悬疑',
    10749: '爱情',
    878: '科幻',
    53: '惊悚',
    10752: '战争',
    37: '西部',
    // 剧集专属题材
    10759: '动作冒险',
    10765: '科幻奇幻',
    10762: '儿童',
    10763: '新闻',
    10764: '真人秀',
    10766: '肥皂剧',
    10767: '脱口秀',
    10768: '战争政治',
    10769: '国际',
    10770: '电视电影',
  };

  /// 英文题材别名 → ID（便于按英文标签反查）
  static const Map<String, int> _genreAliases = {
    'action': 28,
    'adventure': 12,
    'animation': 16,
    'comedy': 35,
    'crime': 80,
    'documentary': 99,
    'drama': 18,
    'family': 10751,
    'fantasy': 14,
    'history': 36,
    'horror': 27,
    'music': 10402,
    'mystery': 9648,
    'romance': 10749,
    'science fiction': 878,
    'sci-fi': 878,
    'thriller': 53,
    'war': 10752,
    'western': 37,
    'action & adventure': 10759,
    'sci-fi & fantasy': 10765,
  };

  static Dio _buildDio(String readToken) {
    return Dio(
      BaseOptions(
        baseUrl: 'https://api.themoviedb.org/3',
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 12),
        headers: {
          'Authorization': 'Bearer ${readToken.trim()}',
          'Accept': 'application/json',
        },
      ),
    );
  }

  /// 按中文 / 英文题材名反查 TMDB genre id（未命中返回 null）。
  static int? genreIdForTag(String tag) {
    final normalized = tag.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    for (final entry in genreNamesZh.entries) {
      if (entry.value.toLowerCase() == normalized) return entry.key;
    }
    return _genreAliases[normalized];
  }

  /// 把 `genre_ids`（或 `genres` 里的 id）映射为中文题材标签。
  static List<String> tagsFromGenreIds(dynamic rawIds) {
    if (rawIds is! List) return const [];
    final result = <String>[];
    final seen = <String>{};
    for (final raw in rawIds) {
      final id = raw is num ? raw.toInt() : int.tryParse(raw.toString());
      final name = id == null ? null : genreNamesZh[id];
      if (name != null && seen.add(name)) result.add(name);
    }
    return result;
  }

  /// 获取本周热门影视（电影 + 剧集）。
  ///
  /// 已强化为「近期热播」：`trending/all/week` + `tv/on_the_air`
  /// + `movie/now_playing` 三路合并，按热度去重排序，避免推荐老片。
  static Future<List<Work>> fetchTrending({
    required String readToken,
    int limit = 20,
  }) async {
    return fetchHotWorks(readToken: readToken, limit: limit);
  }

  /// 首页「最新热播」推荐：近期热播剧集 + 正在热映电影 + 本周全球热播。
  static Future<List<Work>> fetchHotWorks({
    required String readToken,
    int limit = 20,
  }) async {
    final token = readToken.trim();
    if (token.isEmpty) return const [];
    final dio = _buildDio(token);
    final payloads = await Future.wait<dynamic>([
      _safeGet(dio, '/trending/all/week'),
      _safeGet(dio, '/tv/on_the_air'),
      _safeGet(dio, '/movie/now_playing'),
    ]);

    final candidates = <_TmdbCandidate>[
      ..._parseCandidates(payloads[0]),
      ..._parseCandidates(payloads[1], defaultMediaType: 'tv'),
      ..._parseCandidates(payloads[2], defaultMediaType: 'movie'),
    ];
    return _mergeByPopularity(candidates, limit);
  }

  /// 搜索影视作品
  static Future<List<Work>> searchMulti({
    required String readToken,
    required String keyword,
  }) async {
    if (readToken.trim().isEmpty || keyword.trim().isEmpty) return const [];
    final dio = _buildDio(readToken);
    final payload = await _safeGet(
      dio,
      '/search/multi',
      extraQuery: {'query': keyword.trim()},
    );
    return parseListPayload(payload);
  }

  /// 按题材标签检索：反查 genre id 后调用 `/discover/tv` & `/discover/movie`。
  static Future<List<Work>> searchByGenreTag(
    String tag, {
    required String readToken,
    int limit = 20,
  }) async {
    final token = readToken.trim();
    final genreId = genreIdForTag(tag);
    if (token.isEmpty || genreId == null) return const [];

    final dio = _buildDio(token);
    final payloads = await Future.wait<dynamic>([
      _safeGet(
        dio,
        '/discover/tv',
        extraQuery: {
          'with_genres': '$genreId',
          'sort_by': 'popularity.desc',
          'include_adult': 'false',
        },
      ),
      _safeGet(
        dio,
        '/discover/movie',
        extraQuery: {
          'with_genres': '$genreId',
          'sort_by': 'popularity.desc',
          'include_adult': 'false',
        },
      ),
    ]);

    return _mergeByPopularity(
      <_TmdbCandidate>[
        ..._parseCandidates(payloads[0], defaultMediaType: 'tv'),
        ..._parseCandidates(payloads[1], defaultMediaType: 'movie'),
      ],
      limit,
    );
  }

  /// 解析 TMDB 列表 / 搜索响应体（纯函数，便于离线单测）。
  static List<Work> parseListPayload(
    dynamic body, {
    String? defaultMediaType,
  }) {
    return _parseCandidates(body, defaultMediaType: defaultMediaType)
        .map((candidate) => candidate.work)
        .toList();
  }

  static Future<dynamic> _safeGet(
    Dio dio,
    String path, {
    Map<String, dynamic>? extraQuery,
  }) async {
    try {
      final resp = await dio.get<dynamic>(
        path,
        queryParameters: {
          'language': 'zh-CN',
          ...?extraQuery,
        },
      );
      return resp.data;
    } catch (_) {
      return null;
    }
  }

  static List<_TmdbCandidate> _parseCandidates(
    dynamic body, {
    String? defaultMediaType,
  }) {
    if (body is! Map || body['results'] is! List) return const [];
    final now = DateTime.now().millisecondsSinceEpoch;
    final list = <_TmdbCandidate>[];

    for (final raw in body['results'] as List) {
      if (raw is! Map) continue;
      final mediaType =
          (raw['media_type'] ?? defaultMediaType ?? '').toString();
      if (mediaType != 'movie' && mediaType != 'tv') continue;

      final id = (raw['id'] ?? '').toString();
      if (id.isEmpty) continue;
      final title = (raw['title'] ?? raw['name'] ?? '').toString().trim();
      final orig = (raw['original_title'] ?? raw['original_name'] ?? '')
          .toString()
          .trim();
      final posterPath = (raw['poster_path'] ?? '').toString().trim();
      final backdropPath = (raw['backdrop_path'] ?? '').toString().trim();
      final dateStr =
          (raw['release_date'] ?? raw['first_air_date'] ?? '').toString();
      final year =
          dateStr.length >= 4 ? int.tryParse(dateStr.substring(0, 4)) : null;
      final score = (raw['vote_average'] as num?)?.toDouble() ?? 0.0;
      final popularity = (raw['popularity'] as num?)?.toDouble() ?? 0.0;
      final tags = _tagsOf(raw, mediaType: mediaType);

      list.add(
        _TmdbCandidate(
          popularity: popularity,
          work: Work(
            id: 'tmdb_${mediaType}_$id',
            channel: MediaChannel.video,
            title: title.isNotEmpty ? title : orig,
            originalTitle: orig.isNotEmpty ? orig : null,
            posterUrl: posterPath.isNotEmpty ? '$_posterBase$posterPath' : null,
            backdropUrl:
                backdropPath.isNotEmpty ? '$_backdropBase$backdropPath' : null,
            summary: (raw['overview'] ?? '').toString().trim(),
            year: year,
            tmdbId: '$mediaType:$id',
            tags: tags,
            publicRating: score,
            updatedAtMs: now,
          ),
        ),
      );
    }
    return list;
  }

  /// 完整题材标签：媒体类型 + `genre_ids` / `genres` 的中文映射。
  static List<String> _tagsOf(Map raw, {required String mediaType}) {
    final tags = <String>[mediaType == 'tv' ? '剧集' : '电影'];
    final seen = <String>{tags.first};

    void add(String tag) {
      final trimmed = tag.trim();
      if (trimmed.isEmpty || !seen.add(trimmed)) return;
      tags.add(trimmed);
    }

    for (final tag in tagsFromGenreIds(raw['genre_ids'])) {
      add(tag);
    }
    final genres = raw['genres'];
    if (genres is List) {
      for (final entry in genres) {
        if (entry is! Map) continue;
        final id = (entry['id'] as num?)?.toInt();
        final mapped = id == null ? null : genreNamesZh[id];
        final apiName = (entry['name'] ?? '').toString().trim();
        if (mapped != null) {
          add(mapped);
        } else if (apiName.isNotEmpty) {
          add(apiName);
        }
      }
    }
    return tags;
  }

  static List<Work> _mergeByPopularity(
    List<_TmdbCandidate> candidates,
    int limit,
  ) {
    final byId = <String, _TmdbCandidate>{};
    for (final candidate in candidates) {
      final existing = byId[candidate.work.id];
      if (existing == null || candidate.popularity > existing.popularity) {
        byId[candidate.work.id] = candidate;
      }
    }

    final sorted = byId.values.toList()
      ..sort((a, b) {
        final byPopularity = b.popularity.compareTo(a.popularity);
        if (byPopularity != 0) return byPopularity;
        return b.work.publicRating.compareTo(a.work.publicRating);
      });

    final safeLimit = limit <= 0 ? 20 : limit;
    return sorted.take(safeLimit).map((c) => c.work).toList();
  }
}

class _TmdbCandidate {
  final Work work;
  final double popularity;

  const _TmdbCandidate({required this.work, required this.popularity});
}
