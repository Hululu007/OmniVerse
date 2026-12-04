import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/models/media_channel.dart';
import 'package:omniverse/core/models/source_config.dart';
import 'package:omniverse/core/sources/store/rule_repo_client.dart';

void main() {
  final client = RuleRepoClient();
  final indexUri = Uri.parse('https://example.com/repo/index.json');

  group('模式 A：扁平目录仓库（index.json + <name>.json）', () {
    test('解析条目并为缺失下载地址的规则补全目录路径（中文名 URL 编码）', () {
      final decoded = jsonDecode(jsonEncode([
        {
          'name': '示例规则',
          'version': '1.2',
          'author': '规则维护者',
          'description': '示例描述',
          'lastUpdate': '2025-01-01',
        },
        {
          'name': 'english_rule',
          'version': '2.0',
          'url': 'https://cdn.example.com/rules/english.json',
        },
        {'name': '无版本规则'},
      ]));

      final entries = client.parseRepoIndex(decoded, indexUri: indexUri);

      expect(entries.length, 3);
      expect(entries[0].name, '示例规则');
      expect(entries[0].version, '1.2');
      expect(entries[0].author, '规则维护者');
      expect(entries[0].description, '示例描述');
      expect(entries[0].lastUpdate, '2025-01-01');
      expect(
        entries[0].downloadUrl,
        'https://example.com/repo/${Uri.encodeComponent('示例规则')}.json',
      );
      expect(entries[1].downloadUrl, 'https://cdn.example.com/rules/english.json');
      expect(entries[2].version, '1.0');
      expect(
        entries[2].downloadUrl,
        'https://example.com/repo/${Uri.encodeComponent('无版本规则')}.json',
      );
    });

    test('normalizeIndexUrl：目录自动补全 index.json，已带 .json 则原样保留', () {
      expect(
        RuleRepoClient.normalizeIndexUrl('https://example.com/repo'),
        'https://example.com/repo/index.json',
      );
      expect(
        RuleRepoClient.normalizeIndexUrl('https://example.com/repo/'),
        'https://example.com/repo/index.json',
      );
      expect(
        RuleRepoClient.normalizeIndexUrl('https://example.com/repo/index.json'),
        'https://example.com/repo/index.json',
      );
      expect(
        RuleRepoClient.normalizeIndexUrl(' https://example.com/list.JSON '),
        'https://example.com/list.JSON',
      );
      expect(RuleRepoClient.normalizeIndexUrl(''), '');
    });

    test('索引位于子目录时，规则文件落在同一目录下', () {
      final entries = client.parseRepoIndex(
        [
          {'name': '规则 A'},
        ],
        indexUri: Uri.parse('https://cdn.example.com/group/sub/rules.json'),
      );
      expect(
        entries.single.downloadUrl,
        'https://cdn.example.com/group/sub/${Uri.encodeComponent('规则 A')}.json',
      );
    });
  });

  group('模式 B：单文件合集仓库', () {
    test('顶层对象 rules 同时包含视频接口源与网页解析规则', () {
      final decoded = {
        'name': '示例合集',
        'rules': [
          {
            'name': '接口源',
            'version': '3.1',
            'author': '维护者',
            'apiUrl': 'https://api.example.com/api.php/provide/vod/',
          },
          {
            'name': '解析规则',
            'version': '1.4',
            'searchURL': 'https://site.example.com/search?q=@keyword',
            'searchList': '//div[@class="item"]',
            'searchName': './a/text()',
            'searchResult': './a/@href',
          },
        ],
      };

      final entries = client.parseRepoIndex(
        decoded,
        indexUri: Uri.parse('https://example.com/all.json'),
      );

      expect(entries.length, 2);
      expect(entries[0].kind, SourceKind.maccms);
      expect(entries[0].hasInlineRule, isTrue);
      expect(entries[0].downloadUrl, isNull);
      expect(entries[0].inlineRuleJson!['apiUrl'], contains('api.php'));

      expect(entries[1].kind, SourceKind.kazumi);
      expect(entries[1].hasInlineRule, isTrue);
      expect(entries[1].downloadUrl, isNull);
      expect(
        entries[1].inlineRuleJson!['searchURL'],
        'https://site.example.com/search?q=@keyword',
      );
      expect(entries[1].channels, contains(MediaChannel.anime));
    });

    test('顶层数组视为合集仓库，sources / sites 包装同样支持', () {
      final list = [
        {
          'name': '站点规则',
          'searchURL': 'https://s.example.com/s?q=@keyword',
          'searchList': '//li',
        },
      ];
      final fromList = client.parseRepoIndex(
        list,
        indexUri: Uri.parse('https://example.com/sites.json'),
      );
      expect(fromList.single.kind, SourceKind.kazumi);
      expect(fromList.single.downloadUrl, isNull);

      for (final key in ['sources', 'sites']) {
        final wrapped = client.parseRepoIndex(
          {
            key: list,
          },
          indexUri: Uri.parse('https://example.com/sites.json'),
        );
        expect(wrapped.length, 1, reason: '顶层 $key 数组应被识别');
        expect(wrapped.single.name, '站点规则');
      }
    });
  });

  group('版本号比较与安装状态', () {
    test('compareVersions 逐段数字比较', () {
      expect(client.compareVersions('1.10', '1.2'), 1);
      expect(client.compareVersions('1.2', '1.10'), -1);
      expect(client.compareVersions('2.0', '1.9.9'), 1);
      expect(client.compareVersions('1.9.9', '2.0'), -1);
      expect(client.compareVersions('1.0', '1.0.0'), 0);
      expect(client.compareVersions('v1.0.1', '1.0.0'), 1);
      expect(client.compareVersions('1.0', '1.0'), 0);
    });

    test('computeInstallState 依据 configJson 中的 version 判定', () {
      const entry = RuleRepoEntry(name: '示例规则', version: '1.4');
      final installed = SourceConfig(
        id: 'src_1',
        kind: SourceKind.kazumi,
        name: '示例规则',
        channels: const {MediaChannel.anime},
        configJson: jsonEncode({'version': '1.2'}),
        updatedAtMs: 1,
      );

      expect(
        client.computeInstallState(entry, const []),
        RuleInstallState.notInstalled,
      );
      expect(
        client.computeInstallState(entry, [installed]),
        RuleInstallState.updateAvailable,
      );
      expect(
        client.computeInstallState(entry, [
          installed.copyWith(configJson: jsonEncode({'version': '1.4'})),
        ]),
        RuleInstallState.installed,
      );
      expect(
        client.computeInstallState(entry, [
          installed.copyWith(configJson: jsonEncode({'version': '1.10'})),
        ]),
        RuleInstallState.installed,
      );
      expect(
        client.computeInstallState(entry, [
          installed.copyWith(name: '其它规则'),
        ]),
        RuleInstallState.notInstalled,
      );
    });
  });

  group('脏数据容错与安装', () {
    test('非对象、缺少 name、空 name 的条目全部跳过', () {
      final entries = client.parseRepoIndex(
        [
          null,
          'oops',
          42,
          {'version': '1.0'},
          {'name': '   '},
          {'name': '有效规则', 'version': '0.9'},
        ],
        indexUri: indexUri,
      );
      expect(entries.length, 1);
      expect(entries.single.name, '有效规则');
    });

    test('无法识别的顶层结构返回空列表而不是抛异常', () {
      expect(client.parseRepoIndex(null, indexUri: indexUri), isEmpty);
      expect(client.parseRepoIndex('not-a-repo', indexUri: indexUri), isEmpty);
      expect(
        client.parseRepoIndex({'foo': []}, indexUri: indexUri),
        isEmpty,
      );
      expect(client.parseRepoIndex(const [], indexUri: indexUri), isEmpty);
    });

    test('installEntry 使用内联规则写入版本号与稳定 ID', () async {
      final entry = RuleRepoEntry(
        name: '示例 规则',
        version: '2.3',
        inlineRuleJson: {
          'name': '原始名称',
          'searchURL': 'https://x.example.com/s?q=@keyword',
          'searchList': '//li',
        },
      );

      final config = await client.installEntry(entry);

      expect(config.id, 'store_示例_规则');
      expect(config.name, '示例 规则');
      expect(config.kind, SourceKind.kazumi);
      expect(config.version, '2.3');
      final decoded = jsonDecode(config.configJson) as Map<String, dynamic>;
      expect(decoded['version'], '2.3');
      expect(decoded['name'], '示例 规则');
      expect(decoded['searchList'], '//li');
    });

    test('installEntry 识别视频接口源并复用同名已安装源的 ID', () async {
      final entry = RuleRepoEntry(
        name: '接口源',
        version: '3.2',
        inlineRuleJson: {
          'apiUrl': 'https://api.example.com/api.php/provide/vod/',
        },
      );
      final existing = SourceConfig(
        id: 'store_接口源',
        kind: SourceKind.maccms,
        name: '接口源',
        channels: const {MediaChannel.video},
        configJson: jsonEncode({'apiUrl': 'https://old.example.com/api.php'}),
        enabled: false,
        sortOrder: 4,
        updatedAtMs: 1,
      );

      final config = await client.installEntry(
        entry,
        existing: existing,
        repoUrl: 'https://example.com/repo/index.json',
      );

      expect(config.id, existing.id);
      expect(config.kind, SourceKind.maccms);
      expect(config.enabled, isFalse);
      expect(config.sortOrder, 4);
      expect(config.repoUrl, 'https://example.com/repo/index.json');
      expect(config.version, '3.2');
    });

    test('installEntry 对无法识别的规则内容抛出 FormatException', () async {
      final entry = RuleRepoEntry(
        name: '坏规则',
        version: '1.0',
        inlineRuleJson: {'foo': 'bar'},
      );
      expect(
        () => client.installEntry(entry),
        throwsA(isA<FormatException>()),
      );
    });

    test('installEntry 缺少下载地址时抛出 FormatException', () async {
      const entry = RuleRepoEntry(name: '无地址规则');
      expect(
        () => client.installEntry(entry),
        throwsA(isA<FormatException>()),
      );
    });

    test('扁平目录条目的 useNativePlayer 会被识别并在安装时回填', () async {
      final entries = client.parseRepoIndex(
        [
          {
            'name': '原生播放规则',
            'version': '1.1',
            'useNativePlayer': true,
            'downloadUrl': 'https://example.com/rules/native.json',
          },
        ],
        indexUri: indexUri,
      );
      expect(entries.single.useNativePlayer, isTrue);

      final config = await client.installEntry(
        RuleRepoEntry(
          name: '原生播放规则',
          version: '1.1',
          useNativePlayer: true,
          inlineRuleJson: {
            'apiUrl': 'https://api.example.com/api.php/provide/vod/',
          },
        ),
      );
      final decoded = jsonDecode(config.configJson) as Map<String, dynamic>;
      expect(decoded['useNativePlayer'], isTrue);
    });

    test('probeTargetOf 优先 apiUrl，其次 baseURL', () {
      expect(
        client.probeTargetOf(
          SourceConfig(
            id: 'a',
            kind: SourceKind.maccms,
            name: 'A',
            channels: const {MediaChannel.video},
            configJson: jsonEncode({'apiUrl': 'https://api.example.com/vod'}),
            updatedAtMs: 0,
          ),
        ),
        'https://api.example.com/vod',
      );
      expect(
        client.probeTargetOf(
          SourceConfig(
            id: 'b',
            kind: SourceKind.kazumi,
            name: 'B',
            channels: const {MediaChannel.anime},
            configJson: jsonEncode({'baseURL': 'https://site.example.com'}),
            updatedAtMs: 0,
          ),
        ),
        'https://site.example.com',
      );
      expect(
        client.probeTargetOf(
          SourceConfig(
            id: 'c',
            kind: SourceKind.kazumi,
            name: 'C',
            channels: const {MediaChannel.anime},
            configJson: '{}',
            updatedAtMs: 0,
          ),
        ),
        isNull,
      );
    });
  });
}
