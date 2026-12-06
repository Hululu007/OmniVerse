import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/danmaku/dandanplay_client.dart';

/// 离线路由适配器：按请求 URI 返回预设响应，并记录全部请求。
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final String Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      handler(options),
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
  group('B 站公开搜索 season_id 解析', () {
    const searchJson = '''
    {
      "code": 0,
      "data": {
        "result": [
          {"type": "media_bangumi", "season_id": 28223849, "media_id": 28223849,
           "title": "葬送的芙莉莲"}
        ]
      }
    }
    ''';

    test('提取首个 season_id', () {
      expect(
        DandanplayClient.parseBilibiliSearchSeasonId(searchJson),
        28223849,
      );
    });

    test('仅有 media_id 时回退 media_id', () {
      const json = '''
      {"code":0,"data":{"result":[{"type":"media_ft","media_id":88991}]}}
      ''';
      expect(DandanplayClient.parseBilibiliSearchSeasonId(json), 88991);
    });

    test('空结果 / 非法 JSON / 非 JSON 返回 0', () {
      expect(
        DandanplayClient.parseBilibiliSearchSeasonId(
          '{"code":0,"data":{"result":[]}}',
        ),
        0,
      );
      expect(DandanplayClient.parseBilibiliSearchSeasonId('not-json'), 0);
      expect(DandanplayClient.parseBilibiliSearchSeasonId(null), 0);
      expect(DandanplayClient.parseBilibiliSearchSeasonId(''), 0);
    });
  });

  group('B 站 PGC 分集 cid 解析', () {
    const seasonJson = '''
    {
      "code": 0,
      "result": {
        "season_id": 28223849,
        "episodes": [
          {"id": 1001, "cid": 111, "title": "1"},
          {"id": 1002, "cid": 222, "title": "2"},
          {"id": 1003, "cid": 0, "title": "无效"},
          {"id": 1004, "cid": 333, "title": "3"}
        ]
      }
    }
    ''';

    test('按顺序提取全部有效 cid', () {
      expect(
        DandanplayClient.parseBilibiliSeasonEpisodeCids(seasonJson),
        [111, 222, 333],
      );
    });

    test('按 0 基 episodeIndex 提取对应 cid', () {
      expect(
        DandanplayClient.parseBilibiliSeasonEpisodeCid(
          seasonJson,
          episodeIndex: 0,
        ),
        111,
      );
      expect(
        DandanplayClient.parseBilibiliSeasonEpisodeCid(
          seasonJson,
          episodeIndex: 1,
        ),
        222,
      );
      expect(
        DandanplayClient.parseBilibiliSeasonEpisodeCid(
          seasonJson,
          episodeIndex: 2,
        ),
        333,
      );
    });

    test('越界索引收敛到首末集，空数据返回 0', () {
      expect(
        DandanplayClient.parseBilibiliSeasonEpisodeCid(
          seasonJson,
          episodeIndex: -5,
        ),
        111,
      );
      expect(
        DandanplayClient.parseBilibiliSeasonEpisodeCid(
          seasonJson,
          episodeIndex: 99,
        ),
        333,
      );
      expect(
        DandanplayClient.parseBilibiliSeasonEpisodeCid(
          '{"code":0,"result":{"episodes":[]}}',
        ),
        0,
      );
      expect(DandanplayClient.parseBilibiliSeasonEpisodeCid('bad'), 0);
    });
  });

  group('自定义免密网关', () {
    const searchJson = '''
    {
      "animes": [
        {
          "animeId": 1,
          "animeTitle": "葬送的芙莉莲",
          "episodes": [
            {"episodeId": 42, "episodeTitle": "第1话"},
            {"episodeId": 43, "episodeTitle": "第2话"}
          ]
        }
      ]
    }
    ''';

    const commentJson = '''
    {
      "count": 2,
      "comments": [
        {"p": "2.0,5,255,user", "m": "顶部弹幕"},
        {"p": "1.0,1,16777215,user", "m": "滚动弹幕"}
      ]
    }
    ''';

    test('非官方 baseUrl 免签名直连 /api/v2/search/episodes', () async {
      final adapter = _RecordingAdapter((options) {
        final path = options.uri.path;
        if (path == '/api/v2/search/episodes') return searchJson;
        if (path.startsWith('/api/v2/comment/')) return commentJson;
        return '{}';
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final client = DandanplayClient(
        baseUrl: 'https://danmaku.example.com/',
        dio: dio,
      );

      expect(client.isOfficialGateway, isFalse);
      expect(client.isPasswordlessGateway, isTrue);
      expect(client.hasCredentials, isFalse);

      final items = await client.fetchPublicDanmakuByTitle(
        title: '葬送的芙莉莲',
        episodeIndex: 0,
      );

      expect(items, hasLength(2));
      expect(items.first.timeSec, 1.0);
      expect(items.first.text, '滚动弹幕');
      expect(items.last.mode, DanmakuMode.top);
      expect(client.lastNotice, isNull);

      final searchRequest = adapter.requests.first;
      expect(searchRequest.uri.host, 'danmaku.example.com');
      expect(searchRequest.uri.path, '/api/v2/search/episodes');
      expect(searchRequest.uri.queryParameters['anime'], '葬送的芙莉莲');
      // 免密网关不携带任何签名头
      expect(searchRequest.headers.containsKey('X-AppId'), isFalse);
      expect(searchRequest.headers.containsKey('X-Signature'), isFalse);
      expect(searchRequest.headers.containsKey('X-Timestamp'), isFalse);

      final commentRequest = adapter.requests.last;
      expect(commentRequest.uri.path, '/api/v2/comment/42');
      expect(commentRequest.headers.containsKey('X-Signature'), isFalse);
      dio.close(force: true);
    });
  });

  group('官方网关下的 B 站公开弹幕兜底', () {
    const seasonJson = '''
    {
      "code": 0,
      "result": {
        "episodes": [
          {"id": 1001, "cid": 111, "title": "1"},
          {"id": 1002, "cid": 456, "title": "2"}
        ]
      }
    }
    ''';

    const xml = '''<?xml version="1.0" encoding="UTF-8"?>
<i>
  <d p="1.5,1,25,16777215,1700000000,0,abc,1">公开弹幕一</d>
  <d p="3.0,5,25,255,1700000000,0,abc,2">公开弹幕二</d>
</i>''';

    test('media_bangumi 无结果时回退 media_ft，并按集数拉取 XML', () async {
      final adapter = _RecordingAdapter((options) {
        final uri = options.uri;
        if (uri.path == '/x/web-interface/search/type') {
          final type = uri.queryParameters['search_type'];
          if (type == 'media_bangumi') {
            return '{"code":0,"data":{"result":[]}}';
          }
          return '{"code":0,"data":{"result":[{"type":"media_ft",'
              '"season_id":777,"media_id":777}]}}';
        }
        if (uri.path == '/pgc/view/web/season') {
          return seasonJson;
        }
        if (uri.host == 'comment.bilibili.com') {
          return xml;
        }
        return '{}';
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final client = DandanplayClient(dio: dio);

      expect(client.isOfficialGateway, isTrue);
      expect(client.hasCredentials, isFalse);

      final items = await client.fetchPublicDanmakuByTitle(
        title: '进击的巨人 第2季',
        episodeIndex: 1,
      );

      expect(items, hasLength(2));
      expect(items.first.text, '公开弹幕一');
      expect(items.last.mode, DanmakuMode.top);
      expect(client.lastNotice, isNull);

      final searchRequests = adapter.requests
          .where((r) => r.uri.path == '/x/web-interface/search/type')
          .toList();
      expect(searchRequests, isNotEmpty);
      expect(
        searchRequests.map((r) => r.uri.queryParameters['search_type']),
        containsAll(['media_bangumi', 'media_ft']),
      );

      final biliRequest =
          adapter.requests.firstWhere((r) => r.uri.host == 'api.bilibili.com');
      expect(biliRequest.headers['Referer'], 'https://www.bilibili.com/');
      expect(
        biliRequest.headers['User-Agent'],
        contains('Mozilla/5.0'),
      );

      final seasonRequest = adapter.requests.firstWhere(
        (r) => r.uri.path == '/pgc/view/web/season',
      );
      expect(seasonRequest.uri.queryParameters['season_id'], '777');

      // episodeIndex = 1 → 第二集 cid 456
      final xmlRequest = adapter.requests.firstWhere(
        (r) => r.uri.host == 'comment.bilibili.com',
      );
      expect(xmlRequest.uri.path, '/456.xml');
      dio.close(force: true);
    });

    test('全部接口异常时安全返回空列表', () async {
      final adapter = _RecordingAdapter((_) => 'server-error');
      final dio = Dio()..httpClientAdapter = adapter;
      final client = DandanplayClient(dio: dio);

      final items = await client.fetchPublicDanmakuByTitle(title: '不存在的番剧');
      expect(items, isEmpty);
      expect(client.lastNotice, isNotNull);
      dio.close(force: true);
    });

    test('空标题不发请求', () async {
      final adapter = _RecordingAdapter((_) => '{}');
      final dio = Dio()..httpClientAdapter = adapter;
      final client = DandanplayClient(dio: dio);

      expect(await client.fetchPublicDanmakuByTitle(title: '   '), isEmpty);
      expect(adapter.requests, isEmpty);
      dio.close(force: true);
    });
  });
}
