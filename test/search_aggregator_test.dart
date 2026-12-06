import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/models/media_channel.dart';
import 'package:omniverse/core/models/work.dart';
import 'package:omniverse/core/search/search_aggregator.dart';
import 'package:omniverse/core/sources/source_adapter.dart';

Work _work({
  required String id,
  required String title,
  MediaChannel channel = MediaChannel.video,
  String? posterUrl,
  String? backdropUrl,
  String? summary,
  int? year,
  List<String> tags = const [],
  double rating = 0,
}) {
  return Work(
    id: id,
    channel: channel,
    title: title,
    posterUrl: posterUrl,
    backdropUrl: backdropUrl,
    summary: summary,
    year: year,
    tags: tags,
    publicRating: rating,
    updatedAtMs: 1000,
  );
}

SearchHit _hit({
  required String sourceId,
  required String remoteKey,
  required String title,
  MediaChannel channel = MediaChannel.video,
  String? posterUrl,
  int? year,
  List<String> tags = const [],
}) {
  return SearchHit(
    sourceId: sourceId,
    channel: channel,
    remoteKey: remoteKey,
    title: title,
    posterUrl: posterUrl,
    year: year,
    tags: tags,
  );
}

void main() {
  group('标题归一化', () {
    test('去除空白、全角转半角、小写并剔除标点', () {
      expect(
        SearchAggregator.normalizeTitle('  SPY×FAMILY 第二季 '),
        'spyfamily第二季',
      );
      expect(
        SearchAggregator.normalizeTitle('ＳＰＹ×ＦＡＭＩＬＹ　第2季'),
        'spyfamily第二季',
      );
      expect(
        SearchAggregator.normalizeTitle('  葬送的   芙莉莲  '),
        '葬送的芙莉莲',
      );
      expect(SearchAggregator.normalizeTitle(''), '');
    });

    test('第2季 ↔ 第二季 ↔ Season 2 归一化一致', () {
      final cn = SearchAggregator.normalizeTitle('进击的巨人 第二季');
      expect(SearchAggregator.normalizeTitle('进击的巨人 第2季'), cn);
      expect(
        SearchAggregator.normalizeTitle('Attack on Titan Season 2'),
        SearchAggregator.normalizeTitle('Attack on Titan 2nd Season'),
      );
      expect(
        SearchAggregator.normalizeTitle('Attack on Titan Season 2'),
        'attackontitan第二季',
      );
    });

    test('不同季数不会被误合并', () {
      final s1 = SearchAggregator.normalizeTitle('进击的巨人 第一季');
      final s2 = SearchAggregator.normalizeTitle('进击的巨人 第二季');
      expect(s1, isNot(s2));
      expect(s1, '进击的巨人第一季');
      expect(s2, '进击的巨人第二季');
    });
  });

  group('同名聚合去重', () {
    test('官方元数据为主，封面从命中继承，标签去重合并', () {
      final bangumi = _work(
        id: 'bgm_400602',
        title: '葬送的芙莉莲',
        channel: MediaChannel.anime,
        summary: '勇者一行打倒魔王之后的故事。',
        year: 2023,
        rating: 9.2,
        tags: ['奇幻', '冒险', '治愈'],
      );
      final hits = [
        _hit(
          sourceId: 'srcA',
          remoteKey: '1',
          title: '葬送的芙莉莲',
          channel: MediaChannel.anime,
          posterUrl: 'https://img.example.com/a.jpg',
          year: 2023,
          tags: ['动画', '奇幻', '自定义源'],
        ),
        _hit(
          sourceId: 'srcB',
          remoteKey: '2',
          title: '葬送的 芙莉莲',
          channel: MediaChannel.anime,
          posterUrl: 'https://img.example.com/b.jpg',
          tags: ['冒险', '自定义源'],
        ),
      ];

      final results = SearchAggregator.aggregate(
        keyword: '葬送的芙莉莲',
        bangumiWorks: [bangumi],
        customHits: hits,
      );

      expect(results, hasLength(1));
      final agg = results.single;
      expect(agg.work.id, 'bgm_400602');
      expect(agg.work.title, '葬送的芙莉莲');
      expect(agg.work.summary, '勇者一行打倒魔王之后的故事。');
      expect(agg.work.year, 2023);
      expect(agg.work.publicRating, 9.2);
      // 官方主条目无封面 → 继承首个有效命中封面
      expect(agg.work.posterUrl, 'https://img.example.com/a.jpg');
      expect(agg.work.backdropUrl, 'https://img.example.com/a.jpg');
      // 标签按官方优先顺序合并、去重并剔除「自定义源」
      expect(agg.work.tags, ['奇幻', '冒险', '治愈', '动画']);
      expect(agg.hasOfficialMetadata, isTrue);
      expect(agg.matchedSourceCount, 2);
      expect(agg.matchedHits, hasLength(2));
      expect(agg.matchRank, 0);
    });

    test('季数不同不会被错误合并，第2季 / 第二季合并', () {
      final results = SearchAggregator.aggregate(
        customHits: [
          _hit(
            sourceId: 'srcA',
            remoteKey: 's1',
            title: '进击的巨人 第一季',
            channel: MediaChannel.anime,
          ),
          _hit(
            sourceId: 'srcA',
            remoteKey: 's2',
            title: '进击的巨人 第2季',
            channel: MediaChannel.anime,
            posterUrl: 'https://img.example.com/s2.jpg',
          ),
          _hit(
            sourceId: 'srcB',
            remoteKey: 's2',
            title: '进击的巨人 第二季',
            channel: MediaChannel.anime,
          ),
        ],
      );

      expect(results, hasLength(2));
      final seasonOne = results.firstWhere(
        (r) => r.normalizedTitle == '进击的巨人第一季',
      );
      final seasonTwo = results.firstWhere(
        (r) => r.normalizedTitle == '进击的巨人第二季',
      );
      expect(seasonOne.matchedHits, hasLength(1));
      expect(seasonTwo.matchedHits, hasLength(2));
      expect(seasonTwo.matchedSourceCount, 2);
      expect(seasonTwo.work.posterUrl, 'https://img.example.com/s2.jpg');
    });

    test('不同频道不聚合', () {
      final results = SearchAggregator.aggregate(
        customHits: [
          _hit(
            sourceId: 'srcA',
            remoteKey: '1',
            title: '葬送的芙莉莲',
            channel: MediaChannel.anime,
          ),
          _hit(
            sourceId: 'srcB',
            remoteKey: '2',
            title: '葬送的芙莉莲',
            channel: MediaChannel.video,
          ),
        ],
      );
      expect(results, hasLength(2));
      expect(
        results.map((r) => r.work.channel).toSet(),
        {MediaChannel.anime, MediaChannel.video},
      );
    });

    test('无官方元数据时优先取信息最全的命中构造 Work', () {
      final results = SearchAggregator.aggregate(
        customHits: [
          _hit(
            sourceId: 'srcA',
            remoteKey: '1',
            title: '孤独摇滚！',
            channel: MediaChannel.anime,
            tags: ['音乐'],
          ),
          _hit(
            sourceId: 'srcB',
            remoteKey: '2',
            title: '孤独摇滚',
            channel: MediaChannel.anime,
            posterUrl: 'https://img.example.com/bocchi.jpg',
            year: 2022,
            tags: ['喜剧', '音乐'],
          ),
        ],
      );

      expect(results, hasLength(1));
      final agg = results.single;
      expect(agg.work.id, 'src_srcB_2');
      expect(agg.work.posterUrl, 'https://img.example.com/bocchi.jpg');
      expect(agg.work.year, 2022);
      expect(agg.work.tags, ['音乐', '喜剧']);
      expect(agg.hasOfficialMetadata, isFalse);
      expect(agg.matchedSourceCount, 2);
    });

    test('同一源多条命中只计 1 个命中源', () {
      final results = SearchAggregator.aggregate(
        customHits: [
          _hit(sourceId: 'srcA', remoteKey: '1', title: '葬送的芙莉莲'),
          _hit(sourceId: 'srcA', remoteKey: '2', title: '葬送的芙莉莲'),
        ],
      );
      expect(results.single.matchedSourceCount, 1);
      expect(results.single.matchedHits, hasLength(2));
    });

    test('标签合并最多保留 12 个有效标签', () {
      final official = _work(
        id: 'bgm_1',
        title: '测试作品',
        channel: MediaChannel.anime,
        tags: List.generate(10, (i) => '官方$i'),
      );
      final hit = _hit(
        sourceId: 'srcA',
        remoteKey: '1',
        title: '测试作品',
        channel: MediaChannel.anime,
        tags: List.generate(10, (i) => '源$i'),
      );

      final tags = SearchAggregator.aggregate(
        bangumiWorks: [official],
        customHits: [hit],
      ).single.work.tags;

      expect(tags, hasLength(SearchAggregator.maxMergedTags));
      expect(tags.first, '官方0');
      expect(tags.last, '源1');
    });
  });

  group('聚合排序', () {
    test('完全匹配 / 前缀匹配优先，其次官方元数据与封面', () {
      final officialExact = _work(
        id: 'bgm_exact',
        title: '葬送的芙莉莲',
        channel: MediaChannel.anime,
        year: 2023,
        tags: ['奇幻'],
      );
      final officialPrefix = _work(
        id: 'bgm_s2',
        title: '葬送的芙莉莲 第二季',
        channel: MediaChannel.anime,
        posterUrl: 'https://img.example.com/s2.jpg',
      );
      final containsHit = _hit(
        sourceId: 'srcA',
        remoteKey: '1',
        title: '外传：葬送的芙莉莲',
        channel: MediaChannel.anime,
        posterUrl: 'https://img.example.com/spin.jpg',
      );
      final unrelated = _hit(
        sourceId: 'srcB',
        remoteKey: '2',
        title: '完全无关的作品',
        channel: MediaChannel.anime,
        posterUrl: 'https://img.example.com/x.jpg',
      );

      final results = SearchAggregator.aggregate(
        keyword: '葬送的芙莉莲',
        bangumiWorks: [officialPrefix, officialExact],
        customHits: [unrelated, containsHit],
      );

      expect(
        results.map((r) => r.work.title).toList(),
        ['葬送的芙莉莲', '葬送的芙莉莲 第二季', '外传：葬送的芙莉莲', '完全无关的作品'],
      );
      expect(results.first.matchRank, 0);
      expect(results[1].matchRank, 1);
      expect(results[2].matchRank, 2);
      expect(results[3].matchRank, 3);
    });

    test('关键词为空时仍按元数据 / 封面 / 命中源数量排序', () {
      final officialNoPoster = _work(
        id: 'bgm_1',
        title: 'A作品',
        channel: MediaChannel.anime,
      );
      final hitWithPoster = _hit(
        sourceId: 'srcA',
        remoteKey: '1',
        title: 'B作品',
        channel: MediaChannel.anime,
        posterUrl: 'https://img.example.com/b.jpg',
      );
      final hitNoPoster = _hit(
        sourceId: 'srcB',
        remoteKey: '2',
        title: 'C作品',
        channel: MediaChannel.anime,
      );

      final results = SearchAggregator.aggregate(
        bangumiWorks: [officialNoPoster],
        customHits: [hitNoPoster, hitWithPoster],
      );

      expect(results.map((r) => r.work.title).toList(), ['A作品', 'B作品', 'C作品']);
    });
  });
}
