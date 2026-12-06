import 'dart:convert';
import 'package:dio/dio.dart';
import '../../models/media_channel.dart';
import '../source_adapter.dart';
import '../source_headers.dart';

/// 标准视频点播 JSON 接口适配器（v10 数据格式）
class MacCmsAdapter extends SourceAdapter {
  @override
  final String id;
  @override
  final String name;
  final String apiUrl;
  @override
  final Set<MediaChannel> channels;
  final Dio _dio;

  MacCmsAdapter({
    required this.id,
    required this.name,
    required this.apiUrl,
    this.channels = const {MediaChannel.video, MediaChannel.anime},
    Dio? dio,
  }) : _dio = dio ?? buildDefaultDio();

  /// 默认 Dio：带桌面浏览器 UA，避免部分接口站直接拒绝无 UA 请求
  static Dio buildDefaultDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 12),
        headers: const {'User-Agent': kDefaultDesktopUserAgent},
      ),
    );
  }

  @override
  SourceKind get kind => SourceKind.maccms;

  factory MacCmsAdapter.fromConfigJson({
    required String id,
    required String name,
    required String configJson,
    required Set<MediaChannel> channels,
  }) {
    final map = jsonDecode(configJson) as Map<String, dynamic>;
    return MacCmsAdapter(
      id: id,
      name: name,
      apiUrl: (map['apiUrl'] ?? map['api'] ?? '').toString().trim(),
      channels: channels,
    );
  }

  @override
  Future<List<SearchHit>> search(String keyword, {int page = 1}) async {
    if (apiUrl.isEmpty || keyword.trim().isEmpty) return const [];
    final baseUri = Uri.parse(apiUrl);
    // 合并接口地址上已有的查询参数，避免直接覆盖丢失固定参数（如 appid / token）
    final uri = baseUri.replace(
      queryParameters: {
        ...baseUri.queryParameters,
        'ac': 'detail',
        'wd': keyword.trim(),
        'pg': '$page',
      },
    );
    final resp = await _dio.getUri<dynamic>(
      uri,
      options: Options(responseType: ResponseType.plain),
    );
    return parseSearchPayload(
      resp.data.toString(),
      sourceId: id,
      defaultChannel: _preferredChannel,
    );
  }

  /// 拉取最新更新的热播剧集（`ac=detail&pg=N`，不携带 `wd`）。
  ///
  /// 用于未配置 TMDB Token 时首页「最新热播」推荐兜底。
  Future<List<SearchHit>> fetchLatest({int page = 1}) async {
    if (apiUrl.isEmpty) return const [];
    final baseUri = Uri.parse(apiUrl);
    final uri = baseUri.replace(
      queryParameters: {
        ...baseUri.queryParameters,
        'ac': 'detail',
        'pg': '${page <= 0 ? 1 : page}',
      },
    );
    final resp = await _dio.getUri<dynamic>(
      uri,
      options: Options(responseType: ResponseType.plain),
    );
    return parseSearchPayload(
      resp.data.toString(),
      sourceId: id,
      defaultChannel: _preferredChannel,
    );
  }

  MediaChannel get _preferredChannel {
    if (channels.isEmpty) return MediaChannel.video;
    return channels.contains(MediaChannel.video)
        ? MediaChannel.video
        : channels.first;
  }

  @override
  Future<SourceWorkDetail> detail(SearchHit hit) async {
    final baseUri = Uri.parse(apiUrl);
    final uri = baseUri.replace(
      queryParameters: {
        ...baseUri.queryParameters,
        'ac': 'detail',
        'ids': hit.remoteKey,
      },
    );
    final resp = await _dio.getUri<dynamic>(
      uri,
      options: Options(responseType: ResponseType.plain),
    );
    return parseDetailPayload(resp.data.toString(), hit: hit, sourceId: id);
  }

  /// 直链播放所需请求头：默认桌面浏览器 UA + 接口站点根地址 Referer
  Map<String, String> get streamHeaders {
    final headers = <String, String>{'User-Agent': kDefaultDesktopUserAgent};
    final referer = originRefererOf(apiUrl);
    if (referer != null) headers['Referer'] = referer;
    return headers;
  }

  @override
  Future<PlayableResource> resolve(EpisodeRef ep) async {
    final url = ep.remoteKey.trim();
    final lower = url.toLowerCase();
    final isDirectMedia = lower.contains('.m3u8') ||
        lower.contains('.mp4') ||
        lower.contains('.mkv') ||
        lower.contains('.flv');
    if (isDirectMedia) {
      return NativeStream(url: Uri.parse(url), headers: streamHeaders);
    }
    return TheaterPage(pageUrl: Uri.parse(url), siteKey: id);
  }

  /// 解析标准视频接口 JSON 搜索列表（纯函数，便于离线单测）
  static List<SearchHit> parseSearchPayload(
    String rawJson, {
    required String sourceId,
    MediaChannel defaultChannel = MediaChannel.video,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map || decoded['list'] is! List) return const [];
    final hits = <SearchHit>[];
    for (final item in decoded['list'] as List) {
      if (item is! Map) continue;
      final vodId = (item['vod_id'] ?? '').toString().trim();
      final title = (item['vod_name'] ?? '').toString().trim();
      if (vodId.isEmpty || title.isEmpty) continue;
      final typeName = (item['type_name'] ?? '').toString();
      final channel = typeName.contains('动漫') || typeName.contains('番剧')
          ? MediaChannel.anime
          : defaultChannel;
      final year = int.tryParse((item['vod_year'] ?? '').toString());
      hits.add(
        SearchHit(
          sourceId: sourceId,
          channel: channel,
          remoteKey: vodId,
          title: title,
          posterUrl: (item['vod_pic'] ?? '').toString().trim(),
          latestLabel: (item['vod_remarks'] ?? '').toString().trim(),
          year: year,
          tags: parseClassTags(typeName, item['vod_class']),
        ),
      );
    }
    return hits;
  }

  /// 从 `type_name` / `vod_class` 解析题材标签（逗号 / 斜杠 / 顿号分隔，去重）。
  static List<String> parseClassTags(String typeName, Object? vodClass) {
    final tags = <String>[];
    final seen = <String>{};

    void add(dynamic raw) {
      final text = (raw ?? '').toString();
      if (text.trim().isEmpty) return;
      for (final part in text.split(RegExp(r'[,，/、|]'))) {
        final tag = part.trim();
        if (tag.isEmpty) continue;
        if (!seen.add(tag.toLowerCase())) continue;
        tags.add(tag);
      }
    }

    add(typeName);
    add(vodClass);
    return tags;
  }

  /// 解析标准视频接口详情与多线路剧集（纯函数）
  static SourceWorkDetail parseDetailPayload(
    String rawJson, {
    required SearchHit hit,
    required String sourceId,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map ||
        decoded['list'] is! List ||
        (decoded['list'] as List).isEmpty) {
      return SourceWorkDetail(hit: hit);
    }
    final item = (decoded['list'] as List).first as Map;
    final playFrom = (item['vod_play_from'] ?? '').toString();
    final playUrl = (item['vod_play_url'] ?? '').toString();
    final roads = parsePlayRoads(
      vodPlayFrom: playFrom,
      vodPlayUrl: playUrl,
      sourceId: sourceId,
    );
    final rawContent =
        (item['vod_content'] ?? item['vod_blurb'] ?? '').toString();
    final cleanSummary = rawContent.replaceAll(RegExp(r'<[^>]*>'), '').trim();
    final rawTags = (item['vod_tag'] ?? item['vod_class'] ?? '').toString();
    final tags = rawTags
        .split(RegExp(r'[,，/]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    return SourceWorkDetail(
      hit: hit,
      summary: cleanSummary,
      tags: tags,
      roads: roads,
    );
  }

  /// 解析标准视频接口经典的 `$$$`（分线路）、`#`（分集）、`$`（名称与链接）格式
  static Map<String, List<EpisodeRef>> parsePlayRoads({
    required String vodPlayFrom,
    required String vodPlayUrl,
    required String sourceId,
  }) {
    if (vodPlayUrl.trim().isEmpty) return const {};
    final roadNames = vodPlayFrom.split(r'$$$');
    final roadBodies = vodPlayUrl.split(r'$$$');
    final directRoads = <String, List<EpisodeRef>>{};
    final otherRoads = <String, List<EpisodeRef>>{};

    for (var r = 0; r < roadBodies.length; r++) {
      final rawName = r < roadNames.length && roadNames[r].trim().isNotEmpty
          ? roadNames[r].trim()
          : '线路 ${r + 1}';
      final entries = roadBodies[r].split('#');
      final episodes = <EpisodeRef>[];
      var hasM3u8 = false;

      for (var i = 0; i < entries.length; i++) {
        final seg = entries[i].trim();
        if (seg.isEmpty) continue;
        final parts = seg.split(r'$');
        final epTitle = parts.length >= 2 && parts[0].trim().isNotEmpty
            ? parts[0].trim()
            : '第 ${i + 1} 集';
        final epUrl = parts.length >= 2
            ? parts.sublist(1).join(r'$').trim()
            : parts[0].trim();
        if (epUrl.isEmpty) continue;
        if (epUrl.toLowerCase().contains('.m3u8')) hasM3u8 = true;
        episodes.add(
          EpisodeRef(
            sourceId: sourceId,
            remoteKey: epUrl,
            title: epTitle,
            index: episodes.length,
            roadName: rawName,
          ),
        );
      }
      if (episodes.isNotEmpty) {
        if (hasM3u8) {
          directRoads[rawName] = episodes;
        } else {
          otherRoads[rawName] = episodes;
        }
      }
    }

    // 优先展示含直链 .m3u8 的线路
    return {...directRoads, ...otherRoads};
  }
}
