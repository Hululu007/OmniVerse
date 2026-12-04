import 'official_site_adapter.dart';

/// 腾讯视频官方站点适配器
///
/// 只读约定：仅读取用户本人登录后的观看记录 / 追剧列表页面 DOM，
/// 不改页面、不掩广告、不绕过付费与 DRM。
class TencentVideoAdapter extends OfficialSiteAdapter {
  const TencentVideoAdapter();

  @override
  String get siteKey => 'tencent';

  @override
  String get displayName => '腾讯视频';

  @override
  Uri get loginUrl => Uri.parse('https://v.qq.com/');

  @override
  Uri get favoritesUrl => Uri.parse('https://v.qq.com/biu/u/history/');

  @override
  List<String> get cookieDomains => const ['.qq.com', '.v.qq.com'];

  @override
  String get favoritesExtractScript => r'''
(function () {
  try {
    var out = [];
    var seen = {};

    function pick(node) {
      try {
        var isAnchor = node && node.tagName === 'A';
        var a = isAnchor ? node : node.querySelector('a[href*="/x/cover/"], a[href*="/x/page/"]');
        if (!a) a = isAnchor ? node : node.querySelector('a[href]');
        if (!a) return;
        var href = (a.getAttribute('href') || '').trim();
        if (!href) return;
        if (href.indexOf('/x/cover/') === -1 && href.indexOf('/x/page/') === -1) return;

        var title = '';
        var t = node.querySelector('.title, .video-title, .mod_title, h2, h3');
        if (t) title = (t.getAttribute('title') || t.textContent || '').trim();
        if (!title) title = (a.getAttribute('title') || a.textContent || '').trim();
        if (!title) return;

        var img = node.querySelector('img');
        var cover = img ? (img.getAttribute('data-src') || img.getAttribute('src') || '') : '';

        var latest = '';
        var d = node.querySelector('.update, .episode, .num, .mod_episode');
        if (d) latest = (d.textContent || '').trim();

        var url = href;
        if (url.indexOf('http') !== 0) {
          url = url.charAt(0) === '/' ? 'https://v.qq.com' + url : 'https://v.qq.com/' + url;
        }
        if (seen[url]) return;
        seen[url] = 1;
        out.push({ title: title, url: url, cover: cover, latest: latest });
      } catch (e) {}
    }

    var nodes = document.querySelectorAll(
      '.history-item, .mod_item, .list_item, .figure, li.item, .history_list_item'
    );
    for (var i = 0; i < nodes.length; i++) pick(nodes[i]);

    if (out.length === 0) {
      var links = document.querySelectorAll('a[href*="/x/cover/"], a[href*="/x/page/"]');
      for (var j = 0; j < links.length; j++) pick(links[j]);
    }
    return JSON.stringify(out);
  } catch (e) {
    return '[]';
  }
})();
''';

  @override
  List<OfficialFavorite> parseFavorites(dynamic jsResult) {
    return OfficialFavoritesParser.parse(
      jsResult,
      siteKey: siteKey,
      baseUrl: favoritesUrl,
    );
  }

  /// 仅弱化顶部站点导航与页脚外框，播放器与水印、广告位保持原样
  @override
  String get theaterCss =>
      '.site_header, .site_header_nav, .site-nav, .mod_header, .site_footer, '
      '.mod_footer, .txp_nav { display: none !important; }';
}
