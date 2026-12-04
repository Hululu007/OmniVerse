import 'official_site_adapter.dart';

/// 爱奇艺官方站点适配器
///
/// 只读约定：仅读取用户本人登录后的观看记录页面 DOM，
/// 不改页面、不掩广告、不绕过付费与 DRM。
class IqiyiAdapter extends OfficialSiteAdapter {
  const IqiyiAdapter();

  @override
  String get siteKey => 'iqiyi';

  @override
  String get displayName => '爱奇艺';

  @override
  Uri get loginUrl => Uri.parse('https://www.iqiyi.com/');

  @override
  Uri get favoritesUrl => Uri.parse('https://www.iqiyi.com/u/record');

  @override
  List<String> get cookieDomains => const ['.iqiyi.com'];

  @override
  String get favoritesExtractScript => r'''
(function () {
  try {
    var out = [];
    var seen = {};

    function pick(node) {
      try {
        var isAnchor = node && node.tagName === 'A';
        var a = isAnchor ? node : node.querySelector('a[href*="/a_"], a[href*="/v_"]');
        if (!a) a = isAnchor ? node : node.querySelector('a[href]');
        if (!a) return;
        var href = (a.getAttribute('href') || '').trim();
        if (!href) return;
        if (href.indexOf('/a_') === -1 && href.indexOf('/v_') === -1) return;

        var title = '';
        var t = node.querySelector('.qy-mod-li-title, .title, h2, h3');
        if (t) title = (t.getAttribute('title') || t.textContent || '').trim();
        if (!title) title = (a.getAttribute('title') || a.textContent || '').trim();
        if (!title) return;

        var img = node.querySelector('img');
        var cover = img ? (img.getAttribute('data-src') || img.getAttribute('src') || '') : '';

        var latest = '';
        var d = node.querySelector('.qy-mod-li-info, .num, .episode, .qy-mod-li-desc');
        if (d) latest = (d.textContent || '').trim();

        var url = href;
        if (url.indexOf('http') !== 0) {
          url = url.charAt(0) === '/' ? 'https://www.iqiyi.com' + url : 'https://www.iqiyi.com/' + url;
        }
        if (seen[url]) return;
        seen[url] = 1;
        out.push({ title: title, url: url, cover: cover, latest: latest });
      } catch (e) {}
    }

    var nodes = document.querySelectorAll(
      '.qy-history-item, .qy-mod-li, .qy-record-list li, li.qy-mod-li, .qy-history-list-item'
    );
    for (var i = 0; i < nodes.length; i++) pick(nodes[i]);

    if (out.length === 0) {
      var links = document.querySelectorAll('a[href*="/a_"], a[href*="/v_"]');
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

  /// 仅弱化顶部导航与页脚外框，播放器与水印、广告位保持原样
  @override
  String get theaterCss =>
      '.qy-header, .qy-header-nav, .qy-nav, .qy-footer, .qy-header-search, '
      '.qy-header-wrap { display: none !important; }';
}
