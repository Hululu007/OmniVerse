import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/models/media_channel.dart';
import 'package:omniverse/core/models/source_config.dart';
import 'package:omniverse/core/sources/store/local_rule_importer.dart';

/// 本地规则文件智能导入：明文 / Base64、合集 / 单条、三类规则自动识别
void main() {
  final mixedCollection = <String, dynamic>{
    'name': '本地规则合集',
    'rules': [
      {
        'name': '高清影视接口',
        'version': '1.2',
        'apiUrl': 'https://api.example.com/api.php/provide/vod/',
      },
      {
        'name': '动漫解析站',
        'version': '2.0',
        'baseURL': 'https://anime.example.com',
        'searchURL': 'https://anime.example.com/search?q=@keyword',
        'searchList': '//ul[@class="result"]/li',
        'searchName': './a',
        'searchResult': './a/@href',
        'chapterRoads': '//div[@class="road"]',
        'chapterResult': './a',
      },
      {
        'name': '轻小说网',
        'channel': 'novel',
        'baseUrl': 'https://book.example.com',
        'searchUrl': 'https://book.example.com/search?q=@keyword',
        'searchList': '.book-item',
        'searchTitle': '.title',
        'chapterList': '#chapters li a',
        'contentSelector': '#chapter-content',
      },
    ],
  };

  group('明文混合合集导入', () {
    test('自动识别视频接口 / 网页解析 / 书漫三类规则', () {
      final result = LocalRuleImporter.parse(jsonEncode(mixedCollection));

      expect(result.error, isNull);
      expect(result.count, 3);
      expect(result.countOf(SourceKind.maccms), 1);
      expect(result.countOf(SourceKind.kazumi), 1);
      expect(result.countOf(SourceKind.bookRule), 1);
      expect(
        result.rules.map((rule) => rule.kind).toList(),
        [SourceKind.maccms, SourceKind.kazumi, SourceKind.bookRule],
      );
      expect(result.summary, '已导入 3 条规则（视频接口 1 · 网页规则 1 · 书漫规则 1）');
    });

    test('视频接口源只落 apiUrl，网页规则保留完整规则，书漫规则按频道入库', () {
      final result = LocalRuleImporter.parse(jsonEncode(mixedCollection));

      final vod = result.rules[0];
      expect(vod.name, '高清影视接口');
      expect(vod.channels, containsAll([MediaChannel.video, MediaChannel.anime]));
      expect(
        vod.configJson,
        {'apiUrl': 'https://api.example.com/api.php/provide/vod/'},
      );

      final web = result.rules[1];
      expect(web.configJson['searchURL'], contains('@keyword'));
      expect(web.configJson['name'], '动漫解析站');
      expect(web.channels, contains(MediaChannel.anime));

      final book = result.rules[2];
      expect(book.channels, {MediaChannel.novel});
      expect(book.configJson['contentSelector'], '#chapter-content');
    });

    test('顶层数组 / sources / sites / data 包装同样支持', () {
      final list = (mixedCollection['rules'] as List).toList();
      for (final payload in <dynamic>[
        list,
        {'sources': list},
        {'sites': list},
        {'data': list},
      ]) {
        final result = LocalRuleImporter.parse(jsonEncode(payload));
        expect(result.count, 3, reason: '合集包装应被识别：$payload');
      }
    });

    test('单个规则对象（含 name + rule 包装）可直接导入', () {
      final single = LocalRuleImporter.parse(
        jsonEncode({
          'name': '单条动漫站',
          'searchURL': 'https://s.example.com/s?q=@keyword',
          'searchList': '//li',
        }),
      );
      expect(single.count, 1);
      expect(single.rules.single.kind, SourceKind.kazumi);

      final wrapped = LocalRuleImporter.parse(
        jsonEncode({
          'name': '包装书源',
          'rule': {
            'channel': 'comic',
            'baseUrl': 'https://c.example.com',
            'searchList': '//div',
            'imageList': '#images img',
          },
        }),
      );
      expect(wrapped.count, 1);
      expect(wrapped.rules.single.kind, SourceKind.bookRule);
      expect(wrapped.rules.single.name, '包装书源');
      expect(wrapped.rules.single.channels, {MediaChannel.comic});
    });

    test('缺少 name 或无法识别类型的条目被跳过，不影响其余规则', () {
      final result = LocalRuleImporter.parse(
        jsonEncode([
          {'apiUrl': 'https://api.example.com/api.php/provide/vod/'},
          {'name': '无关条目', 'foo': 'bar'},
          {
            'name': '有效接口',
            'apiUrl': 'https://ok.example.com/api.php/provide/vod/',
          },
        ]),
      );
      expect(result.count, 1);
      expect(result.rules.single.name, '有效接口');
    });
  });

  group('Base64 规则串解码', () {
    test('带换行与空白的 Base64 串可自动清洗并导入', () {
      final encoded = base64Encode(utf8.encode(jsonEncode(mixedCollection)));
      final messy = '  ${encoded.substring(0, 24)}\n\t'
          '${encoded.substring(24, encoded.length - 8)}\r\n'
          '${encoded.substring(encoded.length - 8)}  ';

      final result = LocalRuleImporter.parse(messy);
      expect(result.error, isNull);
      expect(result.count, 3);
      expect(result.rules.first.name, '高清影视接口');
    });

    test('省略补位符的 Base64 串同样可解码', () {
      final encoded = base64Encode(utf8.encode(jsonEncode(mixedCollection)));
      final unpadded = encoded.replaceAll('=', '');
      final result = LocalRuleImporter.parse(unpadded);
      expect(result.count, 3);
    });

    test('纯文本 / 非法内容给出清晰错误', () {
      expect(LocalRuleImporter.parse('这不是 JSON').error, contains('JSON 格式无效'));
      expect(LocalRuleImporter.parse('').error, isNotNull);
      expect(() => LocalRuleImporter.decodeRulePayload('%%%'),
          throwsA(isA<FormatException>()));
    });

    test('空数组视为没有可导入内容', () {
      final result = LocalRuleImporter.parse('[]');
      expect(result.isEmpty, isTrue);
      expect(result.error, contains('未找到可导入的规则内容'));
    });
  });

  group('name + kind 去重覆盖与入库配置', () {
    test('同批次重复条目只保留首条', () {
      final result = LocalRuleImporter.parse(
        jsonEncode([
          {
            'name': '重复接口',
            'apiUrl': 'https://a.example.com/api.php/provide/vod/',
          },
          {
            'name': '重复接口',
            'apiUrl': 'https://b.example.com/api.php/provide/vod/',
          },
        ]),
      );
      expect(result.count, 1);
      final configs = LocalRuleImporter.toSourceConfigs(result.rules, nowMs: 9);
      expect(configs, hasLength(1));
      expect(configs.single.id, 'local_vod_重复接口');
    });

    test('命中已安装同名同类型源时复用 ID / 启用状态 / 排序', () {
      final result = LocalRuleImporter.parse(jsonEncode(mixedCollection));
      final installed = SourceConfig(
        id: 'store_高清影视接口',
        kind: SourceKind.maccms,
        name: '高清影视接口',
        channels: const {MediaChannel.video},
        configJson: jsonEncode({'apiUrl': 'https://old.example.com/api.php'}),
        enabled: false,
        sortOrder: 7,
        updatedAtMs: 1,
      );

      final configs = LocalRuleImporter.toSourceConfigs(
        result.rules,
        existing: [installed],
        nowMs: 12345,
      );

      expect(configs, hasLength(3));
      expect(configs.first.id, 'store_高清影视接口');
      expect(configs.first.enabled, isFalse);
      expect(configs.first.sortOrder, 7);
      expect(configs.first.updatedAtMs, 12345);
      expect(
        jsonDecode(configs.first.configJson),
        {'apiUrl': 'https://api.example.com/api.php/provide/vod/'},
      );
      // 其余两条按类型生成稳定 ID
      expect(configs[1].id, startsWith('local_rule_'));
      expect(configs[2].id, startsWith('local_book_'));
      expect(configs[2].channels, {MediaChannel.novel});
    });
  });
}
