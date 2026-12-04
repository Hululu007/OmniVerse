import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/sources/kazumi/kazumi_adapter.dart';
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
  const sampleRule = KazumiRule(
    name: '示例番剧规则',
    baseURL: 'https://anime.example.com',
    searchURL: 'https://anime.example.com/search?q=@keyword',
    searchList: '//ul[@class="result"]/li',
    searchName: './a',
    searchResult: './a/@href',
    chapterRoads: '//div[@class="road"]',
    chapterResult: './a',
  );

  const searchHtml = '''
  <html><body>
    <ul class="result">
      <li><a href="/bangumi/101">葬送的芙莉莲</a></li>
      <li><a href="/bangumi/102">胆大党</a></li>
    </ul>
  </body></html>
  ''';

  const detailHtml = '''
  <html><body>
    <div class="road">
      <a href="/play/101-1-1">第01集</a>
      <a href="/play/101-1-2">第02集</a>
    </div>
    <div class="road">
      <a href="/play/101-2-1">第01集(备用)</a>
    </div>
  </body></html>
  ''';

  test('KazumiAdapter parses search HTML with relative URL resolution', () {
    final hits = KazumiAdapter.parseSearchHtml(
      searchHtml,
      rule: sampleRule,
      sourceId: 'kz_1',
    );
    expect(hits, hasLength(2));
    expect(hits[0].title, '葬送的芙莉莲');
    expect(hits[0].remoteKey, 'https://anime.example.com/bangumi/101');
    expect(hits[1].title, '胆大党');
  });

  test('KazumiAdapter parses multi-road episode lists', () {
    final roads = KazumiAdapter.parseChapterRoadsHtml(
      detailHtml,
      rule: sampleRule,
      sourceId: 'kz_1',
    );
    expect(roads.keys, containsAll(['线路 1', '线路 2']));
    expect(roads['线路 1']!.length, 2);
    expect(
      roads['线路 1']!.first.remoteKey,
      'https://anime.example.com/play/101-1-1',
    );
    expect(roads['线路 2']!.first.title, '第01集(备用)');
  });

  group('适配器兼容性修复', () {
    test('默认 Dio 在规则未声明 UA 时补桌面浏览器 UA，声明时以规则为准', () {
      final fallback = KazumiAdapter.buildDefaultDio(sampleRule);
      expect(fallback.options.headers['User-Agent'], kDefaultDesktopUserAgent);
      fallback.close(force: true);

      const customRule = KazumiRule(
        name: '自定义 UA 规则',
        baseURL: 'https://anime.example.com',
        searchURL: 'https://anime.example.com/search?q=@keyword',
        searchList: '//li',
        searchName: './a',
        searchResult: './a/@href',
        chapterRoads: '//div',
        chapterResult: './a',
        userAgent: 'CustomUA/9.9',
        referer: 'https://anime.example.com/',
      );
      final custom = KazumiAdapter.buildDefaultDio(customRule);
      expect(custom.options.headers['User-Agent'], 'CustomUA/9.9');
      expect(custom.options.headers['Referer'], 'https://anime.example.com/');
      custom.close(force: true);
    });

    test('usePost 为 true 时把 query 串拆成表单体发 POST 搜索', () async {
      final recorder = _RecordingAdapter(searchHtml);
      final dio = Dio()..httpClientAdapter = recorder;
      const postRule = KazumiRule(
        name: 'POST 搜索规则',
        baseURL: 'https://anime.example.com',
        searchURL: 'https://anime.example.com/search?q=@keyword&page=1',
        searchList: '//ul[@class="result"]/li',
        searchName: './a',
        searchResult: './a/@href',
        chapterRoads: '//div[@class="road"]',
        chapterResult: './a',
        usePost: true,
      );
      final adapter = KazumiAdapter(id: 'kz_post', rule: postRule, dio: dio);

      final hits = await adapter.search('芙莉莲');

      expect(hits, hasLength(2));
      expect(recorder.lastRequest!.method, 'POST');
      expect(
        recorder.lastRequest!.uri.toString(),
        'https://anime.example.com/search',
      );
      final body = recorder.lastRequest!.data.toString();
      expect(body, contains('q=${Uri.encodeComponent('芙莉莲')}'));
      expect(body, contains('page=1'));
      expect(
        recorder.lastRequest!.contentType,
        contains(Headers.formUrlEncodedContentType),
      );
      dio.close(force: true);
    });

    test('usePost 规则地址不含 query 时直接 POST 目标地址', () async {
      final recorder = _RecordingAdapter(searchHtml);
      final dio = Dio()..httpClientAdapter = recorder;
      const postRule = KazumiRule(
        name: 'POST 无 query 规则',
        baseURL: 'https://anime.example.com',
        searchURL: 'https://anime.example.com/api/search',
        searchList: '//ul[@class="result"]/li',
        searchName: './a',
        searchResult: './a/@href',
        chapterRoads: '//div[@class="road"]',
        chapterResult: './a',
        usePost: true,
      );
      final adapter = KazumiAdapter(id: 'kz_post2', rule: postRule, dio: dio);

      await adapter.search('胆大党');

      expect(recorder.lastRequest!.method, 'POST');
      expect(
        recorder.lastRequest!.uri.toString(),
        'https://anime.example.com/api/search',
      );
      expect(recorder.lastRequest!.data, isNull);
      dio.close(force: true);
    });

    test('usePost 为 false 时仍走 GET', () async {
      final recorder = _RecordingAdapter(searchHtml);
      final dio = Dio()..httpClientAdapter = recorder;
      final adapter = KazumiAdapter(id: 'kz_get', rule: sampleRule, dio: dio);

      await adapter.search('芙莉莲');

      expect(recorder.lastRequest!.method, 'GET');
      expect(recorder.lastRequest!.uri.queryParameters['q'], '芙莉莲');
      dio.close(force: true);
    });

    test('直链 NativeStream 补默认 User-Agent', () async {
      const nativeRule = KazumiRule(
        name: '原生直出规则',
        baseURL: 'https://anime.example.com',
        searchURL: 'https://anime.example.com/search?q=@keyword',
        searchList: '//li',
        searchName: './a',
        searchResult: './a/@href',
        chapterRoads: '//div',
        chapterResult: './a',
        useWebview: false,
        referer: 'https://anime.example.com/',
      );
      final adapter = KazumiAdapter(id: 'kz_native', rule: nativeRule);

      final resource = await adapter.resolve(
        const EpisodeRef(
          sourceId: 'kz_native',
          remoteKey: 'https://cdn.example.com/1/index.m3u8',
          title: '第01集',
          index: 0,
        ),
      );

      expect(resource, isA<NativeStream>());
      final stream = resource as NativeStream;
      expect(stream.headers['User-Agent'], kDefaultDesktopUserAgent);
      expect(stream.headers['Referer'], 'https://anime.example.com/');
      expect(adapter.effectiveUserAgent, kDefaultDesktopUserAgent);
    });
  });
}
