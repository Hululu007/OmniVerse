import 'package:dio/dio.dart';
import '../models/media_channel.dart';
import '../models/work.dart';

/// TMDB v3/v4 元数据客户端（在设置页填写个人 Read Token 后自动激活影视海报墙）
class TmdbClient {
  static const String _posterBase = 'https://image.tmdb.org/t/p/w500';
  static const String _backdropBase = 'https://image.tmdb.org/t/p/w1280';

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

  /// 获取本周热门影视（电影 + 剧集）
  static Future<List<Work>> fetchTrending({
    required String readToken,
  }) async {
    if (readToken.trim().isEmpty) return const [];
    final dio = _buildDio(readToken);
    final resp = await dio.get<dynamic>(
      '/trending/all/week',
      queryParameters: const {'language': 'zh-CN'},
    );
    return _parseResults(resp.data);
  }

  /// 搜索影视作品
  static Future<List<Work>> searchMulti({
    required String readToken,
    required String keyword,
  }) async {
    if (readToken.trim().isEmpty || keyword.trim().isEmpty) return const [];
    final dio = _buildDio(readToken);
    final resp = await dio.get<dynamic>(
      '/search/multi',
      queryParameters: {'language': 'zh-CN', 'query': keyword.trim()},
    );
    return _parseResults(resp.data);
  }

  static List<Work> _parseResults(dynamic body) {
    if (body is! Map || body['results'] is! List) return const [];
    final now = DateTime.now().millisecondsSinceEpoch;
    final list = <Work>[];

    for (final raw in body['results'] as List) {
      if (raw is! Map) continue;
      final mediaType = (raw['media_type'] ?? 'movie').toString();
      if (mediaType != 'movie' && mediaType != 'tv') continue;

      final id = (raw['id'] ?? '').toString();
      if (id.isEmpty) continue;
      final title = (raw['title'] ?? raw['name'] ?? '').toString().trim();
      final orig =
          (raw['original_title'] ?? raw['original_name'] ?? '').toString().trim();
      final posterPath = (raw['poster_path'] ?? '').toString().trim();
      final backdropPath = (raw['backdrop_path'] ?? '').toString().trim();
      final dateStr =
          (raw['release_date'] ?? raw['first_air_date'] ?? '').toString();
      final year =
          dateStr.length >= 4 ? int.tryParse(dateStr.substring(0, 4)) : null;
      final score = (raw['vote_average'] as num?)?.toDouble() ?? 0.0;

      list.add(
        Work(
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
          tags: [mediaType == 'tv' ? '剧集' : '电影', 'TMDB'],
          publicRating: score,
          updatedAtMs: now,
        ),
      );
    }
    return list;
  }
}
