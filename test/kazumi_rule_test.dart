import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/sources/kazumi/kazumi_adapter.dart';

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
}
