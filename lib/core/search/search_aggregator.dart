import '../models/media_channel.dart';
import '../models/work.dart';
import '../sources/source_adapter.dart';

/// 同名聚合后的搜索结果。
///
/// 一份实体同时承载：主 [Work]（官方元数据优先）、全部自定义源命中
/// [matchedHits]，以及用于搜索卡片展示「已匹配 N 个源」的
/// [matchedSourceCount]。
class AggregatedWork {
  /// 聚合后的主作品条目（官方元数据优先，缺失时由最完整的命中构造）
  final Work work;

  /// 归一化标题（聚合键的一部分，便于调试与二次匹配）
  final String normalizedTitle;

  /// 同组全部自定义源命中（详情页可直接复用，无需重新搜索）
  final List<SearchHit> matchedHits;

  /// 命中的去重内容源数量
  final int matchedSourceCount;

  /// 主条目是否来自 Bangumi / TMDB 官方元数据
  final bool hasOfficialMetadata;

  /// 与搜索关键词的匹配等级：0 完全匹配，1 前缀匹配，2 包含，3 其他
  final int matchRank;

  AggregatedWork({
    required this.work,
    required this.normalizedTitle,
    required List<SearchHit> matchedHits,
    required this.matchedSourceCount,
    required this.hasOfficialMetadata,
    required this.matchRank,
  }) : matchedHits = List<SearchHit>.unmodifiable(matchedHits);

  bool get hasPoster => (work.posterUrl ?? '').trim().isNotEmpty;

  int get tagCount => work.tags.length;

  @override
  String toString() => 'AggregatedWork(${work.title} · ${work.channel.key} · '
      'sources=$matchedSourceCount · hits=${matchedHits.length})';
}

/// 多批次搜索结果同名聚合器（纯 Dart，无网络 / 无平台依赖，便于离线单测）。
///
/// 聚合键为 `(normalizeTitle(title), channel)`：同名但不同季（第一季 /
/// 第二季）或不同频道的条目不会被错误合并。
class SearchAggregator {
  const SearchAggregator();

  /// 聚合后最多保留的有效标签数量
  static const int maxMergedTags = 12;

  /// 明显的来源噪声标签，合并时剔除（大小写不敏感）
  static const Set<String> _ignoredTags = {
    '自定义源',
    '影视',
    '动漫',
    '漫画',
    '小说',
    'bangumi',
    'tmdb',
  };

  static const List<String> _chineseDigits = [
    '零',
    '一',
    '二',
    '三',
    '四',
    '五',
    '六',
    '七',
    '八',
    '九',
  ];

  // 保留汉字、假名、韩文、拉丁字母（含带音符字母）与数字；其余标点 / 空白全部剔除。
  static final RegExp _noisePattern = RegExp(
    r'[^a-z0-9\u00c0-\u024f\u3040-\u30ff\u3400-\u4dbf'
    r'\u4e00-\u9fff\uac00-\ud7af]+',
  );

  static final RegExp _cnSeasonPattern = RegExp(r'第\s*(\d{1,2})\s*[季期]');
  static final RegExp _seasonWordPattern = RegExp(
    r'season\s*0*(\d{1,2})',
    caseSensitive: false,
  );
  static final RegExp _ordinalSeasonPattern = RegExp(
    r'(\d{1,2})(?:st|nd|rd|th)\s*season',
    caseSensitive: false,
  );

  // ---------------------------------------------------------------------------
  // 标题归一化
  // ---------------------------------------------------------------------------

  /// 标题归一化：去空白、全角转半角、小写、剔除标点噪声，
  /// 并把 `第2季` / `Season 2` / `2nd Season` 统一成 `第二季`。
  ///
  /// 季数信息会被保留，因此「第一季」与「第二季」不会合并；
  /// 而「第2季」与「第二季」会被视为同一季。
  static String normalizeTitle(String raw) {
    var text = _toHalfWidth(raw).toLowerCase().trim();
    if (text.isEmpty) return '';

    // `×` / `÷` 属于拉丁扩展区但常作为装饰符号（SPY×FAMILY），单独剔除
    text = text.replaceAll(RegExp(r'[×÷]'), '');

    // 季数规范化必须在剔除空格 / 标点之前完成。
    text = text.replaceAllMapped(
      _cnSeasonPattern,
      (m) => '第${_intToChinese(int.tryParse(m.group(1) ?? '') ?? 0)}季',
    );
    text = text.replaceAllMapped(
      _ordinalSeasonPattern,
      (m) => '第${_intToChinese(int.tryParse(m.group(1) ?? '') ?? 0)}季',
    );
    text = text.replaceAllMapped(
      _seasonWordPattern,
      (m) => '第${_intToChinese(int.tryParse(m.group(1) ?? '') ?? 0)}季',
    );

    return text.replaceAll(_noisePattern, '');
  }

  /// 全角 ASCII（U+FF01..U+FF5E）转半角，并处理全角空格。
  static String _toHalfWidth(String raw) {
    final buffer = StringBuffer();
    for (final rune in raw.runes) {
      if (rune == 0x3000) {
        buffer.write(' ');
      } else if (rune >= 0xFF01 && rune <= 0xFF5E) {
        buffer.writeCharCode(rune - 0xFEE0);
      } else {
        buffer.writeCharCode(rune);
      }
    }
    return buffer.toString();
  }

  static String _intToChinese(int value) {
    if (value <= 0 || value >= 100) return '$value';
    if (value < 10) return _chineseDigits[value];
    final tens = value ~/ 10;
    final ones = value % 10;
    final prefix = tens == 1 ? '十' : '${_chineseDigits[tens]}十';
    return ones == 0 ? prefix : '$prefix${_chineseDigits[ones]}';
  }

  // ---------------------------------------------------------------------------
  // 聚合
  // ---------------------------------------------------------------------------

  /// 聚合并排序多批次搜索结果。
  ///
  /// - [bangumiWorks]：Bangumi 官方条目（最高优先级元数据）
  /// - [tmdbWorks]：TMDB 官方条目
  /// - [customHits]：自定义内容源命中
  /// - [keyword]：用于完全匹配 / 前缀匹配优先排序
  /// - [channel]：仅保留该频道（为 null 时跨频道聚合）
  static List<AggregatedWork> aggregate({
    String? keyword,
    List<Work> bangumiWorks = const [],
    List<Work> tmdbWorks = const [],
    List<SearchHit> customHits = const [],
    MediaChannel? channel,
    int? nowMs,
  }) {
    final groups = <String, _Group>{};

    void addOfficial(Work work) {
      if (channel != null && work.channel != channel) return;
      final normalized = normalizeTitle(work.title);
      if (normalized.isEmpty) return;
      groups
          .putIfAbsent('$normalized|${work.channel.key}', _Group.new)
          .officials
          .add(work);
    }

    void addHit(SearchHit hit) {
      if (channel != null && hit.channel != channel) return;
      final normalized = normalizeTitle(hit.title);
      if (normalized.isEmpty) return;
      groups
          .putIfAbsent('$normalized|${hit.channel.key}', _Group.new)
          .hits
          .add(hit);
    }

    for (final work in bangumiWorks) {
      addOfficial(work);
    }
    for (final work in tmdbWorks) {
      addOfficial(work);
    }
    for (final hit in customHits) {
      addHit(hit);
    }

    final normalizedKeyword = normalizeTitle(keyword ?? '');
    final timestamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final results = <AggregatedWork>[];

    for (final entry in groups.entries) {
      final group = entry.value;
      final official = _pickOfficial(group.officials);
      final baseWork =
          official ?? workFromHit(_pickBestHit(group.hits), nowMs: timestamp);

      final poster = _firstNonEmpty([
        baseWork.posterUrl,
        ...group.officials.map((o) => o.posterUrl),
        ...group.hits.map((h) => h.posterUrl),
      ]);
      final backdrop = _firstNonEmpty([
        baseWork.backdropUrl,
        ...group.officials.map((o) => o.backdropUrl),
        poster,
      ]);
      final tags = mergeTags(
        officialWorks: group.officials,
        hits: group.hits,
      );

      final work = baseWork.copyWith(
        posterUrl: poster,
        backdropUrl: backdrop,
        tags: tags,
      );
      final normalizedTitle = entry.key.split('|').first;
      final sourceIds = group.hits
          .map((h) => h.sourceId.trim())
          .where((id) => id.isNotEmpty)
          .toSet();

      results.add(
        AggregatedWork(
          work: work,
          normalizedTitle: normalizedTitle,
          matchedHits: group.hits,
          matchedSourceCount: sourceIds.length,
          hasOfficialMetadata: group.officials.isNotEmpty,
          matchRank: _matchRank(normalizedTitle, normalizedKeyword),
        ),
      );
    }

    results.sort(_compareAggregated);
    return results;
  }

  /// 由命中条目构造兜底 [Work]（无官方元数据时使用）。
  static Work workFromHit(SearchHit hit, {int? nowMs}) {
    return Work(
      id: 'src_${hit.sourceId}_${hit.remoteKey}',
      channel: hit.channel,
      title: hit.title,
      posterUrl: (hit.posterUrl ?? '').trim().isEmpty ? null : hit.posterUrl,
      year: hit.year,
      tags: hit.tags,
      updatedAtMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 合并官方标签与命中标签：去重、剔除来源噪声、最多保留 12 个。
  static List<String> mergeTags({
    Iterable<Work> officialWorks = const [],
    Iterable<SearchHit> hits = const [],
  }) {
    final merged = <String>[];
    final seen = <String>{};

    void add(String raw) {
      if (merged.length >= maxMergedTags) return;
      final tag = raw.trim();
      if (tag.isEmpty || tag.runes.length > 20) return;
      final key = tag.toLowerCase().replaceAll(RegExp(r'\s+'), '');
      if (key.isEmpty || _ignoredTags.contains(key)) return;
      if (!seen.add(key)) return;
      merged.add(tag);
    }

    for (final work in officialWorks) {
      for (final tag in work.tags) {
        add(tag);
      }
    }
    for (final hit in hits) {
      for (final tag in hit.tags) {
        add(tag);
      }
    }
    return merged;
  }

  static Work? _pickOfficial(List<Work> officials) {
    if (officials.isEmpty) return null;
    Work? best;
    var bestScore = -1;
    for (final work in officials) {
      final score = _metadataScore(work);
      // 严格大于：并列时保留先出现的 Bangumi 条目
      if (score > bestScore) {
        bestScore = score;
        best = work;
      }
    }
    return best;
  }

  static int _metadataScore(Work work) {
    var score = 0;
    if ((work.posterUrl ?? '').trim().isNotEmpty) score += 8;
    if ((work.backdropUrl ?? '').trim().isNotEmpty) score += 1;
    if ((work.summary ?? '').trim().isNotEmpty) score += 4;
    if (work.publicRating > 0) score += 2;
    if (work.year != null) score += 2;
    score += work.tags.length > 3 ? 3 : work.tags.length;
    return score;
  }

  static SearchHit _pickBestHit(List<SearchHit> hits) {
    SearchHit? best;
    var bestScore = -1;
    for (final hit in hits) {
      var score = 0;
      if ((hit.posterUrl ?? '').trim().isNotEmpty) score += 2;
      if (hit.year != null) score += 1;
      if (score > bestScore) {
        bestScore = score;
        best = hit;
      }
    }
    return best!;
  }

  static String? _firstNonEmpty(Iterable<String?> candidates) {
    for (final candidate in candidates) {
      final trimmed = (candidate ?? '').trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }

  static int _matchRank(String normalizedTitle, String normalizedKeyword) {
    if (normalizedKeyword.isEmpty) return 0;
    if (normalizedTitle == normalizedKeyword) return 0;
    if (normalizedTitle.startsWith(normalizedKeyword)) return 1;
    if (normalizedTitle.contains(normalizedKeyword)) return 2;
    return 3;
  }

  static int _compareAggregated(AggregatedWork a, AggregatedWork b) {
    final byMatch = a.matchRank.compareTo(b.matchRank);
    if (byMatch != 0) return byMatch;

    final byOfficial = (b.hasOfficialMetadata ? 1 : 0)
        .compareTo(a.hasOfficialMetadata ? 1 : 0);
    if (byOfficial != 0) return byOfficial;

    final byPoster = (b.hasPoster ? 1 : 0).compareTo(a.hasPoster ? 1 : 0);
    if (byPoster != 0) return byPoster;

    final bySources = b.matchedSourceCount.compareTo(a.matchedSourceCount);
    if (bySources != 0) return bySources;

    final byRating = b.work.publicRating.compareTo(a.work.publicRating);
    if (byRating != 0) return byRating;

    final byTitle = a.work.title.compareTo(b.work.title);
    if (byTitle != 0) return byTitle;
    return a.work.id.compareTo(b.work.id);
  }
}

class _Group {
  final List<Work> officials = [];
  final List<SearchHit> hits = [];
}
