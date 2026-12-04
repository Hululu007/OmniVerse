import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:xpath_selector_html_parser/xpath_selector_html_parser.dart';

import '../../models/media_channel.dart';
import '../../readers/html_readable_text.dart';
import '../source_adapter.dart';

/// 统一在线书漫 JSON 规则模型（纯 Dart，无原生依赖）
///
/// 同一份规则同时覆盖漫画与小说两个频道：
/// - `channel: comic` 使用 `imageList` 提取漫画页图片；
/// - `channel: novel` 使用 `contentSelector` 提取小说正文。
class BookRule {
  final String name;
  final String version;
  final String channel; // comic | novel
  final String baseUrl;
  final String searchUrl;
  final bool usePost;
  final Map<String, String> headers;

  final String searchList;
  final String searchTitle;
  final String searchUrlSelector;
  final String searchCover;

  final String summarySelector;
  final String chapterList;
  final String chapterTitle;
  final String chapterUrlSelector;
  final bool reverseChapters;

  final String imageList;
  final String contentSelector;

  const BookRule({
    required this.name,
    this.version = '1.0',
    this.channel = 'comic',
    this.baseUrl = '',
    this.searchUrl = '',
    this.usePost = false,
    this.headers = const {},
    this.searchList = '',
    this.searchTitle = '',
    this.searchUrlSelector = '@href',
    this.searchCover = '',
    this.summarySelector = '',
    this.chapterList = '',
    this.chapterTitle = '',
    this.chapterUrlSelector = '@href',
    this.reverseChapters = false,
    this.imageList = '',
    this.contentSelector = '',
  });

  bool get isComic => channel == 'comic';

  bool get isNovel => channel == 'novel';

  MediaChannel get mediaChannel =>
      isNovel ? MediaChannel.novel : MediaChannel.comic;

  /// 请求头：规则显式声明的优先，缺失时自动补 `Referer`
  Map<String, String> get requestHeaders {
    final result = <String, String>{};
    for (final entry in headers.entries) {
      final lower = entry.key.toLowerCase();
      if (lower == 'referer') {
        result['Referer'] = entry.value;
      } else if (lower == 'user-agent') {
        result['User-Agent'] = entry.value;
      } else {
        result[entry.key] = entry.value;
      }
    }
    final hasReferer = result.keys.any((key) => key.toLowerCase() == 'referer');
    if (!hasReferer && baseUrl.trim().isNotEmpty) {
      result['Referer'] = baseUrl.trim();
    }
    return result;
  }

  /// 章节页请求头：未显式配置 Referer 时使用当前章节地址，避免图床防盗链
  Map<String, String> headersFor(String? pageUrl) {
    final result = requestHeaders;
    final hasReferer = headers.keys.any(
      (key) => key.toLowerCase() == 'referer',
    );
    if (!hasReferer && pageUrl != null && pageUrl.trim().isNotEmpty) {
      result['Referer'] = pageUrl.trim();
    }
    return result;
  }

  factory BookRule.fromJson(Map<String, dynamic> json) {
    final name = _readString(json, const ['name']);
    if (name.isEmpty) {
      throw const FormatException('书漫规则缺少 name 字段');
    }
    final rawHeaders = json['headers'] ?? json['header'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        final value = entry.value?.toString().trim() ?? '';
        if (value.isNotEmpty) {
          headers[entry.key.toString()] = value;
        }
      }
    }
    final referer = _readString(json, const ['referer', 'referrer']);
    final userAgent = _readString(json, const ['userAgent', 'user_agent']);
    if (referer.isNotEmpty &&
        !headers.keys.any((key) => key.toLowerCase() == 'referer')) {
      headers['Referer'] = referer;
    }
    if (userAgent.isNotEmpty &&
        !headers.keys.any((key) => key.toLowerCase() == 'user-agent')) {
      headers['User-Agent'] = userAgent;
    }

    final method = _readString(json, const ['method', 'searchMethod']);
    final usePost = _readBool(json, const ['usePost', 'post']) ||
        method.toUpperCase() == 'POST';

    return BookRule(
      name: name,
      version: _readString(json, const ['version'], '1.0'),
      channel: _channelOf(json) ?? 'comic',
      baseUrl:
          _readString(json, const ['baseUrl', 'baseURL', 'base_url', 'site']),
      searchUrl:
          _readString(json, const ['searchUrl', 'searchURL', 'search_url']),
      usePost: usePost,
      headers: headers,
      searchList: _readString(json, const ['searchList', 'search_list']),
      searchTitle: _readString(
          json, const ['searchTitle', 'searchName', 'search_title']),
      searchUrlSelector: _readString(
        json,
        const ['searchUrlSelector', 'searchResult', 'search_url_selector'],
        '@href',
      ),
      searchCover: _readString(json, const ['searchCover', 'search_cover']),
      summarySelector: _readString(
        json,
        const ['summarySelector', 'summary', 'intro', 'descriptionSelector'],
      ),
      chapterList: _readString(
          json, const ['chapterList', 'chapter_list', 'catalogList']),
      chapterTitle: _readString(
        json,
        const ['chapterTitle', 'chapter_title', 'chapterName'],
      ),
      chapterUrlSelector: _readString(
        json,
        const ['chapterUrlSelector', 'chapterUrl', 'chapter_url_selector'],
        '@href',
      ),
      reverseChapters: _readBool(json, const ['reverseChapters', 'reverse']),
      imageList: _readString(json, const ['imageList', 'images', 'image_list']),
      contentSelector: _readString(
        json,
        const [
          'contentSelector',
          'content',
          'novelContent',
          'content_selector'
        ],
      ),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'version': version,
      'channel': channel,
      'baseUrl': baseUrl,
      'searchUrl': searchUrl,
      'usePost': usePost,
      'headers': headers,
      'searchList': searchList,
      'searchTitle': searchTitle,
      'searchUrlSelector': searchUrlSelector,
      'searchCover': searchCover,
      'summarySelector': summarySelector,
      'chapterList': chapterList,
      'chapterTitle': chapterTitle,
      'chapterUrlSelector': chapterUrlSelector,
      'reverseChapters': reverseChapters,
      'imageList': imageList,
      'contentSelector': contentSelector,
    };
  }

  /// 判断一份 JSON 是否属于书漫规则（供规则仓库自动识别）
  static bool looksLikeBookRule(Map<String, dynamic> json) {
    final channel = _channelOf(json);
    if (channel != null) return true;
    final explicit = _readString(json, const ['kind', 'type']).toLowerCase();
    if (explicit == 'bookrule' || explicit == 'comic' || explicit == 'novel') {
      return true;
    }
    for (final key in const [
      'imageList',
      'images',
      'image_list',
      'contentSelector',
      'novelContent',
      'content_selector',
    ]) {
      if (_readString(json, [key]).isNotEmpty) return true;
    }
    return false;
  }

  /// 把相对地址（含 `//cdn...`）补全为绝对地址
  String resolveUrl(String raw, {String? base}) {
    var value = raw.trim();
    if (value.isEmpty) return value;
    value = value.replaceAll('&amp;', '&');
    if (value.startsWith('//')) {
      final scheme = Uri.tryParse(baseUrl)?.scheme ?? 'https';
      return '$scheme:$value';
    }
    final lower = value.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return value;
    }
    final baseValue =
        (base == null || base.trim().isEmpty) ? baseUrl.trim() : base.trim();
    if (baseValue.isEmpty) return value;
    try {
      return Uri.parse(baseValue).resolve(value).toString();
    } catch (_) {
      return value;
    }
  }

  static String _readString(
    Map<String, dynamic> json,
    List<String> keys, [
    String fallback = '',
  ]) {
    for (final key in keys) {
      final value = json[key];
      if (value == null) continue;
      final text = value.toString().trim();
      if (text.isNotEmpty) return text;
    }
    return fallback;
  }

  static bool _readBool(Map<String, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = json[key];
      if (value is bool) return value;
      if (value is num) return value != 0;
      if (value is String) {
        final text = value.trim().toLowerCase();
        if (text == 'true' || text == '1' || text == 'yes') return true;
        if (text == 'false' || text == '0' || text == 'no') return false;
      }
    }
    return false;
  }

  static String? _channelOf(Map<String, dynamic> json) {
    final values = <String>[];
    final raw = json['channel'] ?? json['channels'] ?? json['type'];
    if (raw is List) {
      values.addAll(raw.map((e) => e.toString()));
    } else if (raw != null) {
      values.add(raw.toString());
    }
    for (final value in values) {
      for (final part in value.split(RegExp(r'[,/|\s]+'))) {
        final key = part.trim().toLowerCase();
        if (key == 'comic' || key == '漫画') return 'comic';
        if (key == 'novel' || key == '小说' || key == 'book') return 'novel';
      }
    }
    return null;
  }
}

/// 详情页解析结果（简介 + 章节目录）
class BookRuleDetail {
  final String? summary;
  final List<EpisodeRef> chapters;

  const BookRuleDetail({
    required this.summary,
    required this.chapters,
  });
}

/// 统一书漫规则适配器：搜索 / 详情目录 / 漫画图片 / 小说正文
class BookRuleAdapter extends SourceAdapter {
  @override
  final String id;
  final BookRule rule;
  final Dio _dio;
  final Set<MediaChannel> _channels;

  BookRuleAdapter({
    required this.id,
    required this.rule,
    Set<MediaChannel>? channels,
    Dio? dio,
  })  : _channels = _effectiveChannels(rule, channels),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 20),
                headers: rule.requestHeaders,
              ),
            );

  static Set<MediaChannel> _effectiveChannels(
    BookRule rule,
    Set<MediaChannel>? channels,
  ) {
    final bookChannels = <MediaChannel>{
      if (channels != null)
        for (final channel in channels)
          if (channel == MediaChannel.comic || channel == MediaChannel.novel)
            channel,
    };
    if (bookChannels.isEmpty) return {rule.mediaChannel};
    bookChannels.add(rule.mediaChannel);
    return bookChannels;
  }

  factory BookRuleAdapter.fromConfigJson({
    required String id,
    required String configJson,
    String? name,
    Set<MediaChannel>? channels,
  }) {
    final decoded = jsonDecode(configJson);
    if (decoded is! Map) {
      throw const FormatException('书漫规则配置不是合法的 JSON 对象');
    }
    final map = <String, dynamic>{
      for (final entry in decoded.entries) entry.key.toString(): entry.value,
    };
    if (name != null && name.trim().isNotEmpty) {
      map['name'] = name.trim();
    }
    return BookRuleAdapter(
      id: id,
      rule: BookRule.fromJson(map),
      channels: channels,
    );
  }

  @override
  String get name => rule.name;

  @override
  SourceKind get kind => SourceKind.bookRule;

  @override
  Set<MediaChannel> get channels => Set.unmodifiable(_channels);

  @override
  Future<List<SearchHit>> search(String keyword, {int page = 1}) async {
    final encoded = Uri.encodeComponent(keyword.trim());
    final target = rule.resolveUrl(
      rule.searchUrl
          .replaceAll('@keyword', encoded)
          .replaceAll('{keyword}', encoded)
          .replaceAll('%s', encoded),
      base: rule.baseUrl,
    );
    if (target.isEmpty) return const [];

    final options = Options(
      responseType: ResponseType.plain,
      headers: rule.requestHeaders,
    );
    final response = rule.usePost
        ? await _dio.post<dynamic>(
            target,
            data: {'keyword': keyword.trim(), 'page': page},
            options: options,
          )
        : await _dio.get<dynamic>(target, options: options);

    return parseSearchHtml(
      response.data?.toString() ?? '',
      rule: rule,
      sourceId: id,
      pageUrl: target,
    );
  }

  @override
  Future<SourceWorkDetail> detail(SearchHit hit) async {
    final pageUrl = rule.resolveUrl(hit.remoteKey, base: rule.baseUrl);
    final response = await _dio.get<dynamic>(
      pageUrl,
      options: Options(
        responseType: ResponseType.plain,
        headers: rule.requestHeaders,
      ),
    );
    final parsed = parseDetailHtml(
      response.data?.toString() ?? '',
      rule: rule,
      sourceId: id,
      pageUrl: pageUrl,
    );
    return SourceWorkDetail(
      hit: hit,
      summary: parsed.summary,
      roads: {
        if (parsed.chapters.isNotEmpty)
          rule.isNovel ? '章节' : '全部话': parsed.chapters,
      },
    );
  }

  @override
  Future<PlayableResource> resolve(EpisodeRef ep) async {
    final pageUrl = rule.resolveUrl(ep.remoteKey, base: rule.baseUrl);
    final response = await _dio.get<dynamic>(
      pageUrl,
      options: Options(
        responseType: ResponseType.plain,
        headers: rule.requestHeaders,
      ),
    );
    final htmlContent = response.data?.toString() ?? '';

    if (rule.isNovel) {
      final content = parseNovelHtml(htmlContent, rule: rule);
      if (content.isEmpty) {
        throw const FormatException('未从该章节解析到正文内容');
      }
      return NovelChapter(title: ep.title, content: content);
    }

    final images = parseComicHtml(
      htmlContent,
      rule: rule,
      pageUrl: pageUrl,
    );
    if (images.isEmpty) {
      throw const FormatException('未从该话解析到漫画图片');
    }
    return ComicPages(images: images, headers: rule.headersFor(pageUrl));
  }

  // ------------------------------------------------------------ 纯 Dart 解析

  /// 解析搜索结果页（CSS / XPath 混用）
  static List<SearchHit> parseSearchHtml(
    String htmlContent, {
    required BookRule rule,
    required String sourceId,
    String? pageUrl,
  }) {
    final document = html_parser.parse(htmlContent);
    final root = document.documentElement;
    if (root == null || rule.searchList.trim().isEmpty) return const [];

    final matches = _selectMatches(root, rule.searchList);
    final hits = <SearchHit>[];
    final seen = <String>{};
    for (final match in matches) {
      final element = match.element;
      if (element == null) continue;
      final title = _oneLine(_extractText(element, rule.searchTitle));
      final rawUrl = _extractLink(element, rule.searchUrlSelector);
      if (title.isEmpty || rawUrl.isEmpty) continue;
      final url = rule.resolveUrl(rawUrl, base: pageUrl ?? rule.baseUrl);
      if (url.isEmpty || !seen.add(url)) continue;

      final rawCover = _extractImage(element, rule.searchCover);
      final cover = rawCover.isEmpty
          ? null
          : rule.resolveUrl(rawCover, base: pageUrl ?? rule.baseUrl);
      hits.add(
        SearchHit(
          sourceId: sourceId,
          channel: rule.mediaChannel,
          remoteKey: url,
          title: title,
          posterUrl: (cover == null || cover.isEmpty) ? null : cover,
        ),
      );
    }
    return hits;
  }

  /// 解析详情页的简介与章节目录（支持倒序目录自动反转）
  static BookRuleDetail parseDetailHtml(
    String htmlContent, {
    required BookRule rule,
    required String sourceId,
    String? pageUrl,
  }) {
    final document = html_parser.parse(htmlContent);
    final root = document.documentElement;
    if (root == null) {
      return const BookRuleDetail(summary: null, chapters: []);
    }

    String? summary;
    if (rule.summarySelector.trim().isNotEmpty) {
      final text = _extractText(root, rule.summarySelector);
      if (text.isNotEmpty) summary = text;
    }

    final rawChapters = <({String title, String url})>[];
    final seen = <String>{};
    if (rule.chapterList.trim().isNotEmpty) {
      final matches = _selectMatches(root, rule.chapterList);
      for (final match in matches) {
        final element = match.element;
        if (element == null) continue;
        final title = _oneLine(_extractText(element, rule.chapterTitle));
        final rawUrl = _extractLink(element, rule.chapterUrlSelector);
        if (rawUrl.isEmpty) continue;
        final url = rule.resolveUrl(rawUrl, base: pageUrl ?? rule.baseUrl);
        if (url.isEmpty || !seen.add(url)) continue;
        rawChapters.add((title: title, url: url));
      }
    }

    final ordered =
        rule.reverseChapters ? rawChapters.reversed.toList() : rawChapters;
    final label = rule.isNovel ? '章' : '话';
    final chapters = <EpisodeRef>[];
    for (var i = 0; i < ordered.length; i++) {
      final item = ordered[i];
      chapters.add(
        EpisodeRef(
          sourceId: sourceId,
          remoteKey: item.url,
          title: item.title.isEmpty ? '第 ${i + 1} $label' : item.title,
          index: i,
        ),
      );
    }

    return BookRuleDetail(summary: summary, chapters: chapters);
  }

  /// 解析漫画阅读页的图片列表：优先 `data-src` / `data-original` / `src`
  static List<Uri> parseComicHtml(
    String htmlContent, {
    required BookRule rule,
    String? pageUrl,
  }) {
    final document = html_parser.parse(htmlContent);
    final root = document.documentElement;
    if (root == null || rule.imageList.trim().isEmpty) return const [];

    final parts = _splitSelector(rule.imageList);
    final matches = _selectMatches(root, parts.path);
    final images = <Uri>[];
    final seen = <String>{};
    for (final match in matches) {
      var raw = _imageOfMatch(match, parts.attr);
      if (raw.isEmpty) continue;
      if (raw.startsWith('data:') || raw.startsWith('javascript:')) continue;
      raw = raw.replaceAll('&amp;', '&');
      final resolved = rule.resolveUrl(raw, base: pageUrl ?? rule.baseUrl);
      if (resolved.isEmpty) continue;
      final lower = resolved.toLowerCase();
      if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
        continue;
      }
      if (seen.add(resolved)) images.add(Uri.parse(resolved));
    }
    return images;
  }

  /// 解析小说正文：自动去 script/style，把 br / p 转为干净段落
  static String parseNovelHtml(
    String htmlContent, {
    required BookRule rule,
  }) {
    final document = html_parser.parse(htmlContent);
    final root = document.documentElement;
    if (root == null) return '';
    final selector = rule.contentSelector.trim();
    if (selector.isEmpty) {
      return HtmlReadableText.fromElement(document.body ?? root);
    }

    final parts = _splitSelector(selector);
    final matches = _selectMatches(root, parts.path);
    if (matches.isEmpty) return '';
    final container = matches.first.element;
    if (container == null) return '';
    final text = HtmlReadableText.fromElement(container);
    if (text.isNotEmpty) return text;
    // 选择器命中的容器只有装饰元素时，退回整页正文兜底
    return HtmlReadableText.fromElement(document.body ?? root);
  }
}

// ---------------------------------------------------------------- 选择器引擎

class _SelectorParts {
  final String path;
  final String? attr;

  const _SelectorParts(this.path, this.attr);
}

class _RuleMatch {
  final dom.Node node;

  const _RuleMatch(this.node);

  dom.Element? get element => node is dom.Element ? node as dom.Element : null;

  String get text => (node.text ?? '').trim();

  Map<String, String> get attributes {
    final el = element;
    if (el == null) return const {};
    return {
      for (final entry in el.attributes.entries)
        entry.key.toString(): entry.value,
    };
  }
}

_SelectorParts _splitSelector(String raw) {
  var selector = raw.trim();
  if (selector.isEmpty) return const _SelectorParts('', null);

  final attrFn = selector.indexOf('::attr(');
  if (attrFn >= 0 && selector.endsWith(')')) {
    final attr = selector.substring(attrFn + 7, selector.length - 1).trim();
    return _SelectorParts(selector.substring(0, attrFn).trim(), attr);
  }

  if (selector.startsWith('@')) {
    return _SelectorParts('', selector.substring(1).trim());
  }

  final at = selector.lastIndexOf('@');
  if (at > 0 &&
      at > selector.lastIndexOf(']') &&
      RegExp(r'^[A-Za-z0-9_:\-]+$').hasMatch(selector.substring(at + 1))) {
    var path = selector.substring(0, at).trim();
    if (path.endsWith('/')) {
      path = path.substring(0, path.length - 1).trim();
    }
    return _SelectorParts(path, selector.substring(at + 1).trim());
  }
  return _SelectorParts(selector, null);
}

bool _isXPath(String selector) {
  final value = selector.trim();
  if (value.startsWith('xpath:')) return true;
  if (value.startsWith('//') || value.startsWith('(/')) return true;
  if (value.startsWith('./') || value.startsWith('../')) return true;
  if (value.startsWith('.//')) return true;
  return false;
}

List<_RuleMatch> _selectMatches(dom.Element root, String selector) {
  final parts = _splitSelector(selector);
  final path = parts.path;
  if (path.isEmpty) return [_RuleMatch(root)];

  if (_isXPath(path)) {
    var xpath = path.startsWith('xpath:') ? path.substring(6).trim() : path;
    if (xpath.isEmpty) return [_RuleMatch(root)];
    final owner = _documentOf(root);
    final isDocumentRoot =
        owner != null && identical(owner.documentElement, root);
    if (!isDocumentRoot && xpath.startsWith('//')) {
      xpath = '.$xpath';
    }
    try {
      final result = HtmlXPath.node(root).query(xpath);
      return [for (final node in result.nodes) _RuleMatch(node.node)];
    } catch (_) {
      return const [];
    }
  }

  try {
    return [
      for (final element in root.querySelectorAll(path)) _RuleMatch(element),
    ];
  } catch (_) {
    return const [];
  }
}

String? _attribute(Map<String, String> attributes, String name) {
  final lower = name.toLowerCase();
  for (final entry in attributes.entries) {
    if (entry.key.toLowerCase() == lower) {
      final value = entry.value.trim();
      if (value.isNotEmpty) return value;
    }
  }
  return null;
}

String _extractText(dom.Element root, String selector) {
  final value = selector.trim();
  if (value.isEmpty) return root.text.trim();
  final parts = _splitSelector(value);
  if (parts.path.isEmpty) {
    if (parts.attr != null) {
      return _attribute(_attributesOf(root), parts.attr!) ?? '';
    }
    return root.text.trim();
  }

  var path = parts.path;
  if (path == 'text()' || path == './text()' || path == './/text()') {
    path = '';
  } else if (path.endsWith('/text()')) {
    path = path.substring(0, path.length - 7);
  }

  final matches = _selectMatches(root, path);
  if (matches.isEmpty) return '';
  if (parts.attr != null) {
    for (final match in matches) {
      final attr = _attribute(match.attributes, parts.attr!);
      if (attr != null) return attr;
    }
    return '';
  }
  return matches.first.text;
}

String _extractLink(dom.Element root, String selector) {
  var value = selector.trim();
  if (value.isEmpty) value = '@href';
  final parts = _splitSelector(value);

  if (parts.path.isEmpty) {
    if (parts.attr != null) {
      final attr = _attribute(_attributesOf(root), parts.attr!);
      if (attr != null) return attr;
      if (parts.attr!.toLowerCase() == 'href') {
        final anchor = root.querySelector('a[href]');
        if (anchor != null) {
          final href = _attribute(_attributesOf(anchor), 'href');
          if (href != null) return href;
        }
      }
    }
    return '';
  }

  final matches = _selectMatches(root, parts.path);
  if (matches.isEmpty) return '';
  if (parts.attr != null) {
    for (final match in matches) {
      final attr = _attribute(match.attributes, parts.attr!);
      if (attr != null) return attr;
    }
    return '';
  }

  for (final match in matches) {
    final element = match.element;
    if (element == null) continue;
    for (final attrName in const [
      'href',
      'data-href',
      'data-url',
      'data-link'
    ]) {
      final attr = _attribute(_attributesOf(element), attrName);
      if (attr != null) return attr;
    }
    if (_looksLikeUrl(match.text)) return match.text;
  }
  return '';
}

String _extractImage(dom.Element root, String selector) {
  final value = selector.trim();
  if (value.isEmpty) {
    return _imageOfMatch(_RuleMatch(root), null);
  }
  final parts = _splitSelector(value);
  if (parts.path.isEmpty) {
    if (parts.attr != null) {
      final attr = _attribute(_attributesOf(root), parts.attr!);
      if (attr != null) return attr;
    }
    return _imageOfMatch(_RuleMatch(root), null);
  }

  final matches = _selectMatches(root, parts.path);
  for (final match in matches) {
    final raw = _imageOfMatch(match, parts.attr);
    if (raw.isNotEmpty) return raw;
  }
  return '';
}

String _imageOfMatch(_RuleMatch match, String? attrHint) {
  final element = match.element;
  if (element == null) return '';
  if (attrHint != null) {
    final attr = _attribute(match.attributes, attrHint);
    if (attr != null) return attr;
  }

  final direct = _imageAttrOf(element);
  if (direct != null) return direct;

  final image = element.querySelector('img');
  if (image != null) {
    final nested = _imageAttrOf(image);
    if (nested != null) return nested;
  }
  return '';
}

String? _imageAttrOf(dom.Element element) {
  final attributes = _attributesOf(element);
  for (final name in const [
    'data-src',
    'data-original',
    'data-lazy-src',
    'data-url',
    'data-echo',
    'src',
  ]) {
    final value = _attribute(attributes, name);
    if (value == null) continue;
    if (value.startsWith('data:') || value.startsWith('javascript:')) continue;
    return value;
  }
  final srcset = _attribute(attributes, 'srcset');
  if (srcset != null) {
    final first = srcset.split(',').first.trim().split(RegExp(r'\s+')).first;
    if (first.isNotEmpty && !first.startsWith('data:')) return first;
  }
  return null;
}

Map<String, String> _attributesOf(dom.Element element) {
  return {
    for (final entry in element.attributes.entries)
      entry.key.toString(): entry.value,
  };
}

dom.Document? _documentOf(dom.Element element) {
  dom.Node node = element;
  while (node.parentNode != null) {
    final parent = node.parentNode;
    if (parent is dom.Document) return parent;
    node = parent!;
  }
  return null;
}

String _oneLine(String raw) {
  return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
}

bool _looksLikeUrl(String text) {
  final value = text.trim();
  if (value.isEmpty) return false;
  final lower = value.toLowerCase();
  return lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      value.startsWith('/') ||
      lower.contains('.html') ||
      lower.contains('.htm');
}
