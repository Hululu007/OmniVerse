import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/models/media_channel.dart';
import 'package:omniverse/core/models/source_config.dart';
import 'package:omniverse/core/sources/book_rule/book_rule_adapter.dart';
import 'package:omniverse/core/sources/source_registry.dart';
import 'package:omniverse/core/sources/store/rule_repo_client.dart';

void main() {
  group('BookRule 数据模型', () {
    test('解析漫画规则并自动补全 Referer 与默认值', () {
      final rule = BookRule.fromJson({
        'name': '示例漫画源',
        'channel': 'comic',
        'baseUrl': 'https://comic.example.com',
        'searchUrl': '/search?q=@keyword',
        'searchList': '.item',
        'chapterList': '.chapters a',
        'imageList': '.reader img',
        'headers': {'User-Agent': 'OmniVerse-Test'},
      });

      expect(rule.name, '示例漫画源');
      expect(rule.version, '1.0');
      expect(rule.isComic, isTrue);
      expect(rule.mediaChannel, MediaChannel.comic);
      expect(rule.requestHeaders['User-Agent'], 'OmniVerse-Test');
      expect(rule.requestHeaders['Referer'], 'https://comic.example.com');
      expect(rule.searchUrlSelector, '@href');
      expect(rule.chapterUrlSelector, '@href');
      expect(
        rule.headersFor('https://comic.example.com/ch/1')['Referer'],
        'https://comic.example.com/ch/1',
      );
    });

    test('显式 Referer 不会被章节地址覆盖', () {
      final rule = BookRule.fromJson({
        'name': '带 Referer 的源',
        'channel': 'comic',
        'baseUrl': 'https://comic.example.com',
        'headers': {'referer': 'https://comic.example.com/reader/'},
      });

      expect(
        rule.headersFor('https://comic.example.com/ch/2')['Referer'],
        'https://comic.example.com/reader/',
      );
    });

    test('解析小说规则、POST 标记与 toJson 往返', () {
      final rule = BookRule.fromJson({
        'name': '示例小说源',
        'version': '2.1',
        'channel': 'novel',
        'baseUrl': 'https://novel.example.com/',
        'searchUrl': 'https://novel.example.com/search',
        'method': 'POST',
        'contentSelector': '#content',
        'chapterList': '.list a',
      });

      expect(rule.isNovel, isTrue);
      expect(rule.mediaChannel, MediaChannel.novel);
      expect(rule.usePost, isTrue);
      expect(rule.version, '2.1');

      final json = rule.toJson();
      final roundTrip = BookRule.fromJson(json);
      expect(roundTrip.name, rule.name);
      expect(roundTrip.channel, 'novel');
      expect(roundTrip.contentSelector, '#content');
      expect(roundTrip.usePost, isTrue);
    });

    test('缺少 name 时抛出 FormatException', () {
      expect(
        () => BookRule.fromJson({'channel': 'comic'}),
        throwsA(isA<FormatException>()),
      );
    });

    test('looksLikeBookRule 不误伤普通网页解析规则', () {
      expect(
        BookRule.looksLikeBookRule({
          'name': '番剧规则',
          'searchURL': 'https://anime.example.com/s?q=@keyword',
          'searchList': '//li',
          'searchName': './a/text()',
          'searchResult': './a/@href',
        }),
        isFalse,
      );
      expect(
        BookRule.looksLikeBookRule({'name': '漫画', 'channel': 'comic'}),
        isTrue,
      );
      expect(
        BookRule.looksLikeBookRule({
          'name': '小说',
          'contentSelector': '#content',
        }),
        isTrue,
      );
    });
  });

  group('搜索页解析（CSS / XPath 混用）', () {
    test('CSS 选择器解析标题、详情地址与封面并补全相对路径', () {
      const html = '''
<html><body>
  <div class="comic-item">
    <a class="title" href="/comic/1">漫画 A</a>
    <img data-src="/cover/a.jpg">
  </div>
  <div class="comic-item">
    <a class="title" href="/comic/2">漫画 B</a>
    <img data-src="https://cdn.example.com/b.jpg">
  </div>
</body></html>
''';
      final rule = BookRule.fromJson({
        'name': 'CSS 漫画源',
        'channel': 'comic',
        'baseUrl': 'https://comic.example.com',
        'searchList': '.comic-item',
        'searchTitle': '.title',
        'searchUrlSelector': 'a@href',
        'searchCover': 'img@data-src',
      });

      final hits = BookRuleAdapter.parseSearchHtml(
        html,
        rule: rule,
        sourceId: 'src_css',
        pageUrl: 'https://comic.example.com/search?q=x',
      );

      expect(hits.length, 2);
      expect(hits[0].title, '漫画 A');
      expect(hits[0].sourceId, 'src_css');
      expect(hits[0].channel, MediaChannel.comic);
      expect(hits[0].remoteKey, 'https://comic.example.com/comic/1');
      expect(hits[0].posterUrl, 'https://comic.example.com/cover/a.jpg');
      expect(hits[1].remoteKey, 'https://comic.example.com/comic/2');
      expect(hits[1].posterUrl, 'https://cdn.example.com/b.jpg');
    });

    test('XPath 选择器解析搜索列表与相对详情地址', () {
      const html = '''
<html><body>
  <div class="item"><a href="../book/9.html">小说 X</a></div>
  <div class="item"><a href="/book/10.html">小说 Y</a></div>
</body></html>
''';
      final rule = BookRule.fromJson({
        'name': 'XPath 小说源',
        'channel': 'novel',
        'baseUrl': 'https://novel.example.com',
        'searchList': '//div[@class="item"]',
        'searchTitle': './a/text()',
        'searchUrlSelector': './a/@href',
      });

      final hits = BookRuleAdapter.parseSearchHtml(
        html,
        rule: rule,
        sourceId: 'src_xpath',
        pageUrl: 'https://novel.example.com/list/1',
      );

      expect(hits.length, 2);
      expect(hits[0].title, '小说 X');
      expect(hits[0].channel, MediaChannel.novel);
      expect(hits[0].remoteKey, 'https://novel.example.com/book/9.html');
      expect(hits[1].remoteKey, 'https://novel.example.com/book/10.html');
    });
  });

  group('详情目录解析', () {
    test('reverseChapters 自动反转倒序目录并重建索引', () {
      const html = '''
<html><body>
  <div class="summary">一部测试漫画的简介。</div>
  <div class="chapters">
    <a href="/c/3">第 3 话</a>
    <a href="/c/2">第 2 话</a>
    <a href="/c/1">第 1 话</a>
  </div>
</body></html>
''';
      final rule = BookRule.fromJson({
        'name': '倒序漫画源',
        'channel': 'comic',
        'baseUrl': 'https://comic.example.com',
        'summarySelector': '.summary',
        'chapterList': '.chapters a',
        'chapterUrlSelector': '@href',
        'reverseChapters': true,
      });

      final detail = BookRuleAdapter.parseDetailHtml(
        html,
        rule: rule,
        sourceId: 'src_detail',
        pageUrl: 'https://comic.example.com/comic/1',
      );

      expect(detail.summary, '一部测试漫画的简介。');
      expect(detail.chapters.length, 3);
      expect(detail.chapters.map((e) => e.title).toList(), [
        '第 1 话',
        '第 2 话',
        '第 3 话',
      ]);
      expect(detail.chapters.map((e) => e.index).toList(), [0, 1, 2]);
      expect(detail.chapters.first.remoteKey, 'https://comic.example.com/c/1');
    });

    test('章节标题为空时按章节序号兜底', () {
      const html = '<ul class="list"><li><a href="/n/1"></a></li></ul>';
      final rule = BookRule.fromJson({
        'name': '小说目录',
        'channel': 'novel',
        'baseUrl': 'https://novel.example.com',
        'chapterList': '.list li',
        'chapterTitle': 'a',
        'chapterUrlSelector': 'a@href',
      });

      final detail = BookRuleAdapter.parseDetailHtml(
        html,
        rule: rule,
        sourceId: 'src_novel',
      );

      expect(detail.chapters.single.title, '第 1 章');
      expect(detail.chapters.single.remoteKey, 'https://novel.example.com/n/1');
    });
  });

  group('漫画图片与小说正文解析', () {
    test('图片优先 data-src / data-original，跳过 data URI 并补全相对路径', () {
      const html = '''
<html><body>
  <div class="reader">
    <img src="/fallback/0.jpg" data-src="../img/1.jpg">
    <img data-original="/img/3.webp">
    <img src="//cdn.example.com/2.png">
    <img src="data:image/gif;base64,AAAA">
  </div>
</body></html>
''';
      final rule = BookRule.fromJson({
        'name': '图片源',
        'channel': 'comic',
        'baseUrl': 'https://comic.example.com',
        'imageList': '.reader img',
      });

      final images = BookRuleAdapter.parseComicHtml(
        html,
        rule: rule,
        pageUrl: 'https://comic.example.com/ch/5',
      );

      expect(images.map((e) => e.toString()).toList(), [
        'https://comic.example.com/img/1.jpg',
        'https://comic.example.com/img/3.webp',
        'https://cdn.example.com/2.png',
      ]);
    });

    test('小说正文清理 script/style 并把 br / p 转为段落换行', () {
      const html = '''
<html><body>
  <div id="content">
    <script>alert('bad')</script>
    <style>.bad { color: red; }</style>
    <p>第一段内容</p>
    <p>第二段内容<br>换行后的第三行</p>
    <div>结尾段落</div>
  </div>
</body></html>
''';
      final rule = BookRule.fromJson({
        'name': '小说正文源',
        'channel': 'novel',
        'baseUrl': 'https://novel.example.com',
        'contentSelector': '#content',
      });

      final text = BookRuleAdapter.parseNovelHtml(html, rule: rule);

      expect(text, contains('第一段内容'));
      expect(text, contains('第二段内容'));
      expect(text, contains('换行后的第三行'));
      expect(text, contains('结尾段落'));
      expect(text, isNot(contains('alert')));
      expect(text, isNot(contains('.bad')));
      expect(text, isNot(contains('<')));
      expect(text, contains('\n\n'));
    });
  });

  group('规则仓库自动识别与源注册', () {
    final client = RuleRepoClient();
    final indexUri = Uri.parse('https://example.com/repo/index.json');

    test('漫画 / 小说书漫规则在索引中被识别为 bookRule 并保留频道', () {
      final entries = client.parseRepoIndex(
        [
          {
            'name': '书漫漫画源',
            'version': '1.3',
            'channel': 'comic',
            'baseUrl': 'https://comic.example.com',
            'searchUrl': '/search?q=@keyword',
            'searchList': '.item',
            'chapterList': '.chapters a',
            'imageList': '.reader img',
          },
          {
            'name': '书漫小说源',
            'version': '1.4',
            'channel': 'novel',
            'baseUrl': 'https://novel.example.com',
            'searchUrl': '/search?q=@keyword',
            'searchList': '.item',
            'chapterList': '.chapters a',
            'contentSelector': '#content',
          },
        ],
        indexUri: indexUri,
      );

      expect(entries.length, 2);
      expect(entries[0].kind, SourceKind.bookRule);
      expect(entries[0].channels, contains(MediaChannel.comic));
      expect(entries[0].hasInlineRule, isTrue);
      expect(entries[1].kind, SourceKind.bookRule);
      expect(entries[1].channels, contains(MediaChannel.novel));
      expect(entries[1].hasInlineRule, isTrue);
    });

    test('installEntry 保存书漫规则类型与频道', () async {
      final entry = RuleRepoEntry(
        name: '内联漫画源',
        version: '1.1',
        inlineRuleJson: {
          'name': '内联漫画源',
          'channel': 'comic',
          'baseUrl': 'https://comic.example.com',
          'searchUrl': '/search?q=@keyword',
          'searchList': '.item',
          'chapterList': '.chapters a',
          'imageList': '.reader img',
        },
      );

      final config = await client.installEntry(entry);

      expect(config.kind, SourceKind.bookRule);
      expect(config.channels, contains(MediaChannel.comic));
      final decoded = jsonDecode(config.configJson) as Map<String, dynamic>;
      expect(decoded['channel'], 'comic');
      expect(decoded['imageList'], '.reader img');
    });

    test('probeTargetOf 支持书漫规则的小写 baseUrl', () {
      final target = client.probeTargetOf(
        SourceConfig(
          id: 'book_1',
          kind: SourceKind.bookRule,
          name: '书漫源',
          channels: const {MediaChannel.comic},
          configJson: jsonEncode({
            'channel': 'comic',
            'baseUrl': 'https://comic.example.com',
          }),
          updatedAtMs: 0,
        ),
      );

      expect(target, 'https://comic.example.com');
    });

    test('SourceRegistry 能构建 BookRuleAdapter', () {
      final config = SourceConfig(
        id: 'book_2',
        kind: SourceKind.bookRule,
        name: '书漫源',
        channels: const {MediaChannel.novel},
        configJson: jsonEncode({
          'name': '书漫源',
          'channel': 'novel',
          'baseUrl': 'https://novel.example.com',
          'searchUrl': '/search?q=@keyword',
          'searchList': '.item',
          'chapterList': '.chapters a',
          'contentSelector': '#content',
        }),
        updatedAtMs: 0,
      );

      final adapter = SourceRegistry.buildAdapter(config);

      expect(adapter, isA<BookRuleAdapter>());
      expect(adapter!.kind, SourceKind.bookRule);
      expect(adapter.channels, contains(MediaChannel.novel));
    });
  });
}
