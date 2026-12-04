import 'dart:convert';

import '../source_adapter.dart';

/// 从官方站点“我的追剧 / 收藏”页提取的条目
class OfficialFavorite {
  final String siteKey;
  final String title;
  final Uri pageUrl;
  final String? posterUrl;
  final String? latestEpisodeLabel;

  const OfficialFavorite({
    required this.siteKey,
    required this.title,
    required this.pageUrl,
    this.posterUrl,
    this.latestEpisodeLabel,
  });
}

/// 官方视频站点适配器抽象（B站 / 腾讯视频 / 爱奇艺 / 优酷 / 芒果TV）
/// 边界约定：仅读取用户本人登录后的收藏列表、检测明文/DRM 流与记录进度；
/// 不拦截广告、不去除水印、不规避 DRM、不将 Cookie 同步至云端。
abstract class OfficialSiteAdapter {
  const OfficialSiteAdapter();

  String get siteKey; // 'bilibili' | 'tencent' | 'iqiyi'
  String get displayName;
  Uri get loginUrl;
  Uri get favoritesUrl;
  List<String> get cookieDomains;

  /// 在已登录 WebView 中只读提取收藏列表的 JS 脚本
  String get favoritesExtractScript;

  /// 解析提取脚本返回的 JSON 数据
  List<OfficialFavorite> parseFavorites(dynamic jsResult);

  /// 官方 App 跳转深链（可选）
  Uri? deepLink(EpisodeRef ep) => null;

  /// 影院模式 CSS：仅隐藏非播放器导航与推荐栏，保留平台水印与广告
  String get theaterCss;
}

/// 官方收藏条目解析辅助器
///
/// 兼容 `evaluateJavascript` 返回的 JSON 字符串、直接传入的 `List` 以及
/// `{ data: [...] }` / `{ list: [...] }` 这类包装结构；自动过滤脏数据并
/// 把相对地址补全为绝对地址。
class OfficialFavoritesParser {
  OfficialFavoritesParser._();

  static List<OfficialFavorite> parse(
    dynamic jsResult, {
    required String siteKey,
    required Uri baseUrl,
  }) {
    final items = normalizeList(jsResult);
    final result = <OfficialFavorite>[];
    final seen = <String>{};

    for (final item in items) {
      if (item is! Map) continue;

      final title =
          stringOf(item, const ['title', 'name', 'videoName', 'albumName']);
      if (title.isEmpty) continue;

      final rawUrl =
          stringOf(item, const ['url', 'link', 'href', 'pageUrl', 'shareUrl']);
      if (rawUrl.isEmpty) continue;

      final pageUrl = resolveUrl(rawUrl, baseUrl);
      if (pageUrl == null) continue;
      if (!seen.add(pageUrl.toString())) continue;

      final cover = resolveUrl(
        stringOf(item, const ['cover', 'poster', 'pic', 'image', 'img']),
        baseUrl,
      );
      final latest = stringOf(
        item,
        const [
          'latest',
          'latestEpisode',
          'latestEpisodeLabel',
          'update',
          'episode',
          'desc',
        ],
      );

      result.add(
        OfficialFavorite(
          siteKey: siteKey,
          title: title,
          pageUrl: pageUrl,
          posterUrl: cover?.toString(),
          latestEpisodeLabel: latest.isEmpty ? null : latest,
        ),
      );
    }

    return result;
  }

  /// 把脚本返回值规整成可遍历的条目列表
  static List<dynamic> normalizeList(dynamic jsResult) {
    dynamic decoded = jsResult;
    if (decoded is String) {
      final text = decoded.trim();
      if (text.isEmpty) return const [];
      try {
        decoded = jsonDecode(text);
      } catch (_) {
        return const [];
      }
    }

    if (decoded is Map) {
      for (final key in const ['data', 'list', 'items', 'result', 'records']) {
        final value = decoded[key];
        if (value is List) return value;
      }
      return [decoded];
    }
    if (decoded is List) return decoded;
    return const [];
  }

  /// 取首个非空的字符串字段
  static String stringOf(Map<dynamic, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value == null) continue;
      final text = value.toString().trim();
      if (text.isNotEmpty && text != 'null' && text != 'undefined') {
        return text;
      }
    }
    return '';
  }

  /// 相对地址补全为绝对地址；非法或伪协议返回 null
  static Uri? resolveUrl(String raw, Uri baseUrl) {
    final text = raw.trim();
    if (text.isEmpty) return null;

    final lower = text.toLowerCase();
    if (lower.startsWith('javascript:') ||
        lower.startsWith('about:') ||
        lower.startsWith('data:') ||
        lower == '#') {
      return null;
    }

    Uri parsed;
    try {
      if (lower.startsWith('//')) {
        parsed = Uri.parse('${baseUrl.scheme}:$text');
      } else if (lower.startsWith('http://') || lower.startsWith('https://')) {
        parsed = Uri.parse(text);
      } else {
        parsed = baseUrl.resolve(text);
      }
    } catch (_) {
      return null;
    }

    if (!parsed.hasScheme) return null;
    final scheme = parsed.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    if (parsed.host.isEmpty) return null;
    return parsed;
  }
}
