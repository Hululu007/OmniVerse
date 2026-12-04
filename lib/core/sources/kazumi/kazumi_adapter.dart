import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:xpath_selector_html_parser/xpath_selector_html_parser.dart';
import '../../models/media_channel.dart';
import '../source_adapter.dart';
import '../source_headers.dart';

/// 网页解析规则 JSON 数据模型（仅兼容社区开源规则数据格式，解析器为纯 Dart 自研）
class KazumiRule {
  final String name;
  final String baseURL;
  final String searchURL;
  final String searchList;
  final String searchName;
  final String searchResult;
  final String chapterRoads;
  final String chapterResult;
  final bool useWebview;
  final bool usePost;
  final String referer;
  final String userAgent;

  const KazumiRule({
    required this.name,
    required this.baseURL,
    required this.searchURL,
    required this.searchList,
    required this.searchName,
    required this.searchResult,
    required this.chapterRoads,
    required this.chapterResult,
    this.useWebview = true,
    this.usePost = false,
    this.referer = '',
    this.userAgent = '',
  });

  factory KazumiRule.fromJson(Map<String, dynamic> json) {
    return KazumiRule(
      name: (json['name'] ?? '未命名解析规则').toString().trim(),
      baseURL: (json['baseURL'] ?? '').toString().trim(),
      searchURL: (json['searchURL'] ?? '').toString().trim(),
      searchList: (json['searchList'] ?? '').toString().trim(),
      searchName: (json['searchName'] ?? '').toString().trim(),
      searchResult: (json['searchResult'] ?? '').toString().trim(),
      chapterRoads: (json['chapterRoads'] ?? '').toString().trim(),
      chapterResult: (json['chapterResult'] ?? '').toString().trim(),
      useWebview: json['useWebview'] as bool? ?? true,
      usePost: json['usePost'] as bool? ?? false,
      referer: (json['referer'] ?? '').toString().trim(),
      userAgent: (json['userAgent'] ?? '').toString().trim(),
    );
  }
}

/// 兼容网页解析规则格式的纯 Dart 番剧采集适配器
class KazumiAdapter extends SourceAdapter {
  @override
  final String id;
  final KazumiRule rule;
  final Dio _dio;

  KazumiAdapter({
    required this.id,
    required this.rule,
    Dio? dio,
  }) : _dio = dio ?? buildDefaultDio(rule);

  /// 默认 Dio：规则未声明 UA 时自动补桌面浏览器 UA，避免站点拒绝请求
  static Dio buildDefaultDio(KazumiRule rule) {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 12),
        headers: {
          'User-Agent': resolveUserAgent(rule.userAgent),
          if (rule.referer.isNotEmpty) 'Referer': rule.referer,
        },
      ),
    );
  }

  /// 实际生效的 User-Agent：规则声明优先，缺省为默认桌面浏览器 UA
  String get effectiveUserAgent => resolveUserAgent(rule.userAgent);

  factory KazumiAdapter.fromConfigJson({
    required String id,
    required String configJson,
  }) {
    final decoded = jsonDecode(configJson) as Map<String, dynamic>;
    return KazumiAdapter(id: id, rule: KazumiRule.fromJson(decoded));
  }

  @override
  String get name => rule.name;

  @override
  SourceKind get kind => SourceKind.kazumi;

  @override
  Set<MediaChannel> get channels => const {MediaChannel.anime};

  @override
  Future<List<SearchHit>> search(String keyword, {int page = 1}) async {
    final q = Uri.encodeComponent(keyword.trim());
    final targetUrl = rule.searchURL.replaceAll('@keyword', q);
    final Response<dynamic> resp;
    if (rule.usePost) {
      // POST 搜索：把 URL 上的 query 串拆下来作为表单体提交
      final queryIndex = targetUrl.indexOf('?');
      if (queryIndex >= 0) {
        final baseUrl = targetUrl.substring(0, queryIndex);
        final query = targetUrl.substring(queryIndex + 1);
        resp = await _dio.post<dynamic>(
          baseUrl,
          data: query,
          options: Options(
            responseType: ResponseType.plain,
            contentType: Headers.formUrlEncodedContentType,
          ),
        );
      } else {
        resp = await _dio.post<dynamic>(
          targetUrl,
          options: Options(responseType: ResponseType.plain),
        );
      }
    } else {
      resp = await _dio.get<dynamic>(
        targetUrl,
        options: Options(responseType: ResponseType.plain),
      );
    }
    return parseSearchHtml(
      resp.data.toString(),
      rule: rule,
      sourceId: id,
    );
  }

  @override
  Future<SourceWorkDetail> detail(SearchHit hit) async {
    final resp = await _dio.get<dynamic>(
      hit.remoteKey,
      options: Options(responseType: ResponseType.plain),
    );
    final roads = parseChapterRoadsHtml(
      resp.data.toString(),
      rule: rule,
      sourceId: id,
    );
    return SourceWorkDetail(hit: hit, roads: roads);
  }

  @override
  Future<PlayableResource> resolve(EpisodeRef ep) async {
    final url = ep.remoteKey.trim();
    if (!rule.useWebview &&
        (url.toLowerCase().contains('.m3u8') ||
            url.toLowerCase().contains('.mp4'))) {
      return NativeStream(
        url: Uri.parse(url),
        headers: {
          if (rule.referer.isNotEmpty) 'Referer': rule.referer,
          'User-Agent': effectiveUserAgent,
        },
      );
    }
    return TheaterPage(pageUrl: Uri.parse(url), siteKey: id);
  }

  /// 解析搜索 HTML（纯函数，支持离线样本单元测试）
  static List<SearchHit> parseSearchHtml(
    String htmlContent, {
    required KazumiRule rule,
    required String sourceId,
  }) {
    final doc = html_parser.parse(htmlContent).documentElement;
    if (doc == null || rule.searchList.isEmpty) return const [];

    final nodes = HtmlXPath.node(doc).query(rule.searchList).nodes;
    final hits = <SearchHit>[];
    for (final node in nodes) {
      final title = _queryFirstText(node, rule.searchName);
      final rawHref = _queryFirstAttrOrText(node, rule.searchResult);
      if (title.isEmpty || rawHref.isEmpty) continue;
      final resolvedUrl = _resolveUrl(rule.baseURL, rawHref);
      hits.add(
        SearchHit(
          sourceId: sourceId,
          channel: MediaChannel.anime,
          remoteKey: resolvedUrl,
          title: title,
        ),
      );
    }
    return hits;
  }

  /// 解析番剧详情页的多线路剧集列表（纯函数）
  static Map<String, List<EpisodeRef>> parseChapterRoadsHtml(
    String htmlContent, {
    required KazumiRule rule,
    required String sourceId,
  }) {
    final doc = html_parser.parse(htmlContent).documentElement;
    if (doc == null || rule.chapterRoads.isEmpty) return const {};

    final roadNodes = HtmlXPath.node(doc).query(rule.chapterRoads).nodes;
    final result = <String, List<EpisodeRef>>{};

    for (var r = 0; r < roadNodes.length; r++) {
      final epNodes =
          HtmlXPath.node(roadNodes[r].node).query(rule.chapterResult).nodes;
      final episodes = <EpisodeRef>[];
      for (final epNode in epNodes) {
        final title = (epNode.text ?? '').trim();
        final href = (epNode.attributes['href'] ?? '').trim();
        if (href.isEmpty) continue;
        episodes.add(
          EpisodeRef(
            sourceId: sourceId,
            remoteKey: _resolveUrl(rule.baseURL, href),
            title: title.isEmpty ? '第 ${episodes.length + 1} 集' : title,
            index: episodes.length,
            roadName: '线路 ${r + 1}',
          ),
        );
      }
      if (episodes.isNotEmpty) {
        result['线路 ${r + 1}'] = episodes;
      }
    }
    return result;
  }

  static String _queryFirstText(dynamic node, String xpath) {
    if (xpath.isEmpty) return '';
    final res = HtmlXPath.node(node.node).query(xpath).nodes;
    if (res.isEmpty) return '';
    return (res.first.text ?? '').trim();
  }

  static String _queryFirstAttrOrText(dynamic node, String xpath) {
    if (xpath.isEmpty) return '';
    final q = HtmlXPath.node(node.node).query(xpath);
    final attrs = q.attrs;
    if (attrs.isNotEmpty && (attrs.first ?? '').trim().isNotEmpty) {
      return attrs.first!.trim();
    }
    if (q.nodes.isNotEmpty) {
      final href = q.nodes.first.attributes['href'];
      if (href != null && href.trim().isNotEmpty) return href.trim();
      return (q.nodes.first.text ?? '').trim();
    }
    return '';
  }

  static String _resolveUrl(String baseUrl, String href) {
    if (href.startsWith('http://') || href.startsWith('https://')) {
      return href;
    }
    if (baseUrl.isEmpty) return href;
    return Uri.parse(baseUrl).resolve(href).toString();
  }
}
