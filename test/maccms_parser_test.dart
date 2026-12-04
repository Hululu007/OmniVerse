import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/models/media_channel.dart';
import 'package:omniverse/core/sources/maccms/maccms_adapter.dart';
import 'package:omniverse/core/sources/source_adapter.dart';
import 'package:omniverse/core/sources/source_headers.dart';

/// 离线记录请求的 Dio 适配器（不发真实网络请求）
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.body);

  final String body;
  RequestOptions? lastRequest;
  int callCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    callCount++;
    lastRequest = options;
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.textPlainContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  const sampleJson = r'''
  {
    "code": 1,
    "list": [
      {
        "vod_id": 10086,
        "vod_name": "葬送的芙莉莲",
        "type_name": "日韩动漫",
        "vod_pic": "https://img.example.com/frieren.jpg",
        "vod_remarks": "全28集",
        "vod_year": "2023",
        "vod_tag": "奇幻,冒险",
        "vod_content": "<p>勇者一行打倒魔王之后的故事。</p>",
        "vod_play_from": "webplay$$$m3u8线路",
        "vod_play_url": "第01集$https://play.example.com/1.html#第02集$https://play.example.com/2.html$$$第01集$https://cdn.example.com/1/index.m3u8#第02集$https://cdn.example.com/2/index.m3u8"
      }
    ]
  }
  ''';

  test('MacCmsAdapter parses search payload and infers anime channel', () {
    final hits = MacCmsAdapter.parseSearchPayload(
      sampleJson,
      sourceId: 'cms_demo',
    );
    expect(hits, hasLength(1));
    expect(hits.first.remoteKey, '10086');
    expect(hits.first.channel, MediaChannel.anime);
    expect(hits.first.latestLabel, '全28集');
    expect(hits.first.year, 2023);
  });

  test('MacCmsAdapter prioritizes m3u8 road and strips HTML tags', () {
    final hit = MacCmsAdapter.parseSearchPayload(
      sampleJson,
      sourceId: 'cms_demo',
    ).first;
    final detail = MacCmsAdapter.parseDetailPayload(
      sampleJson,
      hit: hit,
      sourceId: 'cms_demo',
    );
    expect(detail.summary, '勇者一行打倒魔王之后的故事。');
    expect(detail.tags, ['奇幻', '冒险']);
    // 含 .m3u8 的线路应排在第一位
    expect(detail.roads.keys.first, 'm3u8线路');
    expect(detail.roads['m3u8线路']!.length, 2);
    expect(
      detail.roads['m3u8线路']!.first.remoteKey,
      'https://cdn.example.com/1/index.m3u8',
    );
  });

  test('MacCmsAdapter resolves m3u8 to NativeStream and html to TheaterPage',
      () async {
    final adapter = MacCmsAdapter(
      id: 'cms_demo',
      name: '测试源',
      apiUrl: 'https://cms.example.com/api.php/provide/vod/',
    );
    final nativeRes = await adapter.resolve(
      const EpisodeRef(
        sourceId: 'cms_demo',
        remoteKey: 'https://cdn.example.com/1/index.m3u8',
        title: '第01集',
        index: 0,
      ),
    );
    expect(nativeRes, isA<NativeStream>());

    final webRes = await adapter.resolve(
      const EpisodeRef(
        sourceId: 'cms_demo',
        remoteKey: 'https://play.example.com/1.html',
        title: '第01集',
        index: 0,
      ),
    );
    expect(webRes, isA<TheaterPage>());
  });

  group('适配器兼容性修复', () {
    test('默认 Dio 自带桌面浏览器 User-Agent', () {
      final dio = MacCmsAdapter.buildDefaultDio();
      expect(dio.options.headers['User-Agent'], kDefaultDesktopUserAgent);
      expect(kDefaultDesktopUserAgent, contains('Mozilla/5.0'));
      expect(kDefaultDesktopUserAgent, contains('Chrome/'));
      dio.close(force: true);
    });

    test('search / detail 合并接口地址上已有的查询参数而不是覆盖', () async {
      final recorder = _RecordingAdapter(sampleJson);
      final dio = Dio()..httpClientAdapter = recorder;
      final adapter = MacCmsAdapter(
        id: 'cms_demo',
        name: '测试源',
        apiUrl:
            'https://cms.example.com/api.php/provide/vod/?appid=abc&token=xyz',
        dio: dio,
      );

      final hits = await adapter.search('芙莉莲', page: 2);
      expect(hits, hasLength(1));

      final searchQuery = recorder.lastRequest!.uri.queryParameters;
      expect(recorder.lastRequest!.method, 'GET');
      expect(searchQuery['ac'], 'detail');
      expect(searchQuery['wd'], '芙莉莲');
      expect(searchQuery['pg'], '2');
      expect(searchQuery['appid'], 'abc');
      expect(searchQuery['token'], 'xyz');

      await adapter.detail(hits.first);
      final detailQuery = recorder.lastRequest!.uri.queryParameters;
      expect(detailQuery['ac'], 'detail');
      expect(detailQuery['ids'], '10086');
      expect(detailQuery['appid'], 'abc');
      expect(detailQuery['token'], 'xyz');
      expect(recorder.callCount, 2);
      dio.close(force: true);
    });

    test('直链 NativeStream 附带默认 UA 与 apiUrl 同源 Referer', () async {
      final adapter = MacCmsAdapter(
        id: 'cms_demo',
        name: '测试源',
        apiUrl: 'https://cms.example.com/api.php/provide/vod/',
      );

      final resource = await adapter.resolve(
        const EpisodeRef(
          sourceId: 'cms_demo',
          remoteKey: 'https://cdn.example.com/1/index.m3u8',
          title: '第01集',
          index: 0,
        ),
      );

      expect(resource, isA<NativeStream>());
      final stream = resource as NativeStream;
      expect(stream.url.toString(), 'https://cdn.example.com/1/index.m3u8');
      expect(stream.headers['User-Agent'], kDefaultDesktopUserAgent);
      expect(stream.headers['Referer'], 'https://cms.example.com/');
      expect(adapter.streamHeaders, stream.headers);
    });

    test('接口地址非法时不写入 Referer，仅保留 UA', () async {
      final adapter = MacCmsAdapter(
        id: 'cms_demo',
        name: '测试源',
        apiUrl: 'not-a-url',
      );
      final resource = await adapter.resolve(
        const EpisodeRef(
          sourceId: 'cms_demo',
          remoteKey: 'https://cdn.example.com/2/index.m3u8',
          title: '第02集',
          index: 1,
        ),
      );
      final stream = resource as NativeStream;
      expect(stream.headers['User-Agent'], kDefaultDesktopUserAgent);
      expect(stream.headers.containsKey('Referer'), isFalse);
    });
  });
}
