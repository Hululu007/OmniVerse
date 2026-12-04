import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/models/media_channel.dart';
import 'package:omniverse/core/models/source_config.dart';
import 'package:omniverse/core/services/cloud_sync_service.dart';
import 'package:omniverse/core/sources/private/emby_adapter.dart';
import 'package:omniverse/core/sources/private/webdav_adapter.dart';
import 'package:omniverse/core/sources/source_adapter.dart';
import 'package:omniverse/core/sources/store/rule_repo_client.dart';

void main() {
  group('EmbySourceConfig 配置规范化', () {
    test('serverUrl 去掉尾部斜杠，类型回退到 emby', () {
      expect(
        EmbySourceConfig.normalizeServerUrl(' https://media.example.com/// '),
        'https://media.example.com',
      );
      final config = EmbySourceConfig.fromJson({
        'serverUrl': 'https://media.example.com/',
        'accessToken': ' token-1 ',
        'userId': ' user-1 ',
      });
      expect(config.serverUrl, 'https://media.example.com');
      expect(config.apiKey, 'token-1');
      expect(config.userId, 'user-1');
      expect(config.serverType, EmbySourceConfig.serverTypeEmby);
      expect(config.isJellyfin, isFalse);
    });

    test('toJson 只保留非空凭据字段并可无损读回', () {
      const config = EmbySourceConfig(
        serverUrl: 'https://media.example.com',
        apiKey: 'token-1',
        serverType: EmbySourceConfig.serverTypeJellyfin,
      );
      final json = config.toJson();
      expect(json.containsKey('userId'), isFalse);
      expect(json['serverType'], 'jellyfin');

      final restored = EmbySourceConfig.fromJson(json);
      expect(restored.serverUrl, config.serverUrl);
      expect(restored.apiKey, config.apiKey);
      expect(restored.isJellyfin, isTrue);
    });
  });

  group('EmbyAdapter 搜索 JSON 解析', () {
    final raw = jsonEncode({
      'Items': [
        {
          'Id': 'mv1',
          'Name': '流浪地球',
          'Type': 'Movie',
          'ProductionYear': 2019,
          'Genres': ['科幻', '冒险'],
          'ImageTags': {'Primary': 'tag-mv1'},
        },
        {
          'Id': 'sr1',
          'Name': '进击的巨人',
          'Type': 'Series',
          'ProductionYear': 2013,
          'Genres': ['动画', 'Action'],
          'ImageTags': {'Primary': 'tag-sr1'},
        },
        {'Id': '', 'Name': '缺少 ID'},
        {'Id': 'x2', 'Name': '   '},
        'not-a-map',
      ],
    });

    test('Movie / Series 正确生成命中项、频道与封面 URL', () {
      final hits = EmbyAdapter.parseSearchJson(
        raw,
        sourceId: 'src_emby',
        serverUrl: 'https://media.example.com/',
        apiKey: 'secret-token',
      );

      expect(hits.length, 2);

      final movie = hits[0];
      expect(movie.sourceId, 'src_emby');
      expect(movie.title, '流浪地球');
      expect(movie.remoteKey, 'movie:mv1');
      expect(movie.channel, MediaChannel.video);
      expect(movie.year, 2019);
      expect(movie.latestLabel, '电影');
      expect(
        movie.posterUrl,
        'https://media.example.com/Items/mv1/Images/Primary'
        '?maxWidth=480&api_key=secret-token',
      );

      final series = hits[1];
      expect(series.remoteKey, 'series:sr1');
      expect(series.channel, MediaChannel.anime);
      expect(series.latestLabel, '剧集');
      expect(series.posterUrl, contains('/Items/sr1/Images/Primary?maxWidth=480'));
    });

    test('缺少 apiKey 时封面不带 api_key，脏数据不抛异常', () {
      final hits = EmbyAdapter.parseSearchJson(
        jsonEncode({
          'Items': [
            {'Id': 'a1', 'Name': '无 Key 条目', 'Type': 'Movie'},
          ],
        }),
        sourceId: 's',
        serverUrl: 'https://media.example.com',
      );
      expect(hits.single.posterUrl, isNot(contains('api_key')));
      expect(
        EmbyAdapter.parseSearchJson('not-json', sourceId: 's'),
        isEmpty,
      );
      expect(
        EmbyAdapter.parseSearchJson('{"foo":1}', sourceId: 's'),
        isEmpty,
      );
      expect(EmbyAdapter.parseSearchJson('[]', sourceId: 's'), isEmpty);
    });

    test('remoteKey 编码 / 解码保持类型，裸 ID 按 Movie 兼容', () {
      expect(EmbyAdapter.encodeRemoteKey('Series', ' abc '), 'series:abc');
      final decoded = EmbyAdapter.decodeRemoteKey('series:abc');
      expect(decoded.type, 'series');
      expect(decoded.itemId, 'abc');
      expect(EmbyAdapter.extractItemId('episode:99'), '99');
      expect(EmbyAdapter.extractItemId('raw-id'), 'raw-id');
    });
  });

  group('EmbyAdapter 剧集按季分组', () {
    test('ParentIndexNumber 分季、IndexNumber 排序、缺失标题自动补全', () {
      final roads = EmbyAdapter.parseEpisodesJson(
        jsonEncode({
          'Items': [
            {
              'Id': 'e3',
              'Name': '第 3 集',
              'IndexNumber': 3,
              'ParentIndexNumber': 1,
            },
            {
              'Id': 'e1',
              'Name': '第 1 集',
              'IndexNumber': 1,
              'ParentIndexNumber': 1,
            },
            {'Id': 's2e1', 'IndexNumber': 1, 'ParentIndexNumber': 2},
            {'Id': 'sp1', 'Name': '特别篇', 'IndexNumber': 1},
            {'Id': '', 'IndexNumber': 9, 'ParentIndexNumber': 1},
            'oops',
          ],
        }),
        sourceId: 'src_emby',
      );

      expect(roads.keys.toList(), ['第 1 季', '第 2 季', '正片']);

      final season1 = roads['第 1 季']!;
      expect(season1.map((e) => e.title).toList(), ['第 1 集', '第 3 集']);
      expect(season1.map((e) => e.index).toList(), [0, 1]);
      expect(season1.first.remoteKey, 'episode:e1');
      expect(season1.first.roadName, '第 1 季');
      expect(season1.first.sourceId, 'src_emby');

      expect(roads['第 2 季']!.single.title, '第 1 集');
      expect(roads['正片']!.single.title, '特别篇');
    });

    test('非法 JSON 返回空线路表', () {
      expect(
        EmbyAdapter.parseEpisodesJson('<html>error</html>', sourceId: 's'),
        isEmpty,
      );
      expect(
        EmbyAdapter.parseEpisodesJson('{"Items":[]}', sourceId: 's'),
        isEmpty,
      );
    });
  });

  group('EmbyAdapter 直链生成与适配器契约', () {
    test('buildStreamUri 指向 /Videos/<id>/stream?static=true&api_key=...', () {
      final uri = EmbyAdapter.buildStreamUri(
        serverUrl: 'https://media.example.com/',
        itemId: '77',
        apiKey: 'abc def',
      );
      expect(
        uri.toString(),
        'https://media.example.com/Videos/77/stream'
        '?static=true&api_key=abc+def',
      );
    });

    test('resolve 返回 NativeStream 并携带 X-Emby-Token 头', () async {
      final adapter = EmbyAdapter(
        id: 'src_emby',
        name: '家庭影音库',
        config: const EmbySourceConfig(
          serverUrl: 'https://media.example.com',
          apiKey: 'token-1',
        ),
      );

      expect(adapter.kind, SourceKind.emby);
      expect(
        adapter.channels,
        containsAll(<MediaChannel>[
          MediaChannel.video,
          MediaChannel.anime,
        ]),
      );

      final resource = await adapter.resolve(
        const EpisodeRef(
          sourceId: 'src_emby',
          remoteKey: 'episode:99',
          title: '第 1 集',
          index: 0,
        ),
      );
      expect(resource, isA<NativeStream>());
      final stream = resource as NativeStream;
      expect(
        stream.url.toString(),
        'https://media.example.com/Videos/99/stream'
        '?static=true&api_key=token-1',
      );
      expect(stream.headers['X-Emby-Token'], 'token-1');
      expect(
        stream.headers['X-Emby-Authorization'],
        contains('MediaBrowser Client="OmniVerse"'),
      );
    });

    test('Movie 详情直接构建原盘直连单集线路', () async {
      final adapter = EmbyAdapter(
        id: 'src_emby',
        name: '家庭影音库',
        config: const EmbySourceConfig(
          serverUrl: 'https://media.example.com',
          apiKey: 'token-1',
        ),
      );
      final detail = await adapter.detail(
        const SearchHit(
          sourceId: 'src_emby',
          channel: MediaChannel.video,
          remoteKey: 'movie:mv1',
          title: '流浪地球',
        ),
      );
      expect(detail.roads.keys.toList(), ['原盘直连']);
      final episode = detail.roads['原盘直连']!.single;
      expect(episode.remoteKey, 'episode:mv1');
      expect(episode.title, '流浪地球');
      expect(episode.index, 0);
    });

    test('fromConfigJson 读取 Jellyfin 配置', () {
      final adapter = EmbyAdapter.fromConfigJson(
        id: 'jf',
        name: 'Jellyfin',
        configJson: jsonEncode({
          'serverUrl': 'https://jf.example.com/',
          'apiKey': 'jf-token',
          'serverType': 'jellyfin',
        }),
      );
      expect(adapter.config.serverUrl, 'https://jf.example.com');
      expect(adapter.config.isJellyfin, isTrue);
      expect(adapter.name, 'Jellyfin');
      expect(adapter.kind, SourceKind.emby);
    });
  });

  group('WebDavSourceConfig 认证头与路径规范化', () {
    test('Basic Auth 头为 base64(user:pass)', () {
      final config = WebDavSourceConfig.fromJson({
        'baseUrl': 'https://nas.example.com/dav/',
        'username': 'user',
        'password': 'pass',
      });
      expect(config.baseUrl, 'https://nas.example.com/dav');
      expect(config.authHeaders['Authorization'], 'Basic dXNlcjpwYXNz');
      expect(
        WebDavSourceConfig.basicAuthHeader('', ''),
        isNull,
      );
      expect(
        WebDavSourceConfig.basicAuthHeader('only-user', ''),
        'Basic ${base64Encode(utf8.encode('only-user:'))}',
      );
    });

    test('根目录统一为以 / 开头且无尾斜杠', () {
      expect(WebDavSourceConfig.normalizeRootPath(''), '/');
      expect(WebDavSourceConfig.normalizeRootPath('media'), '/media');
      expect(WebDavSourceConfig.normalizeRootPath('/media/电影/'), '/media/电影');
      expect(WebDavSourceConfig.normalizeRootPath('/'), '/');
    });

    test('fromJson / toJson 保留可选凭据', () {
      final config = WebDavSourceConfig.fromJson({
        'baseUrl': ' https://nas.example.com/dav ',
        'rootPath': '/media/',
        'username': 'alice',
        'password': 'secret',
      });
      expect(config.baseUrl, 'https://nas.example.com/dav');
      expect(config.rootPath, '/media');
      expect(config.toJson()['username'], 'alice');
      expect(config.toJson()['password'], 'secret');
      expect(config.hasCredentials, isTrue);
    });
  });

  group('WebDAV PROPFIND 多命名空间解析', () {
    const xml = '<?xml version="1.0" encoding="utf-8"?>\n'
        '<d:multistatus xmlns:d="DAV:" xmlns:D="DAV:" xmlns:dav="DAV:">'
        '<d:response>'
        '<d:href>/dav/media/</d:href>'
        '<d:propstat><d:prop>'
        '<d:displayname>media</d:displayname>'
        '<d:resourcetype><d:collection/></d:resourcetype>'
        '</d:prop></d:propstat>'
        '</d:response>'
        '<D:response>'
        '<D:href>/dav/media/%E4%B8%AD%E6%96%87%20%E7%94%B5%E5%BD%B1.mkv</D:href>'
        '<D:propstat><D:prop>'
        '<D:displayname></D:displayname>'
        '<D:resourcetype/>'
        '<D:getcontentlength>1048576</D:getcontentlength>'
        '</D:prop></D:propstat>'
        '</D:response>'
        '<dav:response>'
        '<dav:href>/dav/media/%E6%BC%AB%E7%94%BB/</dav:href>'
        '<dav:propstat><dav:prop>'
        '<dav:displayname>漫画</dav:displayname>'
        '<dav:resourcetype><dav:collection/></dav:resourcetype>'
        '</dav:prop></dav:propstat>'
        '</dav:response>'
        '<response>'
        '<href>/dav/media/novel.txt</href>'
        '<propstat><prop>'
        '<displayname>novel.txt</displayname>'
        '<resourcetype/>'
        '<getcontentlength>2048</getcontentlength>'
        '</prop></propstat>'
        '</response>'
        '<response>'
        '<href>/dav/media/self-only/</href>'
        '<propstat><prop><resourcetype><collection/></resourcetype>'
        '</prop></propstat>'
        '</response>'
        '</d:multistatus>';

    test('D: / d: / dav: / 无前缀混排且跳过当前目录自身节点', () {
      final entries = WebDavAdapter.parsePropfindXml(
        xml,
        Uri.parse('https://nas.example.com/dav/media/'),
      );

      expect(entries.length, 4);
      expect(
        entries.map((e) => e.name).toList(),
        ['中文 电影.mkv', '漫画', 'novel.txt', 'self-only'],
      );
      expect(entries.map((e) => e.isDirectory).toList(), [
        false,
        true,
        false,
        true,
      ]);
      expect(entries[0].size, 1048576);
      expect(entries[1].size, isNull);
      expect(entries[2].size, 2048);
      expect(
        entries[0].uri.toString(),
        'https://nas.example.com/dav/media/'
        '%E4%B8%AD%E6%96%87%20%E7%94%B5%E5%BD%B1.mkv',
      );
      expect(entries[0].extension, 'mkv');
    });

    test('空响应 / 无 href / 自闭合节点不产生脏条目', () {
      expect(
        WebDavAdapter.parsePropfindXml(
          '',
          Uri.parse('https://nas.example.com/dav/'),
        ),
        isEmpty,
      );
      expect(
        WebDavAdapter.parsePropfindXml(
          '<d:multistatus><d:response></d:response></d:multistatus>',
          Uri.parse('https://nas.example.com/dav/'),
        ),
        isEmpty,
      );
      expect(
        WebDavAdapter.parsePropfindXml(
          '<response><href>https://nas.example.com/dav/</href></response>',
          Uri.parse('https://nas.example.com/dav/'),
        ),
        isEmpty,
      );
    });
  });

  group('WebDAV 扩展名归类与自然序', () {
    test('视频 / 漫画包 / 小说 / 图片按扩展名归类（大小写不敏感）', () {
      for (final name in const ['电影.MKV', 'clip.mp4', 'a.webm', 'live.m3u8']) {
        expect(WebDavAdapter.channelOf(name), MediaChannel.video, reason: name);
        expect(WebDavAdapter.isVideoFile(name), isTrue);
      }
      expect(WebDavAdapter.channelOf('一卷.cbz'), MediaChannel.comic);
      expect(WebDavAdapter.channelOf('pack.ZIP'), MediaChannel.comic);
      expect(WebDavAdapter.channelOf('小说.txt'), MediaChannel.novel);
      expect(WebDavAdapter.channelOf('说明.md'), MediaChannel.novel);
      expect(WebDavAdapter.channelOf('book.EPUB'), MediaChannel.novel);
      expect(WebDavAdapter.channelOf('poster.png'), isNull);
      expect(WebDavAdapter.channelOf('readme.pdf'), isNull);
      expect(WebDavAdapter.channelOf('no-extension'), isNull);

      expect(WebDavAdapter.isTextFile('a.TXT'), isTrue);
      expect(WebDavAdapter.isTextFile('a.epub'), isFalse);
      expect(WebDavAdapter.isEpubFile('a.EPUB'), isTrue);
      expect(WebDavAdapter.isComicArchive('a.cbz'), isTrue);
      expect(WebDavAdapter.isImageFile('a.JPEG'), isTrue);
    });

    test('naturalCompare 按数字大小排序', () {
      final names = ['第 10 集.mkv', '第 2 集.mkv', '第 1 集.mkv'];
      names.sort(WebDavAdapter.naturalCompare);
      expect(names, ['第 1 集.mkv', '第 2 集.mkv', '第 10 集.mkv']);
    });

    test('remoteKey 编解码保留目录标记与完整 URI', () {
      final uri = Uri.parse(
        'https://nas.example.com/dav/media/%E4%B8%AD%E6%96%87.mkv',
      );
      final fileKey = WebDavAdapter.encodeRemoteKey(
        isDirectory: false,
        uri: uri,
      );
      expect(fileKey, startsWith('file:https://'));
      final decoded = WebDavAdapter.decodeRemoteKey(fileKey);
      expect(decoded.isDirectory, isFalse);
      expect(decoded.uri, uri);

      final dirDecoded = WebDavAdapter.decodeRemoteKey(
        WebDavAdapter.encodeRemoteKey(
          isDirectory: true,
          uri: Uri.parse('https://nas.example.com/dav/media/folder/'),
        ),
      );
      expect(dirDecoded.isDirectory, isTrue);
      expect(dirDecoded.uri.path, '/dav/media/folder/');
    });

    test('rootUri 拼接 baseUrl 与 rootPath', () {
      final adapter = WebDavAdapter(
        id: 'dav',
        name: 'NAS',
        config: const WebDavSourceConfig(
          baseUrl: 'https://nas.example.com/dav',
          rootPath: '/media',
        ),
      );
      expect(
        adapter.rootUri.toString(),
        'https://nas.example.com/dav/media/',
      );
      expect(adapter.kind, SourceKind.webdav);
      expect(
        adapter.channels,
        containsAll(<MediaChannel>[
          MediaChannel.video,
          MediaChannel.anime,
          MediaChannel.comic,
          MediaChannel.novel,
        ]),
      );
      expect(adapter.authHeaders, isEmpty);
    });

    test('单文件命中的详情直接生成单集线路', () async {
      final adapter = WebDavAdapter(
        id: 'dav',
        name: 'NAS',
        config: const WebDavSourceConfig(
          baseUrl: 'https://nas.example.com/dav',
        ),
      );
      expect(adapter.kind, SourceKind.webdav);

      final uri = Uri.parse(
        'https://nas.example.com/dav/%E7%AC%AC%202%20%E9%9B%86.mkv',
      );
      final hit = SearchHit(
        sourceId: 'dav',
        channel: MediaChannel.video,
        remoteKey: WebDavAdapter.encodeRemoteKey(
          isDirectory: false,
          uri: uri,
        ),
        title: '第 2 集.mkv',
      );

      final detail = await adapter.detail(hit);
      expect(detail.roads.keys.toList(), ['文件直连']);
      final episode = detail.roads['文件直连']!.single;
      expect(episode.index, 0);
      expect(episode.title, '第 2 集.mkv');
      expect(
        WebDavAdapter.decodedFileName(
          WebDavAdapter.decodeRemoteKey(episode.remoteKey).uri,
        ),
        '第 2 集.mkv',
      );
    });
  });

  group('RuleRepoClient 私有库测速目标', () {
    final client = RuleRepoClient();

    SourceConfig embySource({String serverUrl = 'https://media.example.com/'}) {
      return SourceConfig(
        id: 'emby_1',
        kind: SourceKind.emby,
        name: '家庭影音库',
        channels: const {MediaChannel.video, MediaChannel.anime},
        configJson: jsonEncode({
          'serverUrl': serverUrl,
          'apiKey': 'emby-token',
          'userId': 'user-1',
        }),
        updatedAtMs: 1,
      );
    }

    SourceConfig webdavSource() {
      return SourceConfig(
        id: 'dav_1',
        kind: SourceKind.webdav,
        name: 'NAS',
        channels: const {
          MediaChannel.video,
          MediaChannel.anime,
          MediaChannel.comic,
          MediaChannel.novel,
        },
        configJson: jsonEncode({
          'baseUrl': 'https://nas.example.com/dav/',
          'rootPath': '/media',
          'username': 'alice',
          'password': 'dav-secret',
        }),
        updatedAtMs: 1,
      );
    }

    test('Emby 探测 /System/Info/Public 并带 X-Emby-Token', () {
      final config = embySource();
      expect(
        client.probeTargetOf(config),
        'https://media.example.com/System/Info/Public',
      );
      expect(client.probeMethodOf(config), 'GET');
      expect(client.probeHeadersOf(config)['X-Emby-Token'], 'emby-token');
    });

    test('WebDAV 探测 baseUrl 并带 Basic Auth（PROPFIND Depth: 0）', () {
      final config = webdavSource();
      expect(
        client.probeTargetOf(config),
        'https://nas.example.com/dav',
      );
      expect(client.probeMethodOf(config), 'PROPFIND');
      final auth = client.probeHeadersOf(config)['Authorization'];
      expect(auth, isNotNull);
      expect(auth, startsWith('Basic '));
      expect(
        utf8.decode(base64Decode(auth!.substring('Basic '.length))),
        'alice:dav-secret',
      );
    });

    test('缺失地址返回 null，不抛出异常', () {
      expect(
        client.probeTargetOf(
          SourceConfig(
            id: 'bad',
            kind: SourceKind.emby,
            name: '坏源',
            channels: const {MediaChannel.video},
            configJson: jsonEncode({'serverUrl': '   '}),
            updatedAtMs: 0,
          ),
        ),
        isNull,
      );
      expect(
        client.probeTargetOf(
          SourceConfig(
            id: 'bad',
            kind: SourceKind.webdav,
            name: '坏源',
            channels: const {MediaChannel.video},
            configJson: 'not-json',
            updatedAtMs: 0,
          ),
        ),
        isNull,
      );
      expect(
        client.probeHeadersOf(
          SourceConfig(
            id: 'bad',
            kind: SourceKind.webdav,
            name: '坏源',
            channels: const {MediaChannel.video},
            configJson: 'not-json',
            updatedAtMs: 0,
          ),
        ),
        isEmpty,
      );
    });
  });

  group('CloudSyncPayload 不泄露私有库凭据', () {
    test('Emby / WebDAV 的凭据与服务器地址不进入云同步载荷', () {
      final emby = SourceConfig(
        id: 'emby_1',
        kind: SourceKind.emby,
        name: '家庭影音库',
        channels: const {MediaChannel.video, MediaChannel.anime},
        configJson: jsonEncode({
          'serverUrl': 'https://media.example.com',
          'apiKey': 'emby-secret-token',
          'userId': 'user-1',
          'serverType': 'emby',
        }),
        updatedAtMs: 1,
      );
      final webdav = SourceConfig(
        id: 'dav_1',
        kind: SourceKind.webdav,
        name: 'NAS',
        channels: const {MediaChannel.video, MediaChannel.novel},
        configJson: jsonEncode({
          'baseUrl': 'https://nas.example.com/dav',
          'rootPath': '/media',
          'username': 'alice',
          'password': 'dav-secret-password',
        }),
        updatedAtMs: 2,
      );

      final payload = CloudSyncService.buildSafePayload(
        works: const [],
        progress: const [],
        sources: [emby, webdav],
        exportedAtMs: 3,
      );
      final json = payload.toJsonString();

      expect(payload.sources.length, 2);
      for (final source in payload.sources) {
        expect(source.containsKey('configJson'), isFalse);
      }
      for (final secret in const [
        'emby-secret-token',
        'dav-secret-password',
        'media.example.com',
        'nas.example.com',
        'apiKey',
        'password',
        'username',
        'serverUrl',
        'baseUrl',
      ]) {
        expect(
          json.contains(secret),
          isFalse,
          reason: '云同步载荷不应包含私有库字段或值：$secret',
        );
      }
    });

    test('恢复端即使载荷缺 configJson 也能安全构造源配置', () {
      final sources = CloudSyncService.sourcesFromPayload(
        const CloudSyncPayload(
          schemaVersion: 1,
          exportedAtMs: 0,
          works: [],
          progress: [],
          sources: [
            {
              'id': 'emby_1',
              'kind': 'emby',
              'name': '家庭影音库',
              'channels': '["video","anime"]',
              'enabled': 1,
              'sortOrder': 0,
              'updatedAtMs': 1,
            },
          ],
          ruleRepos: [],
          anime4kMode: 'off',
          autoCheckUpdate: true,
        ),
      );
      expect(sources.single.kind, SourceKind.emby);
      expect(sources.single.configJson, '{}');
    });
  });
}
