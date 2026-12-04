import 'dart:convert';

import 'package:dio/dio.dart';

import '../../models/media_channel.dart';
import '../../models/source_config.dart';
import '../book_rule/book_rule_adapter.dart';
import '../kazumi/kazumi_adapter.dart';
import '../private/emby_adapter.dart';
import '../private/webdav_adapter.dart';

/// 规则仓库（扩展商店）中的单条规则条目
class RuleRepoEntry {
  /// 规则名称（安装后即源名称，用于匹配已安装项）
  final String name;

  /// 规则版本号，默认 `1.0`
  final String version;
  final String? author;
  final String? description;

  /// 最近更新时间（时间戳或日期字符串，仅做展示）
  final String? lastUpdate;

  /// 规则适用的内容频道
  final Set<MediaChannel> channels;

  /// 规则类型（扁平目录条目无法确定时按网页解析规则展示，安装时以实际内容校正）
  final SourceKind kind;

  /// 单规则 JSON 下载地址
  final String? downloadUrl;

  /// 内联完整的规则 JSON（合集仓库直接携带，安装时无需二次拉取）
  final Map<String, dynamic>? inlineRuleJson;

  /// 规则是否使用原生播放器直出播放地址（扁平目录元数据；
  /// 安装时若规则 JSON 未声明该字段则回填）
  final bool? useNativePlayer;

  const RuleRepoEntry({
    required this.name,
    this.version = '1.0',
    this.author,
    this.description,
    this.lastUpdate,
    this.channels = const {MediaChannel.video, MediaChannel.anime},
    this.kind = SourceKind.kazumi,
    this.downloadUrl,
    this.inlineRuleJson,
    this.useNativePlayer,
  });

  bool get hasInlineRule =>
      inlineRuleJson != null && inlineRuleJson!.isNotEmpty;

  @override
  String toString() => 'RuleRepoEntry($name v$version, ${kind.key})';
}

/// 本地安装状态
enum RuleInstallState { notInstalled, installed, updateAvailable }

/// 单条源测速结果
class SourceProbeResult {
  final bool ok;

  /// 往返延迟（毫秒），失败时可能为 null
  final int? latencyMs;
  final int? statusCode;
  final String? error;

  const SourceProbeResult({
    required this.ok,
    this.latencyMs,
    this.statusCode,
    this.error,
  });

  @override
  String toString() =>
      'SourceProbeResult(ok: $ok, ${latencyMs}ms, status: $statusCode, error: $error)';
}

/// 纯 Dart 规则仓库解析 / 安装 / 测速客户端
///
/// 支持两种仓库形态：
/// - 模式 A：扁平目录仓库（`index.json` 列出规则，单规则存放在 `<name>.json`）
/// - 模式 B：单文件合集仓库（顶层数组，或 `rules` / `sources` / `sites` 数组）
class RuleRepoClient {
  static const Duration _probeTimeout = Duration(seconds: 5);
  static const Duration _downloadTimeout = Duration(seconds: 15);

  final Dio _dio;

  RuleRepoClient({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: _downloadTimeout,
                receiveTimeout: _downloadTimeout,
                headers: const {'User-Agent': 'OmniVerse/1.0 (rule-store)'},
              ),
            );

  // ---------------------------------------------------------------- 解析

  /// 解析仓库索引（纯函数，便于离线单测）
  ///
  /// [decoded] 为本仓库索引的 JSON 解码结果，[indexUri] 为索引文件的最终地址，
  /// 用于把扁平目录仓库的相对规则文件名补全为绝对下载地址。
  List<RuleRepoEntry> parseRepoIndex(
    dynamic decoded, {
    required Uri indexUri,
  }) {
    final items = _extractItems(decoded);
    if (items.isEmpty) return const [];

    final baseDir = _baseDirOf(indexUri);
    final entries = <RuleRepoEntry>[];
    for (final raw in items) {
      if (raw is! Map) continue;
      final map = <String, dynamic>{
        for (final entry in raw.entries) entry.key.toString(): entry.value,
      };
      final name = (map['name'] ?? '').toString().trim();
      if (name.isEmpty) continue;

      final inlineRule = _inlineRuleOf(map);
      final kind = _kindOf(map);
      var downloadUrl =
          (map['downloadUrl'] ?? map['url'] ?? '').toString().trim();
      if (downloadUrl.isEmpty && inlineRule == null) {
        // 扁平目录：<baseDir>/<Uri.encodeComponent(name)>.json
        downloadUrl = '$baseDir${Uri.encodeComponent(name)}.json';
      }

      final version = (map['version'] ?? '').toString().trim();
      final rawNative = map['useNativePlayer'];
      entries.add(
        RuleRepoEntry(
          name: name,
          version: version.isEmpty ? '1.0' : version,
          author: _optionalText(map['author']),
          description: _optionalText(map['description'] ?? map['desc']),
          lastUpdate: _optionalText(
            map['lastUpdate'] ?? map['updatedAt'] ?? map['updateTime'],
          ),
          channels: _channelsOf(map, kind),
          kind: kind,
          downloadUrl: downloadUrl.isEmpty ? null : downloadUrl,
          inlineRuleJson: inlineRule,
          useNativePlayer: rawNative is bool ? rawNative : null,
        ),
      );
    }
    return entries;
  }

  /// 从索引 JSON 中取出条目数组（数组 / rules / sources / sites / 单条规则对象）
  List<dynamic> _extractItems(dynamic decoded) {
    if (decoded is List) return decoded;
    if (decoded is Map) {
      for (final key in const ['rules', 'sources', 'sites']) {
        final value = decoded[key];
        if (value is List) return value;
      }
      if ((decoded['name'] ?? '').toString().trim().isNotEmpty) {
        return [decoded];
      }
    }
    return const [];
  }

  /// 条目自身是否已经携带完整规则（模式 B）
  Map<String, dynamic>? _inlineRuleOf(Map<String, dynamic> map) {
    final apiUrl = (map['apiUrl'] ?? '').toString().trim();
    final searchUrl =
        (map['searchURL'] ?? map['searchUrl'] ?? '').toString().trim();
    final searchList = (map['searchList'] ?? '').toString().trim();
    final isBookRule = BookRule.looksLikeBookRule(map);
    final hasBookBody = isBookRule &&
        ((map['chapterList'] ?? '').toString().trim().isNotEmpty ||
            (map['imageList'] ?? map['images'] ?? '')
                .toString()
                .trim()
                .isNotEmpty ||
            (map['contentSelector'] ?? map['content'] ?? '')
                .toString()
                .trim()
                .isNotEmpty);
    if (apiUrl.isEmpty &&
        !hasBookBody &&
        (searchUrl.isEmpty || searchList.isEmpty)) {
      return null;
    }
    if (isBookRule && searchUrl.isEmpty && !hasBookBody) return null;
    return Map<String, dynamic>.from(map);
  }

  SourceKind _kindOf(Map<String, dynamic> map) {
    if ((map['apiUrl'] ?? '').toString().trim().isNotEmpty) {
      return SourceKind.maccms;
    }
    final explicit = (map['kind'] ?? map['type'] ?? '').toString().trim();
    final explicitLower = explicit.toLowerCase();
    if (explicitLower == 'bookrule' ||
        explicitLower == 'comic' ||
        explicitLower == 'novel') {
      return SourceKind.bookRule;
    }
    if (BookRule.looksLikeBookRule(map)) {
      return SourceKind.bookRule;
    }
    final searchUrl =
        (map['searchURL'] ?? map['searchUrl'] ?? '').toString().trim();
    final searchList = (map['searchList'] ?? '').toString().trim();
    if (searchUrl.isNotEmpty && searchList.isNotEmpty) {
      return SourceKind.kazumi;
    }
    for (final kind in SourceKind.values) {
      if (kind.key == explicit) return kind;
    }
    // 扁平目录仓库默认按网页解析规则处理，安装时再依实际 JSON 校正
    return SourceKind.kazumi;
  }

  Set<MediaChannel> _channelsOf(Map<String, dynamic> map, SourceKind kind) {
    final raw = map['channels'] ?? map['channel'];
    final parsed = <MediaChannel>{};
    if (raw is List) {
      for (final item in raw) {
        final key = item.toString().trim();
        for (final channel in MediaChannel.values) {
          if (channel.key == key) parsed.add(channel);
        }
      }
    } else if (raw is String && raw.trim().isNotEmpty) {
      for (final part in raw.split(RegExp(r'[,/|\s]+'))) {
        final key = part.trim();
        for (final channel in MediaChannel.values) {
          if (channel.key == key) parsed.add(channel);
        }
      }
    }
    if (parsed.isEmpty) parsed.addAll(_defaultChannels(kind, map));
    return parsed;
  }

  Set<MediaChannel> _defaultChannels(
    SourceKind kind, [
    Map<String, dynamic>? rule,
  ]) {
    if (kind == SourceKind.bookRule) {
      final channel = (rule?['channel'] ?? rule?['channels'] ?? '')
          .toString()
          .toLowerCase();
      return channel.contains('novel') || channel.contains('小说')
          ? const {MediaChannel.novel}
          : const {MediaChannel.comic};
    }
    return switch (kind) {
      SourceKind.maccms => const {MediaChannel.video, MediaChannel.anime},
      SourceKind.kazumi => const {MediaChannel.anime, MediaChannel.video},
      _ => const {MediaChannel.video},
    };
  }

  String? _optionalText(dynamic raw) {
    final text = raw?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  /// 索引地址所在目录（保留 scheme / authority，去掉文件名与查询串）
  String _baseDirOf(Uri indexUri) {
    var path = indexUri.path;
    if (!path.endsWith('/')) {
      final slash = path.lastIndexOf('/');
      path = slash >= 0 ? path.substring(0, slash + 1) : '/';
    }
    final authority = indexUri.hasAuthority
        ? '${indexUri.scheme}://${indexUri.authority}'
        : '';
    return '$authority$path';
  }

  // ---------------------------------------------------------------- 版本与状态

  /// 语义化版本号逐段数字比较：`1.10 > 1.2`、`2.0 > 1.9.9`、`1.0 == 1.0.0`
  int compareVersions(String a, String b) {
    final left = _versionSegments(a);
    final right = _versionSegments(b);
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final va = i < left.length ? left[i] : 0;
      final vb = i < right.length ? right[i] : 0;
      if (va != vb) return va > vb ? 1 : -1;
    }
    return 0;
  }

  List<int> _versionSegments(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
    if (cleaned.isEmpty) return const [0];
    return cleaned.split('.').map((segment) {
      final match = RegExp(r'^\d+').firstMatch(segment.trim());
      return match == null ? 0 : int.tryParse(match.group(0)!) ?? 0;
    }).toList();
  }

  /// 计算某个仓库条目在本机已安装列表中的状态
  RuleInstallState computeInstallState(
    RuleRepoEntry entry,
    List<SourceConfig> installed,
  ) {
    final existing = findInstalled(entry.name, installed);
    if (existing == null) return RuleInstallState.notInstalled;
    final installedVersion = installedVersionOf(existing);
    if (installedVersion.isEmpty) return RuleInstallState.installed;
    if (compareVersions(entry.version, installedVersion) > 0) {
      return RuleInstallState.updateAvailable;
    }
    return RuleInstallState.installed;
  }

  /// 按规则名查找已安装源
  SourceConfig? findInstalled(String name, List<SourceConfig> installed) {
    final target = name.trim();
    for (final source in installed) {
      if (source.name.trim() == target) return source;
    }
    return null;
  }

  /// 已安装源记录的版本号：优先取 configJson 内的 `version`
  String installedVersionOf(SourceConfig source) {
    try {
      final decoded = jsonDecode(source.configJson);
      if (decoded is Map && decoded['version'] != null) {
        final version = decoded['version'].toString().trim();
        if (version.isNotEmpty) return version;
      }
    } catch (_) {
      // configJson 不是合法 JSON 时退回数据库列
    }
    return (source.version ?? '').trim();
  }

  // ---------------------------------------------------------------- 网络

  /// 规范化仓库地址：目录地址自动补 `/index.json`，已带 `.json` 则原样使用
  static String normalizeIndexUrl(String repoUrl) {
    final trimmed = repoUrl.trim();
    if (trimmed.isEmpty) return trimmed;
    final uri = Uri.tryParse(trimmed);
    final path = (uri?.path ?? trimmed).toLowerCase();
    if (path.endsWith('.json')) return trimmed;
    return trimmed.endsWith('/')
        ? '${trimmed}index.json'
        : '$trimmed/index.json';
  }

  /// 拉取并解析仓库索引
  Future<List<RuleRepoEntry>> fetchIndex(String repoUrl) async {
    final normalized = normalizeIndexUrl(repoUrl);
    if (normalized.isEmpty) return const [];
    final response = await _dio.get<dynamic>(
      normalized,
      options: Options(
        responseType: ResponseType.plain,
        validateStatus: (code) => code != null && code >= 200 && code < 300,
      ),
    );
    dynamic decoded = response.data;
    if (decoded is String) decoded = jsonDecode(decoded);
    return parseRepoIndex(decoded, indexUri: Uri.parse(normalized));
  }

  /// 安装 / 更新一条规则，返回可直接写入 `sources` 表的 [SourceConfig]
  ///
  /// [existing] 传入同名已安装源时复用其 ID（并保留启用状态与排序），
  /// 避免重复安装产生两条记录。
  Future<SourceConfig> installEntry(
    RuleRepoEntry entry, {
    SourceConfig? existing,
    String? repoUrl,
  }) async {
    var rule = entry.inlineRuleJson == null
        ? null
        : Map<String, dynamic>.from(entry.inlineRuleJson!);
    if (rule == null) {
      final url = entry.downloadUrl?.trim() ?? '';
      if (url.isEmpty) {
        throw const FormatException('规则条目缺少下载地址');
      }
      final response = await _dio.get<dynamic>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (code) => code != null && code >= 200 && code < 300,
        ),
      );
      dynamic decoded = response.data;
      if (decoded is String) decoded = jsonDecode(decoded);
      if (decoded is! Map) {
        throw const FormatException('规则文件内容不是合法的 JSON 对象');
      }
      rule = <String, dynamic>{
        for (final item in decoded.entries) item.key.toString(): item.value,
      };
    }

    final normalized = Map<String, dynamic>.from(rule);
    normalized['name'] = entry.name;
    normalized['version'] = entry.version;
    if (entry.useNativePlayer != null &&
        !normalized.containsKey('useNativePlayer')) {
      normalized['useNativePlayer'] = entry.useNativePlayer;
    }
    final kind = _detectKind(normalized);
    final now = DateTime.now().millisecondsSinceEpoch;
    var channels = entry.channels.isEmpty
        ? _defaultChannels(kind, normalized)
        : entry.channels;
    if (kind == SourceKind.bookRule) {
      final bookRule = BookRule.fromJson(normalized);
      final bookChannels = channels
          .where(
            (channel) =>
                channel == MediaChannel.comic || channel == MediaChannel.novel,
          )
          .toSet();
      channels = bookChannels.isEmpty ? {bookRule.mediaChannel} : bookChannels;
    }

    return SourceConfig(
      id: existing?.id ?? buildStoreId(entry.name),
      kind: kind,
      name: entry.name,
      channels: channels,
      configJson: jsonEncode(normalized),
      enabled: existing?.enabled ?? true,
      sortOrder: existing?.sortOrder ?? 0,
      repoUrl: repoUrl ?? existing?.repoUrl,
      version: entry.version,
      updatedAtMs: now,
    );
  }

  /// 依规则内容判定源类型：含 `apiUrl` 为视频接口源，书漫规则按解析字段识别
  SourceKind _detectKind(Map<String, dynamic> rule) {
    if ((rule['apiUrl'] ?? '').toString().trim().isNotEmpty) {
      return SourceKind.maccms;
    }
    if (BookRule.looksLikeBookRule(rule)) {
      // 书漫规则至少需要目录 / 正文 / 图片之一，或显式声明频道
      final hasBookField = [
        'chapterList',
        'imageList',
        'images',
        'contentSelector',
        'content',
        'novelContent',
      ].any((key) => (rule[key] ?? '').toString().trim().isNotEmpty);
      final explicit =
          (rule['kind'] ?? rule['type'] ?? '').toString().trim().toLowerCase();
      final hasChannel = (rule['channel'] ?? rule['channels'] ?? '')
          .toString()
          .trim()
          .isNotEmpty;
      if (hasBookField || hasChannel || explicit == 'bookrule') {
        return SourceKind.bookRule;
      }
    }
    final parsed = KazumiRule.fromJson(rule);
    if (parsed.searchURL.isNotEmpty && parsed.searchList.isNotEmpty) {
      return SourceKind.kazumi;
    }
    throw const FormatException(
      '规则内容缺少 apiUrl、searchURL / searchList 或书漫解析字段',
    );
  }

  /// 稳定的仓库源 ID：`store_<规范化名称>`
  static String buildStoreId(String name) {
    final slug = name
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u4e00-\u9fa5]+'), '_')
        .replaceAll(RegExp('_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    if (slug.isNotEmpty) return 'store_$slug';
    var hash = 0;
    for (final unit in name.codeUnits) {
      hash = (hash * 31 + unit) & 0x3fffffff;
    }
    return 'store_$hash';
  }

  /// 源测速：视频接口源探测 `apiUrl`，网页解析规则探测 `baseURL`；
  /// Emby / Jellyfin 探测 `/System/Info/Public`，WebDAV / Alist 直接探测根地址。
  Future<SourceProbeResult> probeSourceLatency(SourceConfig config) async {
    final target = probeTargetOf(config);
    if (target == null) {
      return const SourceProbeResult(ok: false, error: '未找到可探测的地址');
    }

    final headers = probeHeadersOf(config);
    final method = probeMethodOf(config);
    final stopwatch = Stopwatch()..start();
    try {
      final response = await _sendProbe(method, target, headers);
      stopwatch.stop();
      return _resultFrom(response.statusCode, stopwatch.elapsedMilliseconds);
    } on DioException catch (primaryError) {
      // 部分站点不支持 HEAD / PROPFIND，退回 GET 容错
      stopwatch
        ..reset()
        ..start();
      try {
        final response = await _sendProbe('GET', target, headers);
        stopwatch.stop();
        return _resultFrom(
          response.statusCode,
          stopwatch.elapsedMilliseconds,
        );
      } on DioException catch (getError) {
        stopwatch.stop();
        return SourceProbeResult(
          ok: false,
          latencyMs: stopwatch.elapsedMilliseconds,
          statusCode: getError.response?.statusCode,
          error: getError.message ?? primaryError.message ?? '请求失败',
        );
      }
    }
  }

  Future<Response<dynamic>> _sendProbe(
    String method,
    String target,
    Map<String, String> headers,
  ) {
    return _dio.request<dynamic>(
      target,
      data: method == 'PROPFIND' ? _propfindProbeBody : null,
      options: Options(
        method: method,
        responseType: ResponseType.plain,
        followRedirects: true,
        headers: {
          ...headers,
          if (method == 'PROPFIND') 'Depth': '0',
          if (method == 'PROPFIND')
            'Content-Type': 'application/xml; charset=utf-8',
        },
        sendTimeout: _probeTimeout,
        receiveTimeout: _probeTimeout,
        validateStatus: (code) => code != null && code < 500,
      ),
    );
  }

  SourceProbeResult _resultFrom(int? statusCode, int latencyMs) {
    final code = statusCode ?? 0;
    final ok = code >= 200 && code < 400;
    return SourceProbeResult(
      ok: ok,
      latencyMs: latencyMs,
      statusCode: statusCode,
      error: ok ? null : 'HTTP $code',
    );
  }

  static const String _propfindProbeBody =
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/>'
      '</d:prop></d:propfind>';

  /// 测速使用的 HTTP 方法（纯函数）
  String probeMethodOf(SourceConfig config) {
    return switch (config.kind) {
      SourceKind.emby => 'GET',
      SourceKind.webdav => 'PROPFIND',
      _ => 'HEAD',
    };
  }

  /// 私有库测速请求头（纯函数）：Emby 带 `X-Emby-Token`，WebDAV 带 Basic Auth
  Map<String, String> probeHeadersOf(SourceConfig config) {
    try {
      final decoded = jsonDecode(config.configJson);
      if (decoded is! Map) return const {};
      final map = <String, dynamic>{
        for (final entry in decoded.entries) entry.key.toString(): entry.value,
      };
      if (config.kind == SourceKind.emby) {
        final token =
            (map['apiKey'] ?? map['accessToken'] ?? '').toString().trim();
        return token.isEmpty ? const {} : {'X-Emby-Token': token};
      }
      if (config.kind == SourceKind.webdav) {
        return WebDavSourceConfig.fromJson(map).authHeaders;
      }
    } catch (_) {
      // 配置损坏时按无认证头探测
    }
    return const {};
  }

  /// 取出测速目标地址（纯函数）
  String? probeTargetOf(SourceConfig config) {
    try {
      final decoded = jsonDecode(config.configJson);
      if (decoded is! Map) return null;
      final map = <String, dynamic>{
        for (final entry in decoded.entries) entry.key.toString(): entry.value,
      };
      if (config.kind == SourceKind.emby) {
        final serverUrl = EmbySourceConfig.normalizeServerUrl(
          (map['serverUrl'] ?? '').toString(),
        );
        if (!_isHttpUrl(serverUrl)) return null;
        return '$serverUrl/System/Info/Public';
      }
      if (config.kind == SourceKind.webdav) {
        final baseUrl = WebDavSourceConfig.normalizeBaseUrl(
          (map['baseUrl'] ?? '').toString(),
        );
        if (!_isHttpUrl(baseUrl)) return null;
        return baseUrl;
      }
      final apiUrl = (map['apiUrl'] ?? '').toString().trim();
      final baseURL =
          (map['baseURL'] ?? map['baseUrl'] ?? '').toString().trim();
      final target = apiUrl.isNotEmpty ? apiUrl : baseURL;
      if (target.isEmpty) return null;
      return _isHttpUrl(target) ? target : null;
    } catch (_) {
      return null;
    }
  }

  bool _isHttpUrl(String raw) {
    final lower = raw.toLowerCase();
    return lower.startsWith('http://') || lower.startsWith('https://');
  }
}
