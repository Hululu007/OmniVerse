import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/models/media_channel.dart';
import 'package:omniverse/core/sources/maccms/maccms_adapter.dart';
import 'package:omniverse/core/sources/source_adapter.dart';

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
}
