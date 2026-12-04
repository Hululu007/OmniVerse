import 'official_site_adapter.dart';

/// 哔哩哔哩官方站点适配器
///
/// 只读约定：
/// - 仅在用户本人已登录的 WebView 页面中读取 DOM 上的追番/收藏条目
/// - 不注入写操作、不修改页面结构、不绕过任何权限或付费限制
class BilibiliAdapter extends OfficialSiteAdapter {
  const BilibiliAdapter();

  @override
  String get siteKey => 'bilibili';

  @override
  String get displayName => '哔哩哔哩';

  @override
  Uri get loginUrl => Uri.parse('https://passport.bilibili.com/login');

  @override
  Uri get favoritesUrl => Uri.parse('https://space.bilibili.com/');

  @override
  List<String> get cookieDomains => const ['.bilibili.com'];

  @override
  String get favoritesExtractScript => r'''
(function () {
  try {
    var out = [];
    var seen = {};

    function pick(node) {
      try {
        var isAnchor = node && node.tagName === 'A';
        var a = isAnchor ? node : node.querySelector('a[href*="/video/"]');
        if (!a) a = isAnchor ? node : node.querySelector('a[href]');
        if (!a) return;
        var href = (a.getAttribute('href') || '').trim();
        if (!href || href.indexOf('/video/') === -1) return;

        var title = '';
        var t = node.querySelector('.bili-video-card__info--tit, .title');
        if (t) title = (t.getAttribute('title') || t.textContent || '').trim();
        if (!title) title = (a.getAttribute('title') || a.textContent || '').trim();
        if (!title) return;

        var img = node.querySelector('img');
        var cover = img ? (img.getAttribute('data-src') || img.getAttribute('src') || '') : '';

        var latest = '';
        var d = node.querySelector('.bili-video-card__stats__duration, .duration');
        if (d) latest = (d.textContent || '').trim();

        var url = href;
        if (url.indexOf('http') !== 0) {
          url = url.charAt(0) === '/'
            ? 'https://space.bilibili.com' + url
            : 'https://space.bilibili.com/' + url;
        }
        if (seen[url]) return;
        seen[url] = 1;
        out.push({ title: title, url: url, cover: cover, latest: latest });
      } catch (e) {}
    }

    var nodes = document.querySelectorAll(
      '.bili-video-card, .bili-video-card__wrap, .small-item, .video-card, li.video-item'
    );
    for (var i = 0; i < nodes.length; i++) pick(nodes[i]);

    if (out.length === 0) {
      var links = document.querySelectorAll('a[href*="/video/"]');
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

  /// 仅弱化顶部站内导航与页脚，聚焦播放器区域；
  /// 绝不隐藏水印、广告容器或会员相关元素。
  @override
  String get theaterCss =>
      '.bili-header, .bili-header__bar, .header-channel, .bili-footer, '
      '.nav-mask, .mini-header { display: none !important; }';
}
