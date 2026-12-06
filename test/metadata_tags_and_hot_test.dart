import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/metadata/bangumi_client.dart';
import 'package:omniverse/core/metadata/tmdb_client.dart';
import 'package:omniverse/core/models/media_channel.dart';
import 'package:omniverse/core/sources/maccms/maccms_adapter.dart';
import 'package:omniverse/core/sources/source_headers.dart';
import 'package:omniverse/core/widgets/poster_artwork.dart';

void main() {
  group('Bangumi 题材标签提取', () {
    final subject = <String, dynamic>{
      'id': 400602,
      'type': 2,
      'name': 'Sousou no Frieren',
      'name_cn': '葬送的芙莉莲',
      'date': '2023-09-29',
      'summary': '勇者一行打倒魔王之后的故事。',
      'images': <String, dynamic>{
        'large': 'http://lain.bgm.tv/pic/cover/l/xx.jpg',
      },
      'rating': <String, dynamic>{'score': 9.2},
      'tags': [
        {'name': '奇幻', 'count': 900},
        {'name': '2023', 'count': 800},
        {'name': '冒险', 'count': 600},
        {'name': '这是一个明显超长且无意义的噪声标签内容', 'count': 999},
        {'name': '治愈', 'count': 500},
        {'name': '动画', 'count': 400},
        {'name': '漫画改', 'count': 300},
        {'name': '战斗', 'count': 200},
        {'name': '旅行', 'count': 100},
        {'name': '恋爱', 'count': 90},
      ],
      'meta_tags': ['TV', '2023', '奇幻'],
    };

    test('按权重取前 8 个并过滤年份 / 超长噪声，保留 meta_tags', () {
      final tags = BangumiClient.extractTagsFromSubjectJson(subject);
      expect(tags, [
        '奇幻',
        '冒险',
        '治愈',
        '动画',
        '漫画改',
        '战斗',
        '旅行',
        '恋爱',
        'TV',
      ]);
      expect(tags, isNot(contains('2023')));
      expect(tags, isNot(contains('这是一个明显超长且无意义的噪声标签内容')));
    });

    test('limit 参数限制主标签数量', () {
      final tags = BangumiClient.extractTagsFromSubjectJson(subject, limit: 3);
      expect(tags.take(3), ['奇幻', '冒险', '治愈']);
      expect(tags, contains('TV'));
    });

    test('parseSubjectJson 完整填充作品字段', () {
      final work = BangumiClient.parseSubjectJson(subject, nowMs: 88);
      expect(work, isNotNull);
      expect(work!.id, 'bgm_400602');
      expect(work.channel, MediaChannel.anime);
      expect(work.title, '葬送的芙莉莲');
      expect(work.originalTitle, 'Sousou no Frieren');
      expect(work.year, 2023);
      expect(work.publicRating, 9.2);
      expect(work.posterUrl, 'https://lain.bgm.tv/pic/cover/l/xx.jpg');
      expect(work.summary, '勇者一行打倒魔王之后的故事。');
      expect(work.tags, contains('奇幻'));
      expect(work.updatedAtMs, 88);
    });

    test('parseSubjectListPayload 解析搜索响应体', () {
      final works = BangumiClient.parseSubjectListPayload(
        {
          'data': [subject],
        },
        hintChannel: MediaChannel.anime,
        nowMs: 1,
      );
      expect(works, hasLength(1));
      expect(works.single.channel, MediaChannel.anime);
      expect(
        BangumiClient.parseSubjectListPayload({'data': 'invalid'}),
        isEmpty,
      );
    });
  });

  group('TMDB 题材映射', () {
    test('genre id → 中文题材', () {
      expect(TmdbClient.genreNamesZh[28], '动作');
      expect(TmdbClient.genreNamesZh[12], '冒险');
      expect(TmdbClient.genreNamesZh[16], '动画');
      expect(TmdbClient.genreNamesZh[10765], '科幻奇幻');
      expect(TmdbClient.genreNamesZh[10759], '动作冒险');
      expect(
        TmdbClient.tagsFromGenreIds([28, 16, 10765, 999999]),
        ['动作', '动画', '科幻奇幻'],
      );
      expect(TmdbClient.tagsFromGenreIds('not-a-list'), isEmpty);
    });

    test('中文 / 英文题材反查 genre id', () {
      expect(TmdbClient.genreIdForTag('动作'), 28);
      expect(TmdbClient.genreIdForTag(' 科幻奇幻 '), 10765);
      expect(TmdbClient.genreIdForTag('action'), 28);
      expect(TmdbClient.genreIdForTag('sci-fi'), 878);
      expect(TmdbClient.genreIdForTag('不存在的题材'), isNull);
      expect(TmdbClient.genreIdForTag(''), isNull);
    });

    test('解析 Work 时完整填充 tags（genre_ids）', () {
      final works = TmdbClient.parseListPayload({
        'results': [
          {
            'id': 123,
            'media_type': 'tv',
            'name': '三体',
            'original_name': 'Three-Body',
            'poster_path': '/a.jpg',
            'backdrop_path': '/b.jpg',
            'first_air_date': '2023-01-15',
            'vote_average': 8.7,
            'popularity': 999.5,
            'overview': '科幻剧集',
            'genre_ids': [10765, 18, 9648],
          },
          {
            'id': 456,
            'media_type': 'movie',
            'title': '流浪地球2',
            'poster_path': '',
            'release_date': '2023-01-22',
            'vote_average': 8.2,
            'popularity': 100.0,
            'genre_ids': [878, 28],
          },
          {
            'id': 789,
            'media_type': 'person',
            'name': '某人',
          },
        ],
      });

      expect(works, hasLength(2));
      expect(works.first.id, 'tmdb_tv_123');
      expect(works.first.channel, MediaChannel.video);
      expect(works.first.year, 2023);
      expect(works.first.posterUrl, 'https://image.tmdb.org/t/p/w500/a.jpg');
      expect(works.first.tags, ['剧集', '科幻奇幻', '剧情', '悬疑']);
      expect(works.last.tags, ['电影', '科幻', '动作']);
      expect(works.last.tmdbId, 'movie:456');
    });

    test('genres 对象数组也映射为中文题材', () {
      final works = TmdbClient.parseListPayload({
        'results': [
          {
            'id': 1,
            'media_type': 'tv',
            'name': '测试剧',
            'genres': [
              {'id': 10765, 'name': 'Sci-Fi & Fantasy'},
              {'id': 18, 'name': 'Drama'},
            ],
          },
        ],
      });
      expect(works.single.tags, ['剧集', '科幻奇幻', '剧情']);
    });
  });

  group('MacCMS 标签解析', () {
    const sampleJson = r'''
    {
      "code": 1,
      "list": [
        {
          "vod_id": 10086,
          "vod_name": "葬送的芙莉莲",
          "type_name": "日韩动漫",
          "vod_class": "奇幻/冒险,热血，奇幻",
          "vod_pic": "https://img.example.com/frieren.jpg",
          "vod_remarks": "全28集",
          "vod_year": "2023",
          "vod_content": "<p>勇者一行打倒魔王之后的故事。</p>",
          "vod_play_from": "webplay",
          "vod_play_url": "第01集$https://play.example.com/1.html"
        }
      ]
    }
    ''';

    test('SearchHit.tags 合并 type_name 与 vod_class 并去重', () {
      final hits = MacCmsAdapter.parseSearchPayload(
        sampleJson,
        sourceId: 'cms_demo',
      );
      expect(hits, hasLength(1));
      expect(hits.single.tags, ['日韩动漫', '奇幻', '冒险', '热血']);
      expect(hits.single.channel, MediaChannel.anime);
    });

    test('parseClassTags 支持逗号 / 斜杠 / 顿号分隔', () {
      expect(
        MacCmsAdapter.parseClassTags('国产剧', '剧情, 家庭/都市、剧情'),
        ['国产剧', '剧情', '家庭', '都市'],
      );
      expect(MacCmsAdapter.parseClassTags('', null), isEmpty);
    });

    test('旧版无 tags 字段的命中保持向后兼容', () {
      const legacyJson = r'''
      {
        "list": [
          {"vod_id": 1, "vod_name": "旧条目", "type_name": "电影"}
        ]
      }
      ''';
      final hits = MacCmsAdapter.parseSearchPayload(
        legacyJson,
        sourceId: 'cms_demo',
      );
      expect(hits.single.tags, ['电影']);
      expect(hits.single.posterUrl, '');
    });
  });

  group('PosterArtwork 图片地址归一化', () {
    test('相对协议 URL 补齐 https，并去除首尾空白', () {
      expect(
        PosterArtwork.normalizeImageUrl('  //img.example.com/a.jpg '),
        'https://img.example.com/a.jpg',
      );
      expect(
        PosterArtwork.normalizeImageUrl('https://img.example.com/a.jpg'),
        'https://img.example.com/a.jpg',
      );
      expect(
        PosterArtwork.normalizeImageUrl('http://img.example.com/a.jpg'),
        'http://img.example.com/a.jpg',
      );
    });

    test('空串 / 非法 / 非 http(s) 返回空字符串', () {
      expect(PosterArtwork.normalizeImageUrl(''), '');
      expect(PosterArtwork.normalizeImageUrl('   '), '');
      expect(PosterArtwork.normalizeImageUrl('not-a-url'), '');
      expect(
          PosterArtwork.normalizeImageUrl('ftp://img.example.com/a.jpg'), '');
      expect(PosterArtwork.normalizeImageUrl('/relative/a.jpg'), '');
    });

    test('生成防盗链请求头（UA + 同源 Referer）', () {
      final headers = PosterArtwork.imageHeaders(
        'https://img.example.com/a.jpg',
      );
      expect(headers['User-Agent'], kDefaultDesktopUserAgent);
      expect(headers['Referer'], 'https://img.example.com/');
    });
  });
}
