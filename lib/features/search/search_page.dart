import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/metadata/bangumi_client.dart';
import '../../core/metadata/tmdb_client.dart';
import '../../core/models/media_channel.dart';
import '../../core/models/work.dart';
import '../../core/providers/app_providers.dart';
import '../../core/search/search_aggregator.dart';
import '../../core/sources/source_adapter.dart';
import '../../core/sources/source_registry.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import '../../core/widgets/poster_artwork.dart';
import '../detail/work_detail_page.dart';

/// 全局聚合搜索页：
/// - 并发检索 Bangumi + TMDB + 已启用规则源，按「归一化标题 + 频道」同名聚合去重
/// - 自动继承高质量官方海报并统计命中的内容源数量
/// - 支持热门标签快捷筛选与 `#标签` 标签检索
class SearchPage extends ConsumerStatefulWidget {
  final String? initialQuery;
  final String? initialTag;
  final MediaChannel? initialChannel;

  const SearchPage({
    super.key,
    this.initialQuery,
    this.initialTag,
    this.initialChannel,
  });

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  static const List<String> _hotTags = [
    '恋爱',
    '科幻',
    '悬疑',
    '奇幻',
    '动作',
    '校园',
    '喜剧',
    '治愈',
    '冒险',
    '犯罪',
  ];

  final TextEditingController _ctrl = TextEditingController();
  MediaChannel? _channel;
  String? _activeTag;
  bool _loading = false;
  List<AggregatedWork> _results = const [];
  String? _statusHint;

  @override
  void initState() {
    super.initState();
    _channel = widget.initialChannel;
    if ((widget.initialTag ?? '').trim().isNotEmpty) {
      _activeTag = widget.initialTag!.trim();
      _ctrl.text = '#$_activeTag';
      WidgetsBinding.instance.addPostFrameCallback((_) => _doTagSearch(_activeTag!));
    } else if ((widget.initialQuery ?? '').trim().isNotEmpty) {
      _ctrl.text = widget.initialQuery!.trim();
      WidgetsBinding.instance.addPostFrameCallback((_) => _doSearch());
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _doTagSearch(String tag) async {
    final cleanTag = tag.trim().replaceFirst(RegExp(r'^#+'), '');
    if (cleanTag.isEmpty) return;
    setState(() {
      _activeTag = cleanTag;
      _loading = true;
      _statusHint = null;
    });

    final settings = ref.read(omniSettingsProvider);
    final configs = ref.read(sourcesProvider).valueOrNull ?? const [];

    try {
      final results = await Future.wait<dynamic>([
        BangumiClient.searchByTag(cleanTag, channel: _channel)
            .catchError((_) => const <Work>[]),
        if (settings.tmdbReadToken.isNotEmpty &&
            (_channel == null || _channel == MediaChannel.video))
          TmdbClient.searchByGenreTag(
            cleanTag,
            readToken: settings.tmdbReadToken,
          ).catchError((_) => const <Work>[])
        else
          Future.value(const <Work>[]),
        SourceRegistry.aggregateSearch(
          configs: configs,
          keyword: cleanTag,
          channel: _channel,
        ).catchError((_) => const <SearchHit>[]),
      ]);

      final aggregated = SearchAggregator.aggregate(
        keyword: cleanTag,
        bangumiWorks: results[0] as List<Work>,
        tmdbWorks: results[1] as List<Work>,
        customHits: results[2] as List<SearchHit>,
        channel: _channel,
      );

      if (mounted) {
        setState(() {
          _results = aggregated;
          _loading = false;
          if (aggregated.isEmpty) {
            _statusHint = '未找到标签“#$cleanTag”下的相关作品';
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _statusHint = '标签搜索失败：$e';
        });
      }
    }
  }

  Future<void> _doSearch() async {
    final raw = _ctrl.text.trim();
    if (raw.isEmpty) return;
    if (raw.startsWith('#') && raw.length > 1) {
      await _doTagSearch(raw.substring(1));
      return;
    }

    setState(() {
      _activeTag = null;
      _loading = true;
      _statusHint = null;
    });

    final settings = ref.read(omniSettingsProvider);
    final configs = ref.read(sourcesProvider).valueOrNull ?? const [];

    try {
      final results = await Future.wait<dynamic>([
        BangumiClient.searchSubjects(raw, channel: _channel)
            .catchError((_) => const <Work>[]),
        if (settings.tmdbReadToken.isNotEmpty &&
            (_channel == null || _channel == MediaChannel.video))
          TmdbClient.searchMulti(
            readToken: settings.tmdbReadToken,
            keyword: raw,
          ).catchError((_) => const <Work>[])
        else
          Future.value(const <Work>[]),
        SourceRegistry.aggregateSearch(
          configs: configs,
          keyword: raw,
          channel: _channel,
        ).catchError((_) => const <SearchHit>[]),
      ]);

      final aggregated = SearchAggregator.aggregate(
        keyword: raw,
        bangumiWorks: results[0] as List<Work>,
        tmdbWorks: results[1] as List<Work>,
        customHits: results[2] as List<SearchHit>,
        channel: _channel,
      );

      if (mounted) {
        setState(() {
          _results = aggregated;
          _loading = false;
          if (aggregated.isEmpty) _statusHint = '未找到与“$raw”匹配的作品';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _statusHint = '搜索失败：$e';
        });
      }
    }
  }

  void _triggerActiveQuery() {
    if (_activeTag != null) {
      _doTagSearch(_activeTag!);
    } else if (_ctrl.text.trim().isNotEmpty) {
      _doSearch();
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: TextField(
            controller: _ctrl,
            autofocus: widget.initialTag == null && widget.initialQuery == null,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _doSearch(),
            decoration: const InputDecoration(
              hintText: '搜作品名，或输入 #科幻 按标签检索...',
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
            ),
          ),
          actions: [
            if (_ctrl.text.isNotEmpty)
              IconButton(
                icon: const Icon(
                  CupertinoIcons.clear_circled_solid,
                  size: 18,
                  color: OmniTheme.textTertiary,
                ),
                onPressed: () {
                  _ctrl.clear();
                  setState(() {
                    _activeTag = null;
                    _results = const [];
                    _statusHint = null;
                  });
                },
              ),
            IconButton(
              icon: const Icon(CupertinoIcons.search),
              onPressed: _doSearch,
            ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 频道过滤条
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('全频道'),
                    selected: _channel == null,
                    onSelected: (_) {
                      setState(() => _channel = null);
                      _triggerActiveQuery();
                    },
                  ),
                  const SizedBox(width: 8),
                  ...MediaChannel.values.map(
                    (c) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(c.label),
                        selected: _channel == c,
                        onSelected: (_) {
                          setState(() => _channel = c);
                          _triggerActiveQuery();
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // 热门标签快捷检索条
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Row(
                children: _hotTags.map((tag) {
                  final selected = _activeTag == tag;
                  return Padding(
                    padding: const EdgeInsets.only(right: 7),
                    child: GestureDetector(
                      onTap: () {
                        _ctrl.text = '#$tag';
                        _doTagSearch(tag);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? OmniTheme.accent.withValues(alpha: 0.18)
                              : Colors.white.withValues(alpha: 0.045),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: selected
                                ? OmniTheme.accent.withValues(alpha: 0.45)
                                : Colors.white.withValues(alpha: 0.07),
                            width: 0.7,
                          ),
                        ),
                        child: Text(
                          '#$tag',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w500,
                            color: selected
                                ? OmniTheme.accent
                                : OmniTheme.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),

            Expanded(
              child: _loading
                  ? const Center(child: CupertinoActivityIndicator())
                  : _results.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 28),
                            child: Text(
                              _statusHint ?? '输入作品名或点击上方标签，聚合检索并自动去重',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 13,
                                color: OmniTheme.textSecondary,
                              ),
                            ),
                          ),
                        )
                      : ListView.separated(
                          physics: OmniTheme.iosScrollPhysics,
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                          itemCount: _results.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 10),
                          itemBuilder: (_, idx) {
                            final item = _results[idx];
                            final w = item.work;
                            final color = OmniTheme.channelColor(w.channel);
                            final metaParts = <String>[
                              w.channel.label,
                              if (w.year != null) '${w.year}',
                              if (w.publicRating > 0)
                                '★ ${w.publicRating.toStringAsFixed(1)}',
                              if (item.matchedSourceCount > 0)
                                '匹配 ${item.matchedSourceCount} 源',
                            ];

                            return GlassPressable(
                              onTap: () => Navigator.push(
                                context,
                                CupertinoPageRoute<void>(
                                  builder: (_) => WorkDetailPage(
                                    initialWork: w,
                                  ),
                                ),
                              ),
                              child: Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: OmniTheme.surface,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.06),
                                    width: 0.7,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: SizedBox(
                                        width: 62,
                                        height: 88,
                                        child: PosterArtwork(
                                          imageUrl: w.posterUrl ?? '',
                                          title: w.title,
                                          fallbackColors: [
                                            color.withValues(alpha: 0.45),
                                            const Color(0xFF0A0D16),
                                          ],
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            w.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 15.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            metaParts.join(' · '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: color,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          if (w.tags.isNotEmpty) ...[
                                            const SizedBox(height: 6),
                                            Wrap(
                                              spacing: 5,
                                              runSpacing: 4,
                                              children: w.tags.take(4).map((t) {
                                                return Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: Colors.white
                                                        .withValues(
                                                      alpha: 0.05,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      6,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    t,
                                                    style: const TextStyle(
                                                      fontSize: 10.5,
                                                      color: OmniTheme
                                                          .textSecondary,
                                                    ),
                                                  ),
                                                );
                                              }).toList(),
                                            ),
                                          ],
                                          if ((w.summary ?? '').isNotEmpty) ...[
                                            const SizedBox(height: 5),
                                            Text(
                                              w.summary!,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                color: OmniTheme.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const Icon(
                                      CupertinoIcons.chevron_right,
                                      size: 16,
                                      color: OmniTheme.textTertiary,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
