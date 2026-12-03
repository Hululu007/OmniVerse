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
