import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/services/live_ai_subtitle_service.dart';
import 'package:omniverse/core/services/m3u8_downloader_service.dart';
import 'package:omniverse/core/sources/sniffer/drm_detector.dart';

void main() {
  group('字幕解析 .srt', () {
    test('解析时间轴、HTML 标签与多行文本', () {
      const srt = '''1
00:00:01,000 --> 00:00:03,500
<i>Hello</i> world

2
00:00:04,000 --> 00:00:06,250
第二行字幕
继续换行

3
00:01:02,500 --> 00:01:04,000
最后一句
''';

      final cues = LiveAiSubtitleService.parseSubtitleContent(srt);
      expect(cues.length, 3);

      expect(cues[0].startMs, 1000);
      expect(cues[0].endMs, 3500);
      expect(cues[0].text, 'Hello world');

      expect(cues[1].startMs, 4000);
      expect(cues[1].endMs, 6250);
      expect(cues[1].text, contains('第二行字幕'));
      expect(cues[1].text, contains('继续换行'));

      expect(cues[2].startMs, 62500);
      expect(cues[2].endMs, 64000);
    });

    test('CRLF 换行与 BOM 容错', () {
      final srt = '\uFEFF1\r\n00:00:02.000 --> 00:00:04.000\r\n字幕内容\r\n';
      final cues = LiveAiSubtitleService.parseSubtitleContent(srt);
      expect(cues.length, 1);
      expect(cues.single.startMs, 2000);
      expect(cues.single.text, '字幕内容');
    });
  });

  group('字幕解析 .vtt', () {
    test('解析 WEBVTT 头、cue 设置与实体', () {
      const vtt = '''WEBVTT

NOTE 这是注释块，不应被解析为字幕

cue-1
00:00:01.250 --> 00:00:03.000 align:start position:10%
Hello &amp; welcome

00:01:02.500 --> 00:01:04.000
- Line one
- Line two
''';

      final cues = LiveAiSubtitleService.parseSubtitleContent(vtt);
      expect(cues.length, 2);

      expect(cues[0].startMs, 1250);
      expect(cues[0].endMs, 3000);
      expect(cues[0].text, 'Hello & welcome');

      expect(cues[1].startMs, 62500);
      expect(cues[1].endMs, 64000);
      expect(cues[1].text, contains('Line one'));
      expect(cues[1].text, contains('Line two'));
    });

    test('无效字幕内容返回空列表', () {
      expect(LiveAiSubtitleService.parseSubtitleContent(''), isEmpty);
      expect(
        LiveAiSubtitleService.parseSubtitleContent('WEBVTT\n\n没有时间轴'),
        isEmpty,
      );
    });
  });

  group('按播放位置查找字幕', () {
    test('二分查找命中的字幕句', () {
      const cues = [
        SubtitleCue(startMs: 1000, endMs: 3000, text: 'A'),
        SubtitleCue(startMs: 4000, endMs: 6000, text: 'B'),
        SubtitleCue(startMs: 8000, endMs: 9000, text: 'C'),
      ];

      expect(
        LiveAiSubtitleService.findCueAt(cues, const Duration(seconds: 2))?.text,
        'A',
      );
      expect(
        LiveAiSubtitleService.findCueAt(cues, const Duration(seconds: 5))?.text,
        'B',
      );
      expect(
        LiveAiSubtitleService.findCueAt(cues, const Duration(seconds: 7)),
        isNull,
      );
      expect(
        LiveAiSubtitleService.findCueAt(cues, Duration.zero),
        isNull,
      );
    });
  });

  group('M3U8 主清单解析', () {
    test('解析多个码率子清单并挑选最高码率', () {
      const master = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
low/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=4500000,RESOLUTION=1920x1080
high/index.m3u8
''';
      final parsed = M3u8DownloaderService.parseMediaPlaylist(
        master,
        Uri.parse('https://cdn.example.com/hls/master.m3u8'),
      );

      expect(parsed.isMaster, isTrue);
      expect(parsed.segments, isEmpty);
      expect(parsed.variants.length, 2);
      expect(parsed.variants[0].bandwidth, 800000);
      expect(
        parsed.variants[1].uri.toString(),
        'https://cdn.example.com/hls/high/index.m3u8',
      );

      final best = M3u8DownloaderService.selectBestVariant(parsed.variants);
      expect(best, isNotNull);
      expect(best!.bandwidth, 4500000);
      expect(best.resolution, '1920x1080');
    });
  });

  group('M3U8 媒体清单解析（相对路径 / AES-128）', () {
    test('相对路径分片与密钥全部按清单地址解析', () {
      const media = '''#EXTM3U
#EXT-X-VERSION:3
#EXT-X-MEDIA-SEQUENCE:10
#EXT-X-KEY:METHOD=AES-128,URI="../keys/k1.bin",IV=0x0000000000000000000000000000000A
#EXTINF:6.0,
seg_001.ts
#EXTINF:4.5,
sub/seg_002.ts?token=abc
#EXT-X-ENDLIST
''';
      final parsed = M3u8DownloaderService.parseMediaPlaylist(
        media,
        Uri.parse('https://cdn.example.com/vod/ep1/index.m3u8'),
      );

      expect(parsed.isMaster, isFalse);
      expect(parsed.mediaSequence, 10);
      expect(parsed.segments.length, 2);

      final first = parsed.segments[0];
      expect(
        first.uri.toString(),
        'https://cdn.example.com/vod/ep1/seg_001.ts',
      );
      expect(
        first.keyUri.toString(),
        'https://cdn.example.com/vod/keys/k1.bin',
      );
      expect(first.keyIv, '0x0000000000000000000000000000000A');
      expect(first.durationSec, 6.0);
      expect(first.isEncrypted, isTrue);
      expect(first.extension, '.ts');

      final second = parsed.segments[1];
      expect(
        second.uri.toString(),
        'https://cdn.example.com/vod/ep1/sub/seg_002.ts?token=abc',
      );
      expect(second.durationSec, 4.5);
      expect(parsed.totalDurationSec, 10.5);
    });

    test('解析 fMP4 init 段与 .m4s 分片', () {
      const media = '''#EXTM3U
#EXT-X-VERSION:7
#EXT-X-MAP:URI="init.mp4"
#EXTINF:4.0,
seg_00001.m4s
#EXT-X-ENDLIST
''';
      final parsed = M3u8DownloaderService.parseMediaPlaylist(
        media,
        Uri.parse('https://cdn.example.com/vod/ep2/index.m3u8'),
      );
      expect(
        parsed.initSegment.toString(),
        'https://cdn.example.com/vod/ep2/init.mp4',
      );
      expect(parsed.segments.single.extension, '.m4s');
    });
  });

  group('M3U8 离线清单重写', () {
    test('分片与 AES-128 密钥改写为本地文件', () {
      const media = '''#EXTM3U
#EXT-X-MEDIA-SEQUENCE:3
#EXT-X-KEY:METHOD=AES-128,URI="key.bin"
#EXTINF:5.0,
seg_001.ts
#EXTINF:5.0,
seg_002.ts
#EXT-X-ENDLIST
''';
      final parsed = M3u8DownloaderService.parseMediaPlaylist(
        media,
        Uri.parse('https://cdn.example.com/vod/index.m3u8'),
      );
      final keyUri = parsed.segments.first.keyUri!;
      final local = M3u8DownloaderService.buildLocalPlaylist(
        parsed,
        keyFiles: {keyUri: 'key_0.bin'},
        localNames: const ['seg_00001.ts', 'seg_00002.ts'],
      );

      expect(local, contains('#EXTM3U'));
      expect(local, contains('#EXT-X-KEY:METHOD=AES-128,URI="key_0.bin"'));
      // 未声明 IV 时按 media sequence + 分片序号生成显式 IV
      expect(local, contains('IV=0x00000000000000000000000000000003'));
      expect(local, contains('IV=0x00000000000000000000000000000004'));
      expect(local, contains('seg_00001.ts'));
      expect(local, contains('seg_00002.ts'));
      expect(local, contains('#EXT-X-ENDLIST'));
    });
  });

  group('商业 DRM 强制拦截', () {
    test('FairPlay SAMPLE-AES 清单被拒绝缓存', () {
      const drm = '''#EXTM3U
#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://fps.example.com/123",KEYFORMAT="com.apple.streamingkeydelivery"
#EXTINF:6.0,
seg_001.ts
''';
      expect(
        () => M3u8DownloaderService.ensureCacheable(drm),
        throwsA(
          isA<DrmProtectedException>().having(
            (e) => e.message,
            'message',
            '检测到受保护加密流，不支持离线缓存',
          ),
        ),
      );
      expect(
        () => M3u8DownloaderService.prepareMediaPlaylist(
          drm,
          Uri.parse('https://cdn.example.com/drm/index.m3u8'),
        ),
        throwsA(isA<DrmProtectedException>()),
      );
    });

    test('Widevine KEYFORMAT 清单被拒绝缓存', () {
      const drm = '''#EXTM3U
#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES-CTR,KEYFORMAT="urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed",URI="data:text/plain;base64,AAAA"
''';
      expect(
        () => M3u8DownloaderService.ensureCacheable(drm),
        throwsA(isA<DrmProtectedException>()),
      );
    });

    test('同一清单混入 AES-128 与 SAMPLE-AES 仍被拦截', () {
      const mixed = '''#EXTM3U
#EXT-X-KEY:METHOD=AES-128,URI="key.bin"
#EXTINF:4.0,
seg_001.ts
#EXT-X-KEY:METHOD=SAMPLE-AES,KEYFORMAT="com.apple.streamingkeydelivery",URI="skd://fps.example.com/1"
#EXTINF:4.0,
seg_002.ts
''';
      expect(
        () => M3u8DownloaderService.ensureCacheable(mixed),
        throwsA(isA<DrmProtectedException>()),
      );
    });

    test('标准 AES-128 与明文流允许缓存', () {
      const aes = '''#EXTM3U
#EXT-X-KEY:METHOD=AES-128,URI="key.bin"
#EXTINF:4.0,
seg_001.ts
''';
      const plain = '''#EXTM3U
#EXTINF:4.0,
seg_001.ts
''';
      expect(
        M3u8DownloaderService.ensureCacheable(aes).verdict,
        DrmVerdict.nativePlayable,
      );
      expect(
        M3u8DownloaderService.ensureCacheable(plain).verdict,
        DrmVerdict.nativePlayable,
      );
    });
  });
}
