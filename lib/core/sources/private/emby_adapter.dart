import 'dart:convert';

import 'package:dio/dio.dart';

import '../../models/media_channel.dart';
import '../source_adapter.dart';

/// Emby / Jellyfin 私有媒体库配置
///
/// `serverUrl` 统一去掉尾部 `/`；`apiKey` 既可以是服务端生成的 API Key，
/// 也可以是 [EmbyAdapter.authenticateByName] 一键登录后拿到的 AccessToken。
/// 所有凭据只写入 `SourceConfig.configJson`，云同步白名单不会上传该字段。
class EmbySourceConfig {
  static const String serverTypeEmby = 'emby';
  static const String serverTypeJellyfin = 'jellyfin';

  final String serverUrl;
  final String apiKey;
  final String userId;
  final String serverType;

  const EmbySourceConfig({
    required this.serverUrl,
    this.apiKey = '',
    this.userId = '',
    this.serverType = serverTypeEmby,
  });

  bool get isJellyfin => serverType == serverTypeJellyfin;

  /// 面向用户的服务器类型文案
  String get displayName => isJellyfin ? 'Jellyfin' : 'Emby';

  factory EmbySourceConfig.fromJson(Map<String, dynamic> json) {
    return EmbySourceConfig(
      serverUrl: normalizeServerUrl((json['serverUrl'] ?? '').toString()),
      apiKey:
          (json['apiKey'] ?? json['accessToken'] ?? '').toString().trim(),
      userId: (json['userId'] ?? '').toString().trim(),
      serverType: normalizeServerType((json['serverType'] ?? '').toString()),
    );
  }

  Map<String, String> toJson() {
    return {
      'serverUrl': serverUrl,
      'serverType': serverType,
      if (apiKey.isNotEmpty) 'apiKey': apiKey,
      if (userId.isNotEmpty) 'userId': userId,
    };
  }

  /// 去掉首尾空白与尾部 `/`（`https://media.example.com/` -> `https://media.example.com`）
  static String normalizeServerUrl(String raw) {
    var url = raw.trim();
    while (url.length > 1 && url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  static String normalizeServerType(String raw) {
    return raw.trim().toLowerCase() == serverTypeJellyfin
        ? serverTypeJellyfin
        : serverTypeEmby;
  }
}

/// 账号密码登录结果
typedef EmbyAuthToken = ({String accessToken, String userId});

/// Emby / Jellyfin 私有媒体库适配器（纯 Dart，零新增原生插件）
class EmbyAdapter extends SourceAdapter {
  static const int _pageSize = 30;

  @override
  final String id;
  @override
  final String name;
  @override
  final Set<MediaChannel> channels;
  final EmbySourceConfig config;
  final Dio _dio;

  EmbyAdapter({
    required this.id,
    required this.name,
    required this.config,
    Set<MediaChannel>? channels,
    Dio? dio,
  })  : channels =
            channels ?? const {MediaChannel.video, MediaChannel.anime},
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 20),
              ),
            );

  factory EmbyAdapter.fromConfigJson({
    required String id,
    required String name,
    required String configJson,
    Set<MediaChannel>? channels,
    Dio? dio,
  }) {
    dynamic decoded;
    try {
      decoded = jsonDecode(configJson);
    } catch (_) {
      decoded = null;
    }
    final map =
        decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
    return EmbyAdapter(
      id: id,
      name: name,
      config: EmbySourceConfig.fromJson(map),
      channels: channels,
      dio: dio,
    );
  }

  @override
  SourceKind get kind => SourceKind.emby;

  /// 标准 Emby 客户端授权头（Jellyfin 同样兼容）
  static String authorizationHeader({String? accessToken}) {
    final buffer = StringBuffer(
      'MediaBrowser Client="OmniVerse", Device="OmniVerse", '
      'DeviceId="omniverse-client", Version="1.0.0"',
    );
    final token = accessToken?.trim() ?? '';
    if (token.isNotEmpty) {
      buffer.write(', Token="$token"');
    }
    return buffer.toString();
  }

  Map<String, String> get _headers => {
        'Accept': 'application/json',
        'X-Emby-Authorization': authorizationHeader(accessToken: config.apiKey),
        if (config.apiKey.isNotEmpty) 'X-Emby-Token': config.apiKey,
      };

  /// 账号密码一键登录：调用 `/Users/AuthenticateByName` 换取 AccessToken 与 userId
  static Future<EmbyAuthToken> authenticateByName({
    required String serverUrl,
    required String username,
    required String password,
    String serverType = EmbySourceConfig.serverTypeEmby,
    Dio? dio,
  }) async {
    final base = EmbySourceConfig.normalizeServerUrl(serverUrl);
    if (base.isEmpty) {
      throw const FormatException('请填写服务器地址');
    }
    final client = dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 12),
            receiveTimeout: const Duration(seconds: 20),
          ),
        );
    final ownsClient = dio == null;
    try {
      final response = await client.post<dynamic>(
        '$base/Users/AuthenticateByName',
        data: {
          'Username': username.trim(),
          'Pw': password,
        },
        options: Options(
          responseType: ResponseType.plain,
          headers: {
            'Accept': 'application/json',
            'Content-Type': 'application/json; charset=utf-8',
            'X-Emby-Authorization': authorizationHeader(),
          },
        ),
      );
      final decoded = jsonDecode(response.data.toString());
      if (decoded is! Map) {
        throw const FormatException('登录响应格式不正确');
      }
      final accessToken = (decoded['AccessToken'] ?? '').toString().trim();
      final user = decoded['User'];
      final userId =
          user is Map ? (user['Id'] ?? '').toString().trim() : '';
      if (accessToken.isEmpty || userId.isEmpty) {
        throw const FormatException('登录失败：未获取到 AccessToken 或用户 ID');
      }
      return (accessToken: accessToken, userId: userId);
    } finally {
      if (ownsClient) {
        client.close(force: true);
      }
    }
  }

  @override
  Future<List<SearchHit>> search(String keyword, {int page = 1}) async {
    final term = keyword.trim();
    if (term.isEmpty || config.serverUrl.isEmpty) return const [];
    final pageIndex = page < 1 ? 1 : page;
    final base = config.userId.isEmpty
        ? '${config.serverUrl}/Items'
        : '${config.serverUrl}/Users/${config.userId}/Items';
    final uri = Uri.parse(base).replace(
      queryParameters: {
        'SearchTerm': term,
        'Recursive': 'true',
        'IncludeItemTypes': 'Movie,Series',
        'Fields': 'Overview,ProductionYear,ImageTags,Genres',
        'Limit': '$_pageSize',
        'StartIndex': '${(pageIndex - 1) * _pageSize}',
        if (config.apiKey.isNotEmpty) 'api_key': config.apiKey,
      },
    );
    final response = await _dio.getUri<dynamic>(
      uri,
      options: Options(
        responseType: ResponseType.plain,
        headers: _headers,
      ),
    );
    return parseSearchJson(
      response.data.toString(),
      sourceId: id,
      serverUrl: config.serverUrl,
      apiKey: config.apiKey,
    );
  }

  @override
  Future<SourceWorkDetail> detail(SearchHit hit) async {
    final decoded = decodeRemoteKey(hit.remoteKey);
    if (decoded.type == 'series') {
      final uri = Uri.parse(
        '${config.serverUrl}/Shows/${decoded.itemId}/Episodes',
      ).replace(
        queryParameters: {
          if (config.userId.isNotEmpty) 'UserId': config.userId,
          'Fields': 'Overview,IndexNumber,ParentIndexNumber',
          'SortBy': 'ParentIndexNumber,IndexNumber,SortName',
          if (config.apiKey.isNotEmpty) 'api_key': config.apiKey,
        },
      );
      final response = await _dio.getUri<dynamic>(
        uri,
        options: Options(
          responseType: ResponseType.plain,
          headers: _headers,
        ),
      );
      final roads = parseEpisodesJson(
        response.data.toString(),
        sourceId: id,
      );
      return SourceWorkDetail(hit: hit, roads: roads);
    }

    // Movie（或无法判定类型的单集）直接作为原盘直连线路
    return SourceWorkDetail(
      hit: hit,
      tags: const ['原盘直连'],
      roads: {
        '原盘直连': [
          EpisodeRef(
            sourceId: id,
            remoteKey: encodeRemoteKey('episode', decoded.itemId),
            title: hit.title,
            index: 0,
            roadName: '原盘直连',
          ),
        ],
      },
    );
  }

  @override
  Future<PlayableResource> resolve(EpisodeRef ep) async {
    final itemId = extractItemId(ep.remoteKey);
    if (itemId.isEmpty) {
      throw const FormatException('缺少媒体条目 ID');
    }
    return NativeStream(
      url: buildStreamUri(
        serverUrl: config.serverUrl,
        itemId: itemId,
        apiKey: config.apiKey,
      ),
      headers: {
        'X-Emby-Authorization': authorizationHeader(accessToken: config.apiKey),
        if (config.apiKey.isNotEmpty) 'X-Emby-Token': config.apiKey,
      },
    );
  }

  /// 直链地址：`/Videos/<itemId>/stream?static=true&api_key=...`
  static Uri buildStreamUri({
    required String serverUrl,
    required String itemId,
    String apiKey = '',
  }) {
    final base = EmbySourceConfig.normalizeServerUrl(serverUrl);
    return Uri.parse('$base/Videos/${itemId.trim()}/stream').replace(
      queryParameters: {
        'static': 'true',
        if (apiKey.trim().isNotEmpty) 'api_key': apiKey.trim(),
      },
    );
  }

  /// 搜索结果 remoteKey 编码：`movie:<id>` / `series:<id>` / `episode:<id>`
  static String encodeRemoteKey(String type, String itemId) {
    return '${type.trim().toLowerCase()}:${itemId.trim()}';
  }

  static ({String type, String itemId}) decodeRemoteKey(String remoteKey) {
    final raw = remoteKey.trim();
    final split = raw.indexOf(':');
    if (split > 0) {
      final type = raw.substring(0, split).toLowerCase();
      if (type == 'movie' || type == 'series' || type == 'episode') {
        return (type: type, itemId: raw.substring(split + 1));
      }
    }
    return (type: 'movie', itemId: raw);
  }

  static String extractItemId(String remoteKey) => decodeRemoteKey(remoteKey).itemId;

  /// 解析 `/Users/<id>/Items` 或 `/Items` 的搜索响应（纯函数，便于离线单测）
  static List<SearchHit> parseSearchJson(
    String rawJson, {
    required String sourceId,
    String serverUrl = '',
    String apiKey = '',
  }) {
    dynamic decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      return const [];
    }
    if (decoded is! Map) return const [];
    final items = decoded['Items'];
    if (items is! List) return const [];

    final hits = <SearchHit>[];
    for (final item in items) {
      if (item is! Map) continue;
      final itemId = (item['Id'] ?? '').toString().trim();
      final title = (item['Name'] ?? '').toString().trim();
      if (itemId.isEmpty || title.isEmpty) continue;

      final rawType = (item['Type'] ?? 'Movie').toString().trim().toLowerCase();
      final type = rawType == 'series' ? 'series' : 'movie';
      final genres = _stringList(item['Genres']);
      final channel = _looksAnime(genres) ? MediaChannel.anime : MediaChannel.video;
      final year = int.tryParse((item['ProductionYear'] ?? '').toString());

      hits.add(
        SearchHit(
          sourceId: sourceId,
          channel: channel,
          remoteKey: encodeRemoteKey(type, itemId),
          title: title,
          posterUrl: buildPosterUrl(
            serverUrl: serverUrl,
            itemId: itemId,
            apiKey: apiKey,
          ),
          latestLabel: type == 'series' ? '剧集' : '电影',
          year: year,
        ),
      );
    }
    return hits;
  }

  /// 封面地址：`/Items/<id>/Images/Primary?maxWidth=480&api_key=...`
  static String? buildPosterUrl({
    required String serverUrl,
    required String itemId,
    String apiKey = '',
  }) {
    final base = EmbySourceConfig.normalizeServerUrl(serverUrl);
    if (base.isEmpty || itemId.trim().isEmpty) return null;
    final width = 'maxWidth=480';
    final token = apiKey.trim();
    return token.isEmpty
        ? '$base/Items/${itemId.trim()}/Images/Primary?$width'
        : '$base/Items/${itemId.trim()}/Images/Primary?$width'
            '&api_key=${Uri.encodeQueryComponent(token)}';
  }

  /// 解析 `/Shows/<id>/Episodes` 响应并按季分组为多线路（纯函数）
  static Map<String, List<EpisodeRef>> parseEpisodesJson(
    String rawJson, {
    required String sourceId,
  }) {
    dynamic decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      return const {};
    }
    if (decoded is! Map) return const {};
    final items = decoded['Items'];
    if (items is! List) return const {};

    final grouped = <int?, List<Map<dynamic, dynamic>>>{};
    for (final item in items) {
      if (item is! Map) continue;
      final itemId = (item['Id'] ?? '').toString().trim();
      if (itemId.isEmpty) continue;
      final season = int.tryParse((item['ParentIndexNumber'] ?? '').toString());
      grouped.putIfAbsent(season, () => []).add(item);
    }
    if (grouped.isEmpty) return const {};

    final roads = <String, List<EpisodeRef>>{};
    final seasons = grouped.keys.whereType<int>().toList()..sort();
    for (final season in seasons) {
      final label = season <= 0 ? '特别篇' : '第 $season 季';
      roads[label] = _episodesOf(
        grouped[season]!,
        sourceId: sourceId,
        roadName: label,
      );
    }
    final unknown = grouped[null];
    if (unknown != null) {
      roads['正片'] = _episodesOf(
        unknown,
        sourceId: sourceId,
        roadName: '正片',
      );
    }
    roads.removeWhere((_, episodes) => episodes.isEmpty);
    return roads;
  }

  static List<EpisodeRef> _episodesOf(
    List<Map<dynamic, dynamic>> items, {
    required String sourceId,
    required String roadName,
  }) {
    final sorted = List<Map<dynamic, dynamic>>.from(items);
    sorted.sort((a, b) {
      final left = int.tryParse((a['IndexNumber'] ?? '').toString()) ?? 0;
      final right = int.tryParse((b['IndexNumber'] ?? '').toString()) ?? 0;
      return left.compareTo(right);
    });
    final episodes = <EpisodeRef>[];
    for (final item in sorted) {
      final itemId = (item['Id'] ?? '').toString().trim();
      if (itemId.isEmpty) continue;
      final number = int.tryParse((item['IndexNumber'] ?? '').toString());
      final title = (item['Name'] ?? '').toString().trim();
      episodes.add(
        EpisodeRef(
          sourceId: sourceId,
          remoteKey: encodeRemoteKey('episode', itemId),
          title: title.isEmpty
              ? '第 ${number ?? episodes.length + 1} 集'
              : title,
          index: episodes.length,
          roadName: roadName,
        ),
      );
    }
    return episodes;
  }

  static List<String> _stringList(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  static bool _looksAnime(List<String> genres) {
    const keywords = ['动画', '动漫', '番剧', 'anime', 'animation'];
    final haystack = genres.join(' ').toLowerCase();
    return keywords.any(haystack.contains);
  }
}
