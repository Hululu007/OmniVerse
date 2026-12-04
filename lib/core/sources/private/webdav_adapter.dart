import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/media_channel.dart';
import '../../readers/epub_parser.dart';
import '../source_adapter.dart';

/// WebDAV / Alist 私有媒体库配置
///
/// `baseUrl` 为 WebDAV 根地址（如 `https://nas.example.com/dav` 或 Alist 的
/// `/dav` 地址），`rootPath` 为媒体目录；`username` / `password` 仅保存在
/// `SourceConfig.configJson`，云同步白名单不会上传该字段。
class WebDavSourceConfig {
  final String baseUrl;
  final String username;
  final String password;
  final String rootPath;

  const WebDavSourceConfig({
    required this.baseUrl,
    this.username = '',
    this.password = '',
    this.rootPath = '/',
  });

  bool get hasCredentials => username.isNotEmpty || password.isNotEmpty;

  Map<String, String> get authHeaders {
    final header = basicAuthHeader(username, password);
    return header == null ? const {} : {'Authorization': header};
  }

  factory WebDavSourceConfig.fromJson(Map<String, dynamic> json) {
    return WebDavSourceConfig(
      baseUrl: normalizeBaseUrl((json['baseUrl'] ?? '').toString()),
      username: (json['username'] ?? '').toString(),
      password: (json['password'] ?? '').toString(),
      rootPath: normalizeRootPath((json['rootPath'] ?? '/').toString()),
    );
  }

  Map<String, String> toJson() {
    return {
      'baseUrl': baseUrl,
      'rootPath': rootPath,
      if (username.isNotEmpty) 'username': username,
      if (password.isNotEmpty) 'password': password,
    };
  }

  /// `Basic base64(username:password)`；两者皆空时不生成认证头
  static String? basicAuthHeader(String username, String password) {
    if (username.isEmpty && password.isEmpty) return null;
    final raw = utf8.encode('$username:$password');
    return 'Basic ${base64Encode(raw)}';
  }

  static String normalizeBaseUrl(String raw) {
    var url = raw.trim();
    while (url.length > 1 && url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  /// 根目录统一为以 `/` 开头、无尾部 `/` 的形式（根目录保留为 `/`）
  static String normalizeRootPath(String raw) {
    var path = raw.trim();
    if (path.isEmpty) return '/';
    if (!path.startsWith('/')) path = '/$path';
    while (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return path;
  }
}

/// WebDAV PROPFIND 返回的单个节点
class WebDavEntry {
  final Uri uri;
  final String name;
  final bool isDirectory;
  final int? size;

  const WebDavEntry({
    required this.uri,
    required this.name,
    required this.isDirectory,
    this.size,
  });

  String get extension => WebDavAdapter.extensionOf(name);

  @override
  String toString() => 'WebDavEntry($name, dir: $isDirectory, $uri)';
}

/// WebDAV / Alist 私有媒体源适配器（纯 Dart + 正则 XML 解析，零新增原生插件）
class WebDavAdapter extends SourceAdapter {
  static const int _pageSize = 60;
  static const int _maxSubDirectories = 24;
  static const int _probeConcurrency = 4;
  static const Duration _propfindTimeout = Duration(seconds: 10);
  static const Duration _downloadTimeout = Duration(seconds: 40);

  static const Set<String> videoExtensions = {
    'mp4',
    'mkv',
    'mov',
    'avi',
    'flv',
    'webm',
    'm3u8',
    'ts',
  };
  static const Set<String> comicExtensions = {'cbz', 'zip'};
  static const Set<String> novelExtensions = {'txt', 'md', 'epub'};
  static const Set<String> imageExtensions = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'bmp',
  };

  static const String propfindBody =
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:propfind xmlns:d="DAV:"><d:prop>'
      '<d:displayname/><d:resourcetype/><d:getcontentlength/>'
      '</d:prop></d:propfind>';

  @override
  final String id;
  @override
  final String name;
  final WebDavSourceConfig config;
  @override
  final Set<MediaChannel> channels;
  final Dio _dio;

  WebDavAdapter({
    required this.id,
    required this.name,
    required this.config,
    Set<MediaChannel>? channels,
    Dio? dio,
  })  : channels = channels ??
            const {
              MediaChannel.video,
              MediaChannel.anime,
              MediaChannel.comic,
              MediaChannel.novel,
            },
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 25),
              ),
            );

  factory WebDavAdapter.fromConfigJson({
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
    return WebDavAdapter(
      id: id,
      name: name,
      config: WebDavSourceConfig.fromJson(map),
      channels: channels,
      dio: dio,
    );
  }

  @override
  SourceKind get kind => SourceKind.webdav;

  Map<String, String> get authHeaders => config.authHeaders;

  /// 搜索根目录（带上 `rootPath`，保证相对路径解析正确）
  Uri get rootUri {
    final base = WebDavSourceConfig.normalizeBaseUrl(config.baseUrl);
    if (base.isEmpty) return Uri.parse('/');
    final root = WebDavSourceConfig.normalizeRootPath(config.rootPath);
    final path = root == '/' ? '/' : '$root/';
    return Uri.parse('$base$path');
  }

  // ---------------------------------------------------------------- 搜索

  @override
  Future<List<SearchHit>> search(String keyword, {int page = 1}) async {
    final term = keyword.trim().toLowerCase();
    if (term.isEmpty || config.baseUrl.isEmpty) return const [];
    final pageIndex = page < 1 ? 1 : page;

    final hits = <SearchHit>[];
    final seen = <String>{};
    final rootEntries = await _safePropfind(rootUri);
    _collectMatches(rootEntries, term, hits, seen);

    final subDirectories = rootEntries
        .where((entry) => entry.isDirectory)
        .map((entry) => entry.uri)
        .take(_maxSubDirectories)
        .toList();
    for (var i = 0; i < subDirectories.length; i += _probeConcurrency) {
      final chunk = subDirectories.skip(i).take(_probeConcurrency).toList();
      final results = await Future.wait(
        chunk.map((directory) => _safePropfind(directory)),
      );
      for (final entries in results) {
        _collectMatches(entries, term, hits, seen);
      }
    }

    final start = (pageIndex - 1) * _pageSize;
    if (start >= hits.length) return const [];
    final end =
        start + _pageSize > hits.length ? hits.length : start + _pageSize;
    return hits.sublist(start, end);
  }

  void _collectMatches(
    List<WebDavEntry> entries,
    String term,
    List<SearchHit> hits,
    Set<String> seen,
  ) {
    for (final entry in entries) {
      final entryName = entry.name.trim();
      if (entryName.isEmpty) continue;
      if (!entryName.toLowerCase().contains(term)) continue;
      final channel = entry.isDirectory ? MediaChannel.video : channelOf(entryName);
      if (channel == null) continue;
      final key = encodeRemoteKey(isDirectory: entry.isDirectory, uri: entry.uri);
      if (!seen.add(key)) continue;
      hits.add(
        SearchHit(
          sourceId: id,
          channel: channel,
          remoteKey: key,
          title: entryName,
          latestLabel: entry.isDirectory ? '文件夹' : channel.label,
        ),
      );
    }
  }

  // ---------------------------------------------------------------- 详情

  @override
  Future<SourceWorkDetail> detail(SearchHit hit) async {
    final decoded = decodeRemoteKey(hit.remoteKey);
    if (!decoded.isDirectory) {
      return SourceWorkDetail(
        hit: hit,
        roads: {
          '文件直连': [
            EpisodeRef(
              sourceId: id,
              remoteKey: encodeRemoteKey(
                isDirectory: false,
                uri: decoded.uri,
              ),
              title: hit.title,
              index: 0,
              roadName: '文件直连',
            ),
          ],
        },
      );
    }

    final entries = await _safePropfind(decoded.uri);
    final files = entries
        .where((entry) => !entry.isDirectory && channelOf(entry.name) != null)
        .toList()
      ..sort((a, b) => naturalCompare(a.name, b.name));
    if (files.isEmpty) return SourceWorkDetail(hit: hit);

    final episodes = <EpisodeRef>[];
    for (final file in files) {
      episodes.add(
        EpisodeRef(
          sourceId: id,
          remoteKey: encodeRemoteKey(isDirectory: false, uri: file.uri),
          title: file.name,
          index: episodes.length,
          roadName: '目录选集',
        ),
      );
    }
    return SourceWorkDetail(
      hit: hit,
      roads: {'目录选集': episodes},
    );
  }

  // ---------------------------------------------------------------- 解析

  @override
  Future<PlayableResource> resolve(EpisodeRef ep) async {
    final decoded = decodeRemoteKey(ep.remoteKey);
    final uri = decoded.uri;
    final fileName = decodedFileName(uri, fallback: ep.title);
    final channel = channelOf(fileName);

    if (channel == MediaChannel.video) {
      return NativeStream(url: uri, headers: authHeaders);
    }
    if (isImageFile(fileName)) {
      return ComicPages(images: [uri], headers: authHeaders);
    }
    if (isTextFile(fileName)) {
      final content = await _downloadText(uri);
      return NovelChapter(title: ep.title, content: content);
    }
    if (isEpubFile(fileName)) {
      return _resolveEpub(ep, uri, fileName);
    }
    if (isComicArchive(fileName)) {
      return _resolveComicArchive(uri, fileName);
    }
    throw UnsupportedError('该文件类型暂不支持直接播放：$fileName');
  }

  /// 漫画压缩包：带认证头下载到本地临时缓存目录，交由离线漫画阅读器直读
  Future<PlayableResource> _resolveComicArchive(Uri uri, String fileName) async {
    final bytes = await _downloadBytes(uri);
    final cacheDir = await _cacheDirectory();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final cached = File('${cacheDir.path}/$stamp-${_safeFileName(fileName)}');
    await cached.writeAsBytes(bytes, flush: true);
    return LocalComicArchive(path: cached.path);
  }

  /// EPUB：下载到本地缓存后由纯 Dart 解析器提取正文
  Future<PlayableResource> _resolveEpub(
    EpisodeRef ep,
    Uri uri,
    String fileName,
  ) async {
    final bytes = await _downloadBytes(uri);
    final cacheDir = await _cacheDirectory();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final cached = File('${cacheDir.path}/$stamp-${_safeFileName(fileName)}');
    await cached.writeAsBytes(bytes, flush: true);

    try {
      final book = EpubParser.parseBytes(Uint8List.fromList(bytes));
      final buffer = StringBuffer();
      for (final chapter in book.chapters) {
        final title = chapter.title.trim();
        if (title.isNotEmpty) buffer.writeln(title);
        buffer.writeln(chapter.content.trim());
        buffer.writeln();
        if (buffer.length > 800000) break;
      }
      final content = buffer.toString().trim();
      if (content.isEmpty) {
        throw const EpubFormatException('EPUB 内没有可显示的正文');
      }
      return NovelChapter(
        title: book.title.trim().isEmpty ? ep.title : book.title.trim(),
        content: content,
      );
    } on EpubFormatException catch (e) {
      return NovelChapter(
        title: ep.title,
        content: '该 EPUB 暂时无法直接解析：${e.message}\n'
            '文件已下载到本地缓存：${cached.path}',
      );
    }
  }

  Future<Directory> _cacheDirectory() async {
    final temp = await getTemporaryDirectory();
    final dir = Directory('${temp.path}/webdav_cache');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<List<int>> _downloadBytes(Uri uri) async {
    final response = await _dio.get<dynamic>(
      uri.toString(),
      options: Options(
        responseType: ResponseType.bytes,
        headers: authHeaders,
        receiveTimeout: _downloadTimeout,
        sendTimeout: _downloadTimeout,
        validateStatus: (code) => code != null && code >= 200 && code < 300,
      ),
    );
    final data = response.data;
    if (data is List<int>) return data;
    if (data is String) return utf8.encode(data);
    return const [];
  }

  Future<String> _downloadText(Uri uri) async {
    final response = await _dio.get<dynamic>(
      uri.toString(),
      options: Options(
        responseType: ResponseType.plain,
        headers: authHeaders,
        receiveTimeout: _downloadTimeout,
        sendTimeout: _downloadTimeout,
        validateStatus: (code) => code != null && code >= 200 && code < 300,
      ),
    );
    final data = response.data;
    if (data is String) return data;
    if (data is List<int>) return utf8.decode(data, allowMalformed: true);
    return '';
  }

  // ---------------------------------------------------------------- 网络

  Future<List<WebDavEntry>> _safePropfind(Uri uri) async {
    try {
      return await _propfind(uri).timeout(_propfindTimeout);
    } catch (_) {
      return const [];
    }
  }

  Future<List<WebDavEntry>> _propfind(Uri uri, {int depth = 1}) async {
    final response = await _dio.request<dynamic>(
      uri.toString(),
      data: propfindBody,
      options: Options(
        method: 'PROPFIND',
        headers: {
          'Depth': '$depth',
          'Content-Type': 'application/xml; charset=utf-8',
          'Accept': 'application/xml, text/xml, */*',
          ...authHeaders,
        },
        responseType: ResponseType.plain,
        validateStatus: (code) => code != null && code >= 200 && code < 300,
        sendTimeout: _propfindTimeout,
        receiveTimeout: _propfindTimeout,
      ),
    );
    return parsePropfindXml(response.data?.toString() ?? '', uri);
  }

  // ---------------------------------------------------------------- 纯函数

  /// 解析 `PROPFIND` 响应：兼容 `<D:response>` / `<d:response>` / `<dav:response>`
  /// 与无命名空间前缀的写法，自动 URL 解码文件名并跳过当前目录自身节点
  static List<WebDavEntry> parsePropfindXml(String xmlBody, Uri baseUri) {
    final entries = <WebDavEntry>[];
    if (xmlBody.trim().isEmpty) return entries;

    final responsePattern = RegExp(
      '<(?:[A-Za-z_][\\w.\\-]*:)?response\\b[^>]*>([\\s\\S]*?)'
      '</(?:[A-Za-z_][\\w.\\-]*:)?response\\s*>',
      caseSensitive: false,
    );
    final basePath = _normalizePath(baseUri.path);

    for (final match in responsePattern.allMatches(xmlBody)) {
      final block = match.group(1) ?? '';
      final rawHref = _tagText(block, 'href');
      if (rawHref.isEmpty) continue;
      final uri = _resolveHref(rawHref, baseUri);
      if (uri == null) continue;

      final entryPath = _normalizePath(uri.path);
      if (entryPath == basePath || entryPath.isEmpty) continue;

      final isDirectory = _hasCollection(block) || rawHref.trim().endsWith('/');
      var entryName = _decodeName(_tagText(block, 'displayname'));
      if (entryName.isEmpty) {
        final segments =
            uri.pathSegments.where((segment) => segment.isNotEmpty).toList();
        entryName = segments.isEmpty ? '' : _decodeName(segments.last);
      }
      if (entryName.isEmpty) continue;

      final sizeText = _tagText(block, 'getcontentlength');
      entries.add(
        WebDavEntry(
          uri: uri,
          name: entryName,
          isDirectory: isDirectory,
          size: int.tryParse(sizeText),
        ),
      );
    }
    return entries;
  }

  /// 依据扩展名归类频道：视频 / 漫画包 / 小说文本
  static MediaChannel? channelOf(String fileName) {
    final ext = extensionOf(fileName);
    if (videoExtensions.contains(ext)) return MediaChannel.video;
    if (comicExtensions.contains(ext)) return MediaChannel.comic;
    if (novelExtensions.contains(ext)) return MediaChannel.novel;
    return null;
  }

  static String extensionOf(String fileName) {
    final name = fileName.split('/').last.split('\\').last;
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  static bool isVideoFile(String fileName) =>
      videoExtensions.contains(extensionOf(fileName));

  static bool isTextFile(String fileName) {
    final ext = extensionOf(fileName);
    return ext == 'txt' || ext == 'md';
  }

  static bool isEpubFile(String fileName) => extensionOf(fileName) == 'epub';

  static bool isComicArchive(String fileName) =>
      comicExtensions.contains(extensionOf(fileName));

  static bool isImageFile(String fileName) =>
      imageExtensions.contains(extensionOf(fileName));

  /// 自然序比较：`第 2 集` 排在 `第 10 集` 之前
  static int naturalCompare(String a, String b) {
    final left = _tokenize(a);
    final right = _tokenize(b);
    final length = left.length < right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final x = left[i];
      final y = right[i];
      final nx = int.tryParse(x);
      final ny = int.tryParse(y);
      if (nx != null && ny != null) {
        if (nx != ny) return nx.compareTo(ny);
      } else {
        final compare = x.toLowerCase().compareTo(y.toLowerCase());
        if (compare != 0) return compare;
      }
    }
    return left.length.compareTo(right.length);
  }

  static List<String> _tokenize(String raw) {
    final tokens = <String>[];
    final pattern = RegExp(r'\d+|\D+');
    for (final match in pattern.allMatches(raw)) {
      final token = match.group(0);
      if (token != null && token.isNotEmpty) tokens.add(token);
    }
    return tokens;
  }

  /// 搜索结果 remoteKey：`dir:<uri>` / `file:<uri>`
  static String encodeRemoteKey({
    required bool isDirectory,
    required Uri uri,
  }) {
    return '${isDirectory ? 'dir' : 'file'}:$uri';
  }

  static ({bool isDirectory, Uri uri}) decodeRemoteKey(String remoteKey) {
    final raw = remoteKey.trim();
    final split = raw.indexOf(':');
    if (split > 0) {
      final prefix = raw.substring(0, split).toLowerCase();
      if (prefix == 'dir' || prefix == 'file') {
        final body = raw.substring(split + 1);
        return (
          isDirectory: prefix == 'dir',
          uri: Uri.parse(body),
        );
      }
    }
    return (isDirectory: false, uri: Uri.parse(raw));
  }

  static String decodedFileName(Uri uri, {String fallback = ''}) {
    final segments =
        uri.pathSegments.where((segment) => segment.isNotEmpty).toList();
    if (segments.isEmpty) return fallback;
    return _decodeName(segments.last);
  }

  static String _safeFileName(String raw, {String fallback = 'cache.bin'}) {
    final name = raw.split('/').last.split('\\').last.trim();
    final cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_');
    return cleaned.isEmpty ? fallback : cleaned;
  }

  static String _tagText(String block, String tag) {
    final pattern = RegExp(
      '<(?:[A-Za-z_][\\w.\\-]*:)?$tag\\b[^>]*>([\\s\\S]*?)'
      '</(?:[A-Za-z_][\\w.\\-]*:)?$tag\\s*>',
      caseSensitive: false,
    );
    final match = pattern.firstMatch(block);
    if (match == null) return '';
    return _decodeXmlEntities(match.group(1)!.trim());
  }

  static bool _hasCollection(String block) {
    return RegExp(
      '<(?:[A-Za-z_][\\w.\\-]*:)?collection\\b',
      caseSensitive: false,
    ).hasMatch(block);
  }

  static String _decodeXmlEntities(String raw) {
    if (!raw.contains('&')) return raw;
    return raw
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&');
  }

  static String _decodeName(String raw) {
    final name = raw.trim();
    if (!name.contains('%')) return name;
    try {
      return Uri.decodeComponent(name);
    } catch (_) {
      return name;
    }
  }

  static Uri? _resolveHref(String rawHref, Uri baseUri) {
    final href = _decodeXmlEntities(rawHref.trim());
    if (href.isEmpty) return null;
    try {
      final parsed = Uri.parse(href);
      if (parsed.hasScheme) return parsed;
      return baseUri.resolveUri(parsed);
    } catch (_) {
      try {
        return baseUri.resolveUri(Uri.parse(Uri.encodeFull(href)));
      } catch (_) {
        return null;
      }
    }
  }

  static String _normalizePath(String path) {
    var normalized = path.trim();
    try {
      normalized = Uri.decodeFull(normalized);
    } catch (_) {
      // 非法百分号编码时保留原文
    }
    while (normalized.length > 1 && normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }
}
