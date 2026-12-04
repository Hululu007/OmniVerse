import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/sources/sniffer/sniffer_filter.dart';
import 'package:omniverse/core/sources/source_adapter.dart';

void main() {
  group('SnifferFilter.isCandidateMediaUrl 放行', () {
    test('识别带与不带查询参数的 HLS 地址', () {
      expect(
        SnifferFilter.isCandidateMediaUrl(
          'https://cdn.example.com/live/index.m3u8',
        ),
        isTrue,
      );
      expect(
        SnifferFilter.isCandidateMediaUrl(
          'https://cdn.example.com/live/index.m3u8?token=abc&expire=1700000000',
        ),
        isTrue,
      );
    });

    test('识别 DASH / 渐进式视频 / 分片地址', () {
      expect(
        SnifferFilter.isCandidateMediaUrl('https://cdn.example.com/m.mpd'),
        isTrue,
      );
      expect(
        SnifferFilter.isCandidateMediaUrl('https://cdn.example.com/1.mp4'),
        isTrue,
      );
      expect(
        SnifferFilter.isCandidateMediaUrl('https://cdn.example.com/1.flv'),
        isTrue,
      );
      expect(
        SnifferFilter.isCandidateMediaUrl('https://cdn.example.com/seg/1.m4s'),
        isTrue,
      );
      expect(
        SnifferFilter.isCandidateMediaUrl(
          'https://cdn.example.com/seg/1.m4s?range=0-1024',
        ),
        isTrue,
      );
    });

    test('识别大小写混合后缀', () {
      expect(
        SnifferFilter.isCandidateMediaUrl('https://CDN.Example.com/INDEX.M3U8'),
        isTrue,
      );
    });
  });

  group('SnifferFilter.isCandidateMediaUrl 拦截', () {
    test('拦截图片资源', () {
      for (final url in [
        'https://cdn.example.com/a.png',
        'https://cdn.example.com/a.jpg',
        'https://cdn.example.com/a.webp',
        'https://cdn.example.com/a.svg',
      ]) {
        expect(SnifferFilter.isCandidateMediaUrl(url), isFalse, reason: url);
      }
    });

    test('拦截脚本 / 样式 / 字体资源', () {
      for (final url in [
        'https://cdn.example.com/app.js?ver=1',
        'https://cdn.example.com/site.css',
        'https://cdn.example.com/font.woff2',
      ]) {
        expect(SnifferFilter.isCandidateMediaUrl(url), isFalse, reason: url);
      }
    });

    test('拦截统计与广告域名', () {
      for (final url in [
        'https://hm.baidu.com/hm.js?abc',
        'https://cnzz.com/stat.htm',
        'https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js',
        'https://securepubads.g.doubleclick.net/tag/js/gpt.js',
        'https://www.google-analytics.com/collect?v=1',
        'https://cdn.example.com/analytics/report.mp4',
      ]) {
        expect(SnifferFilter.isCandidateMediaUrl(url), isFalse, reason: url);
      }
    });

    test('拦截伪协议与空地址', () {
      for (final url in [
        '',
        '   ',
        'blob:https://example.com/1234',
        'data:video/mp4;base64,AAAA',
        'javascript:void(0)',
        'ftp://example.com/a.mp4',
      ]) {
        expect(SnifferFilter.isCandidateMediaUrl(url), isFalse, reason: url);
      }
    });
  });

  group('SnifferFilter.pickBestCandidate', () {
    test('优先挑选清单地址，其次完整文件，最后分片', () {
      final best = SnifferFilter.pickBestCandidate([
        'https://cdn.example.com/seg/1.m4s',
        'https://cdn.example.com/1.mp4',
        'https://cdn.example.com/index.m3u8',
        'https://cdn.example.com/logo.png',
      ]);
      expect(best.toString(), 'https://cdn.example.com/index.m3u8');
    });

    test('无候选时返回 null', () {
      expect(
        SnifferFilter.pickBestCandidate(['https://cdn.example.com/a.png']),
        isNull,
      );
    });
  });

  group('SnifferFilter.decidePlaybackRoute', () {
    final pageUrl = Uri.parse('https://play.example.com/ep/1');
    const siteKey = 'rule_demo';

    test('明文 HLS 清单 -> NativeStream', () {
      final resource = SnifferFilter.decidePlaybackRoute(
        pageUrl: pageUrl,
        siteKey: siteKey,
        mediaUrl: Uri.parse('https://cdn.example.com/index.m3u8'),
        manifestBody: '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:6
#EXTINF:6.0,
seg-1.ts
''',
        headers: const {'Referer': 'https://play.example.com/'},
      );

      expect(resource, isA<NativeStream>());
      final stream = resource as NativeStream;
      expect(stream.url.toString(), 'https://cdn.example.com/index.m3u8');
      expect(stream.headers['Referer'], 'https://play.example.com/');
    });

    test('标准 AES-128 HLS（无商业 KEYFORMAT）-> NativeStream', () {
      final resource = SnifferFilter.decidePlaybackRoute(
        pageUrl: pageUrl,
        siteKey: siteKey,
        mediaUrl: Uri.parse('https://cdn.example.com/index.m3u8'),
        manifestBody: '''
#EXTM3U
#EXT-X-KEY:METHOD=AES-128,URI="https://cdn.example.com/key.bin"
#EXTINF:6.0,
seg-1.ts
''',
      );
      expect(resource, isA<NativeStream>());
    });

    test('HLS SAMPLE-AES -> TheaterPage', () {
      final resource = SnifferFilter.decidePlaybackRoute(
        pageUrl: pageUrl,
        siteKey: siteKey,
        mediaUrl: Uri.parse('https://cdn.example.com/index.m3u8'),
        manifestBody: '''
#EXTM3U
#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://key",KEYFORMAT="com.apple.streamingkeydelivery"
#EXTINF:6.0,
seg-1.ts
''',
      );
      expect(resource, isA<TheaterPage>());
      expect((resource as TheaterPage).pageUrl, pageUrl);
      expect(resource.siteKey, siteKey);
    });

    test('DASH ContentProtection -> TheaterPage', () {
      final resource = SnifferFilter.decidePlaybackRoute(
        pageUrl: pageUrl,
        siteKey: siteKey,
        mediaUrl: Uri.parse('https://cdn.example.com/m.mpd'),
        manifestBody: '''
<MPD xmlns="urn:mpeg:dash:schema:mpd:2011">
  <Period>
    <AdaptationSet>
      <ContentProtection schemeIdUri="urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed"/>
    </AdaptationSet>
  </Period>
</MPD>
''',
      );
      expect(resource, isA<TheaterPage>());
    });

    test('EME 信号 -> TheaterPage（即使抓到明文流）', () {
      final resource = SnifferFilter.decidePlaybackRoute(
        pageUrl: pageUrl,
        siteKey: siteKey,
        mediaUrl: Uri.parse('https://cdn.example.com/index.m3u8'),
        manifestBody: '#EXTM3U\n#EXTINF:6.0,\nseg-1.ts\n',
        emeKeySystem: 'com.widevine.alpha',
      );
      expect(resource, isA<TheaterPage>());
    });

    test('无捕获流 -> TheaterPage 兜底', () {
      final resource = SnifferFilter.decidePlaybackRoute(
        pageUrl: pageUrl,
        siteKey: siteKey,
      );
      expect(resource, isA<TheaterPage>());
      expect((resource as TheaterPage).theaterCss, isNull);
    });

    test('清单缺失（拉取超时）-> TheaterPage 安全降级', () {
      final resource = SnifferFilter.decidePlaybackRoute(
        pageUrl: pageUrl,
        siteKey: siteKey,
        mediaUrl: Uri.parse('https://cdn.example.com/index.m3u8'),
      );
      expect(resource, isA<TheaterPage>());
    });

    test('渐进式 MP4 直链 -> NativeStream', () {
      final resource = SnifferFilter.decidePlaybackRoute(
        pageUrl: pageUrl,
        siteKey: siteKey,
        mediaUrl: Uri.parse('https://cdn.example.com/1.mp4'),
      );
      expect(resource, isA<NativeStream>());
    });

    test('透传影院聚焦样式到 TheaterPage', () {
      final resource = SnifferFilter.decidePlaybackRoute(
        pageUrl: pageUrl,
        siteKey: siteKey,
        theaterCss: '.site-header { display: none !important; }',
      );
      final theater = resource as TheaterPage;
      expect(theater.theaterCss, contains('.site-header'));
    });

    test('HLS 内嵌字幕被解析为绝对地址', () {
      final resource = SnifferFilter.decidePlaybackRoute(
        pageUrl: pageUrl,
        siteKey: siteKey,
        mediaUrl: Uri.parse('https://cdn.example.com/hls/index.m3u8'),
        manifestBody: '''
#EXTM3U
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="中文",URI="subs/zh.m3u8"
#EXTINF:6.0,
seg-1.ts
''',
      );
      final stream = resource as NativeStream;
      expect(stream.subtitles.single.toString(),
          'https://cdn.example.com/hls/subs/zh.m3u8');
    });
  });
}
