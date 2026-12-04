import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/sources/official/official_site_registry.dart';

void main() {
  final bilibili = OfficialSiteRegistry.byKey('bilibili')!;
  final tencent = OfficialSiteRegistry.byKey('tencent')!;
  final iqiyi = OfficialSiteRegistry.byKey('iqiyi')!;

  group('官方站点适配器元数据', () {
    test('注册表包含三个官方站点且 key 唯一', () {
      expect(OfficialSiteRegistry.all.length, 3);
      final keys = OfficialSiteRegistry.all.map((e) => e.siteKey).toSet();
      expect(keys, {'bilibili', 'tencent', 'iqiyi'});
    });

    test('哔哩哔哩元数据', () {
      expect(bilibili.siteKey, 'bilibili');
      expect(bilibili.displayName, '哔哩哔哩');
      expect(
          bilibili.loginUrl.toString(), 'https://passport.bilibili.com/login');
      expect(bilibili.favoritesUrl.toString(), 'https://space.bilibili.com/');
      expect(bilibili.cookieDomains, contains('.bilibili.com'));
      expect(bilibili.theaterCss, isNotEmpty);
    });

    test('腾讯视频元数据', () {
      expect(tencent.siteKey, 'tencent');
      expect(tencent.displayName, '腾讯视频');
      expect(tencent.loginUrl.toString(), 'https://v.qq.com/');
      expect(
          tencent.favoritesUrl.toString(), 'https://v.qq.com/biu/u/history/');
      expect(tencent.cookieDomains, containsAll(['.qq.com', '.v.qq.com']));
      expect(tencent.theaterCss, isNotEmpty);
    });

    test('爱奇艺元数据', () {
      expect(iqiyi.siteKey, 'iqiyi');
      expect(iqiyi.displayName, '爱奇艺');
      expect(iqiyi.loginUrl.toString(), 'https://www.iqiyi.com/');
      expect(iqiyi.favoritesUrl.toString(), 'https://www.iqiyi.com/u/record');
      expect(iqiyi.cookieDomains, contains('.iqiyi.com'));
      expect(iqiyi.theaterCss, isNotEmpty);
    });

    test('影院样式只做隐藏，不触碰水印 / 广告选择器', () {
      for (final adapter in OfficialSiteRegistry.all) {
        expect(adapter.theaterCss, contains('display: none'));
        expect(adapter.theaterCss.toLowerCase(), isNot(contains('watermark')));
        expect(adapter.theaterCss.toLowerCase(), isNot(contains('advert')));
      }
    });

    test('收藏提取脚本是只读的（不含写入 / 上传调用）', () {
      for (final adapter in OfficialSiteRegistry.all) {
        final script = adapter.favoritesExtractScript;
        expect(script, contains('JSON.stringify'));
        expect(script, isNot(contains('innerHTML =')));
        expect(script, isNot(contains('localStorage')));
        expect(script, isNot(contains('document.cookie')));
        expect(script, isNot(contains('fetch(')));
      }
    });
  });

  group('parseFavorites - 正常列表', () {
    test('List<Map> 输入', () {
      final favorites = bilibili.parseFavorites([
        {
          'title': '进击的巨人',
          'url': 'https://www.bilibili.com/video/BV1xx411c7mD',
          'cover': 'https://i0.hdslb.com/cover.jpg',
          'latest': '更新至 12 话',
        },
        {
          'title': '孤独摇滚',
          'url': 'https://www.bilibili.com/video/BV1yy411c7mE',
        },
      ]);

      expect(favorites.length, 2);
      expect(favorites.first.siteKey, 'bilibili');
      expect(favorites.first.title, '进击的巨人');
      expect(
        favorites.first.pageUrl.toString(),
        'https://www.bilibili.com/video/BV1xx411c7mD',
      );
      expect(favorites.first.posterUrl, 'https://i0.hdslb.com/cover.jpg');
      expect(favorites.first.latestEpisodeLabel, '更新至 12 话');
      expect(favorites.last.posterUrl, isNull);
      expect(favorites.last.latestEpisodeLabel, isNull);
    });

    test('腾讯 / 爱奇艺同样可解析', () {
      final tc = tencent.parseFavorites([
        {'title': '三体', 'url': 'https://v.qq.com/x/cover/abc.html'},
      ]);
      expect(tc.single.siteKey, 'tencent');

      final iq = iqiyi.parseFavorites([
        {'title': '狂飙', 'url': 'https://www.iqiyi.com/v_abc.html'},
      ]);
      expect(iq.single.siteKey, 'iqiyi');
    });
  });

  group('parseFavorites - JSON 字符串', () {
    test('解析 evaluateJavascript 返回的 JSON 字符串', () {
      const raw =
          '[{"title":"葬送的芙莉莲","url":"https://www.bilibili.com/video/BV1zz","latest":"第 28 话"}]';
      final favorites = bilibili.parseFavorites(raw);
      expect(favorites.length, 1);
      expect(favorites.single.title, '葬送的芙莉莲');
      expect(favorites.single.latestEpisodeLabel, '第 28 话');
    });

    test('兼容 { data: [...] } 包装结构', () {
      const raw =
          '{"data":[{"name":"药屋少女的呢喃","link":"https://www.bilibili.com/video/BV1aa"}]}';
      final favorites = bilibili.parseFavorites(raw);
      expect(favorites.length, 1);
      expect(favorites.single.title, '药屋少女的呢喃');
    });

    test('空字符串与非法 JSON 返回空列表', () {
      expect(bilibili.parseFavorites(''), isEmpty);
      expect(bilibili.parseFavorites('not-json'), isEmpty);
      expect(bilibili.parseFavorites(null), isEmpty);
      expect(bilibili.parseFavorites(42), isEmpty);
    });
  });

  group('parseFavorites - 相对路径补全', () {
    test('站内绝对路径补全为官方站点域名', () {
      final favorites = bilibili.parseFavorites([
        {'title': '番剧 A', 'url': '/video/BV1rel'},
        {'title': '番剧 B', 'url': 'video/BV1rel2'},
      ]);
      expect(favorites.length, 2);
      expect(
        favorites.first.pageUrl.toString(),
        'https://space.bilibili.com/video/BV1rel',
      );
      expect(
        favorites.last.pageUrl.toString(),
        'https://space.bilibili.com/video/BV1rel2',
      );
    });

    test('协议相对地址补全为 https', () {
      final favorites = tencent.parseFavorites([
        {'title': '纪录片', 'url': '//v.qq.com/x/cover/xyz.html'},
      ]);
      expect(
        favorites.single.pageUrl.toString(),
        'https://v.qq.com/x/cover/xyz.html',
      );
    });

    test('封面相对路径同样补全', () {
      final favorites = iqiyi.parseFavorites([
        {
          'title': '喜剧之王',
          'url': 'https://www.iqiyi.com/v_1.html',
          'cover': '/pic/cover.jpg',
        },
      ]);
      expect(
        favorites.single.posterUrl,
        'https://www.iqiyi.com/pic/cover.jpg',
      );
    });
  });

  group('parseFavorites - 脏数据容错', () {
    test('过滤缺字段 / 非法协议 / 重复项', () {
      final favorites = iqiyi.parseFavorites([
        {'title': '正常条目', 'url': 'https://www.iqiyi.com/v_ok.html'},
        {'title': '', 'url': 'https://www.iqiyi.com/v_empty.html'},
        {'url': 'https://www.iqiyi.com/v_notitle.html'},
        {'title': '无链接'},
        {'title': '脚本链接', 'url': 'javascript:void(0)'},
        {'title': '重复条目', 'url': 'https://www.iqiyi.com/v_ok.html'},
        'not-a-map',
        null,
        123,
      ]);

      expect(favorites.length, 1);
      expect(favorites.single.title, '正常条目');
    });

    test('数字与布尔字段被安全转换为字符串', () {
      final favorites = bilibili.parseFavorites([
        {'title': 2024, 'url': 'https://www.bilibili.com/video/BV1num'},
      ]);
      expect(favorites.single.title, '2024');
    });
  });

  group('OfficialSiteRegistry 查找', () {
    test('byKey 命中', () {
      expect(OfficialSiteRegistry.byKey('bilibili')?.displayName, '哔哩哔哩');
      expect(OfficialSiteRegistry.byKey('tencent')?.displayName, '腾讯视频');
      expect(OfficialSiteRegistry.byKey('iqiyi')?.displayName, '爱奇艺');
    });

    test('未知 key 返回 null', () {
      expect(OfficialSiteRegistry.byKey('youku'), isNull);
      expect(OfficialSiteRegistry.byKey(''), isNull);
      expect(OfficialSiteRegistry.byKey(null), isNull);
    });

    test('本机 Cookie 检测在无插件环境下安全返回 false', () async {
      final status = await OfficialSiteRegistry.localConnectionStatus();
      expect(status.keys, containsAll(['bilibili', 'tencent', 'iqiyi']));
      expect(status.values.every((connected) => connected == false), isTrue);
    });
  });
}
