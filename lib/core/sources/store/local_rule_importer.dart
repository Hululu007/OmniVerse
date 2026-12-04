import 'dart:convert';

import '../../models/media_channel.dart';
import '../../models/source_config.dart';
import '../book_rule/book_rule_adapter.dart';

/// 统一智能导入解析器：把「本地规则文件 / 粘贴内容 / 订阅地址」里的
/// 明文 JSON 或 Base64 编码规则串，自动识别为视频接口源、网页解析规则、
/// 书漫解析规则三类，并批量生成可直接入库的 [SourceConfig]。
///
/// 全部方法都是纯函数（无网络、无数据库、无 UI），便于离线单元测试。

/// 单条已识别的规则
class ParsedLocalRule {
  /// 规则名称（入库后的源名称）
  final String name;

  /// 识别出的源类型
  final SourceKind kind;

  /// 规则适用的内容频道
  final Set<MediaChannel> channels;

  /// 写入 `sources.configJson` 的规则内容
  final Map<String, dynamic> configJson;

  /// 规则版本号（缺省为 null）
  final String? version;

  const ParsedLocalRule({
    required this.name,
    required this.kind,
    required this.channels,
    required this.configJson,
    this.version,
  });

  @override
  String toString() => 'ParsedLocalRule($name, ${kind.key})';
}

/// 解析结果：成功时 [rules] 非空，失败时 [error] 给出可展示的原因
class LocalRuleImportResult {
  final List<ParsedLocalRule> rules;
  final String? error;

  const LocalRuleImportResult({
    this.rules = const [],
    this.error,
  });

  int get count => rules.length;

  bool get isEmpty => rules.isEmpty;

  int countOf(SourceKind kind) =>
      rules.where((rule) => rule.kind == kind).length;

  /// 汇总文案，例如 `已导入 30 条规则（视频接口 16 · 网页规则 14）`
  String get summary => LocalRuleImporter.summaryOf(rules);
}

class LocalRuleImporter {
  const LocalRuleImporter._();

  /// 支持识别的顶层包装键（单文件合集仓库的常见形态）
  static const List<String> _collectionKeys = [
    'rules',
    'sources',
    'sites',
    'data',
    'list',
    'items',
  ];

  static const List<String> _bookSignalKeys = [
    'contentSelector',
    'content',
    'novelContent',
    'imageSelector',
    'imageList',
    'images',
    'chapterList',
    'catalogList',
  ];

  static const List<String> _webRuleKeys = [
    'searchURL',
    'searchUrl',
    'search_url',
    'searchList',
    'search_list',
    'chapterResult',
    'baseURL',
    'baseUrl',
    'base_url',
  ];

  static const List<String> _apiKeys = ['apiUrl', 'api', 'api_url'];

  // ---------------------------------------------------------------- 解码

  /// 解码规则串：优先按明文 JSON 解析，失败后自动去空白按 Base64 解码。
  ///
  /// 抛出 [FormatException] 表示既不是合法 JSON，也不是 Base64 规则串。
  static dynamic decodeRulePayload(String raw) {
    final text = _stripBom(raw).trim();
    if (text.isEmpty) {
      throw const FormatException('规则内容为空');
    }
    try {
      return jsonDecode(text);
    } catch (_) {
      // 继续尝试 Base64
    }

    // 自动去掉换行、空格、制表符以及可能存在的引号 / data URL 前缀
    var compact = text.replaceAll(RegExp(r'\s+'), '');
    compact = compact.replaceFirst(
      RegExp(r'^data:[^,]*base64,', caseSensitive: false),
      '',
    );
    compact = compact.replaceAll('"', '').replaceAll("'", '');
    final bytes = base64Decode(base64.normalize(compact));
    return jsonDecode(utf8.decode(bytes));
  }

  // ---------------------------------------------------------------- 解析

  /// 解析规则串为可入库的规则列表
  static LocalRuleImportResult parse(String raw) {
    dynamic decoded;
    try {
      decoded = decodeRulePayload(raw);
    } on FormatException {
      return const LocalRuleImportResult(
        error: 'JSON 格式无效（已尝试明文 JSON 与 Base64 解码），请检查内容',
      );
    } catch (_) {
      return const LocalRuleImportResult(
        error: 'JSON 格式无效（已尝试明文 JSON 与 Base64 解码），请检查内容',
      );
    }

    final items = _extractItems(decoded);
    if (items.isEmpty) {
      return const LocalRuleImportResult(error: '未找到可导入的规则内容');
    }

    final rules = <ParsedLocalRule>[];
    final seen = <String>{};
    for (final item in items) {
      if (item is! Map) continue;
      final map = <String, dynamic>{
        for (final entry in item.entries) entry.key.toString(): entry.value,
      };
      final rule = parseSingle(map);
      if (rule == null) continue;
      // 同一份文件内按 name + kind 去重
      if (!seen.add('${rule.kind.key}|${rule.name}')) continue;
      rules.add(rule);
    }

    if (rules.isEmpty) {
      return const LocalRuleImportResult(
        error: '未找到可识别的规则（需包含 apiUrl / searchURL / contentSelector 等字段）',
      );
    }
    return LocalRuleImportResult(rules: rules);
  }

  /// 识别并规范化单条规则；无法识别时返回 null
  static ParsedLocalRule? parseSingle(Map<String, dynamic> rawMap) {
    var map = rawMap;
    // 兼容 { name: "...", rule: { ... } } 包装
    final nested = rawMap['rule'];
    if (nested is Map) {
      map = <String, dynamic>{
        for (final entry in nested.entries) entry.key.toString(): entry.value,
      };
      final outerName = (rawMap['name'] ?? '').toString().trim();
      if (outerName.isNotEmpty &&
          (map['name'] ?? '').toString().trim().isEmpty) {
        map['name'] = outerName;
      }
    }

    final name = (map['name'] ?? '').toString().trim();
    if (name.isEmpty) return null;

    final kind = detectKind(map);
    if (kind == null) return null;

    final version = (map['version'] ?? '').toString().trim();
    final normalized = <String, dynamic>{...map}..['name'] = name;

    switch (kind) {
      case SourceKind.maccms:
        final apiUrl = httpApiUrlOf(map);
        if (apiUrl == null) return null;
        return ParsedLocalRule(
          name: name,
          kind: SourceKind.maccms,
          channels: const {MediaChannel.video, MediaChannel.anime},
          configJson: <String, dynamic>{'apiUrl': apiUrl},
          version: version.isEmpty ? null : version,
        );
      case SourceKind.kazumi:
        return ParsedLocalRule(
          name: name,
          kind: SourceKind.kazumi,
          channels: const {MediaChannel.anime, MediaChannel.video},
          configJson: normalized,
          version: version.isEmpty ? null : version,
        );
      case SourceKind.bookRule:
        try {
          final rule = BookRule.fromJson(normalized);
          return ParsedLocalRule(
            name: name,
            kind: SourceKind.bookRule,
            channels: {rule.mediaChannel},
            configJson: normalized,
            version: version.isEmpty ? null : version,
          );
        } catch (_) {
          return null;
        }
      default:
        return null;
    }
  }

  /// 自动识别规则类型：视频接口源 → 书漫规则 → 网页解析规则
  static SourceKind? detectKind(Map<String, dynamic> map) {
    if (httpApiUrlOf(map) != null) return SourceKind.maccms;

    final explicit =
        (map['kind'] ?? map['type'] ?? '').toString().trim().toLowerCase();
    if (explicit == 'bookrule' || explicit == 'comic' || explicit == 'novel') {
      return SourceKind.bookRule;
    }
    if (explicit == 'kazumi' || explicit == 'web') {
      return SourceKind.kazumi;
    }

    if (_hasBookSignals(map)) return SourceKind.bookRule;
    if (_hasAnyValue(map, _webRuleKeys)) return SourceKind.kazumi;
    if (BookRule.looksLikeBookRule(map)) return SourceKind.bookRule;
    return null;
  }

  /// 取出 http / https 接口地址（`apiUrl` / `api`），非法地址返回 null
  static String? httpApiUrlOf(Map<String, dynamic> map) {
    for (final key in _apiKeys) {
      final value = (map[key] ?? '').toString().trim();
      if (_isHttpUrl(value)) return value;
    }
    return null;
  }

  // ---------------------------------------------------------------- 入库

  /// 生成待写入的 [SourceConfig] 列表
  ///
  /// 按 `name + kind` 去重覆盖：命中 [existing] 中同名同类型源时复用其 ID、
  /// 启用状态与排序，避免重复安装产生多条记录；同批次内的重复项只保留首条。
  static List<SourceConfig> toSourceConfigs(
    List<ParsedLocalRule> rules, {
    List<SourceConfig> existing = const [],
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final configs = <SourceConfig>[];
    final seen = <String>{};

    for (final rule in rules) {
      final key = '${rule.kind.key}|${rule.name}';
      if (!seen.add(key)) continue;

      SourceConfig? previous;
      for (final source in existing) {
        if (source.kind == rule.kind && source.name.trim() == rule.name) {
          previous = source;
          break;
        }
      }

      configs.add(
        SourceConfig(
          id: previous?.id ?? buildId(rule),
          kind: rule.kind,
          name: rule.name,
          channels: rule.channels,
          configJson: jsonEncode(rule.configJson),
          enabled: previous?.enabled ?? true,
          sortOrder: previous?.sortOrder ?? 0,
          repoUrl: previous?.repoUrl,
          version: rule.version ?? previous?.version,
          updatedAtMs: now,
        ),
      );
    }
    return configs;
  }

  /// 稳定的本地规则 ID：`local_<类型>_<规范化名称>`
  static String buildId(ParsedLocalRule rule) {
    final prefix = switch (rule.kind) {
      SourceKind.maccms => 'local_vod',
      SourceKind.kazumi => 'local_rule',
      SourceKind.bookRule => 'local_book',
      _ => 'local_${rule.kind.key}',
    };
    return '${prefix}_${_slugOf(rule.name)}';
  }

  /// 汇总文案：`已导入 30 条规则（视频接口 16 · 网页规则 14）`
  static String summaryOf(List<ParsedLocalRule> rules) {
    final parts = <String>[];
    void add(SourceKind kind, String label) {
      final count = rules.where((rule) => rule.kind == kind).length;
      if (count > 0) parts.add('$label $count');
    }

    add(SourceKind.maccms, '视频接口');
    add(SourceKind.kazumi, '网页规则');
    add(SourceKind.bookRule, '书漫规则');
    final detail = parts.isEmpty ? '' : '（${parts.join(' · ')}）';
    return '已导入 ${rules.length} 条规则$detail';
  }

  // ---------------------------------------------------------------- 内部工具

  static List<dynamic> _extractItems(dynamic decoded) {
    if (decoded is List) return decoded;
    if (decoded is Map) {
      for (final key in _collectionKeys) {
        final value = decoded[key];
        if (value is List) return value;
        if (value is Map) {
          final nestedItems = _extractItems(value);
          if (nestedItems.isNotEmpty) return nestedItems;
        }
      }
      final nested = decoded['rule'];
      if (nested is Map) return [decoded];
      if ((decoded['name'] ?? '').toString().trim().isNotEmpty) {
        return [decoded];
      }
      // 单条规则对象即使缺 name 也交给 parseSingle 决定是否可用
      if (detectKind(<String, dynamic>{
            for (final entry in decoded.entries)
              entry.key.toString(): entry.value,
          }) !=
          null) {
        return [decoded];
      }
    }
    return const [];
  }

  static bool _hasBookSignals(Map<String, dynamic> map) =>
      _hasAnyValue(map, _bookSignalKeys);

  static bool _hasAnyValue(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value == null) continue;
      if (value is List && value.isNotEmpty) return true;
      if (value is Map && value.isNotEmpty) return true;
      if (value is String && value.trim().isNotEmpty) return true;
    }
    return false;
  }

  static bool _isHttpUrl(String raw) {
    final lower = raw.toLowerCase();
    return lower.startsWith('http://') || lower.startsWith('https://');
  }

  static String _stripBom(String raw) {
    var text = raw;
    while (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF) {
      text = text.substring(1);
    }
    return text;
  }

  static String _slugOf(String name) {
    final slug = name
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u4e00-\u9fa5]+'), '_')
        .replaceAll(RegExp('_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    if (slug.isNotEmpty) return slug;
    var hash = 0;
    for (final unit in name.codeUnits) {
      hash = (hash * 31 + unit) & 0x3fffffff;
    }
    return '$hash';
  }
}
