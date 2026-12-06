import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/metadata/bangumi_client.dart';
import '../../core/models/media_channel.dart';
import '../../core/models/work.dart';
import '../../core/providers/app_providers.dart';
import '../../core/sources/sniffer/headless_sniffer.dart';
import '../../core/sources/source_adapter.dart';
import '../../core/sources/source_registry.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import '../../core/widgets/poster_artwork.dart';
import '../comic/comic_reader_page.dart';
import '../novel/novel_reader_page.dart';
import '../player/native_player_page.dart';
import '../search/search_page.dart';
import '../theater/official_theater_page.dart';

class _MatchedSourceOption {
  final SourceAdapter adapter;
  final Map<String, List<EpisodeRef>> roads;

  const _MatchedSourceOption({
    required this.adapter,
    required this.roads,
  });
}

/// 完整作品详情页：
/// - 沉浸式大封面 + 追更状态持久化到 SQLite
/// - 同 IP 跨媒介关联宇宙（Bangumi /relations 一键互跳动画/漫画/轻小说）
/// - 自动匹配已启用源线路与选集，一键原生播放或直链试播
class WorkDetailPage extends ConsumerStatefulWidget {
  final Work initialWork;
  final List<Color> fallbackPalette;

  const WorkDetailPage({
    super.key,
    required this.initialWork,
    this.fallbackPalette = const [
      Color(0xFF2B3A67),
      Color(0xFF0E1324),
      Color(0xFF5CE1E6),
    ],
  });

  @override
  ConsumerState<WorkDetailPage> createState() => _WorkDetailPageState();
}

class _WorkDetailPageState extends ConsumerState<WorkDetailPage> {
  late Work _work;
  List<BangumiRelation> _relations = const [];
  bool _loadingRelations = false;

  // 源匹配线路与选集（支持并发多源聚合与自由切换）
  bool _searchingSources = false;
  final List<_MatchedSourceOption> _matchedSources = [];
  int _selectedSourceIdx = 0;
  SourceAdapter? _matchedAdapter;
  Map<String, List<EpisodeRef>> _roads = const {};
  String? _selectedRoad;

  // 无头嗅探中的轻盈加载提示
  bool _sniffing = false;

  @override
  void initState() {
    super.initState();
    _work = widget.initialWork;
    _hydrateMetadataAndRelations();
    _matchEnabledSources();
  }

  Future<void> _hydrateMetadataAndRelations() async {
    final bgmId = _work.bangumiId;
    if (bgmId == null || bgmId.isEmpty) return;
    setState(() => _loadingRelations = true);
    try {
      final results = await Future.wait([
        BangumiClient.fetchSubjectDetail(bgmId),
        BangumiClient.fetchRelations(bgmId),
      ]);
      if (!mounted) return;
      final detail = results[0] as Work?;
      final rels = results[1] as List<BangumiRelation>;
      setState(() {
        if (detail != null) {
          _work = _work.copyWith(
            summary: (detail.summary ?? '').isNotEmpty
                ? detail.summary
                : _work.summary,
            tags: detail.tags.isNotEmpty ? detail.tags : _work.tags,
            publicRating: detail.publicRating > 0
                ? detail.publicRating
                : _work.publicRating,
            year: detail.year ?? _work.year,
          );
        }
        _relations = rels;
        _loadingRelations = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingRelations = false);
    }
  }

  void _selectMatchedSource(int index) {
    if (index < 0 || index >= _matchedSources.length) return;
    final opt = _matchedSources[index];
    setState(() {
      _selectedSourceIdx = index;
      _matchedAdapter = opt.adapter;
      _roads = opt.roads;
      _selectedRoad = opt.roads.isNotEmpty ? opt.roads.keys.first : null;
    });
  }

  Future<void> _matchEnabledSources() async {
    final configs = ref.read(sourcesProvider).valueOrNull ?? const [];
    if (configs.isEmpty) return;
    setState(() {
      _searchingSources = true;
      _matchedSources.clear();
      _selectedSourceIdx = 0;
    });
    try {
      final enabled = configs
          .where((c) => c.enabled && c.channels.contains(_work.channel))
          .toList();
      await Future.wait(
        enabled.map((cfg) async {
          final adapter = SourceRegistry.buildAdapter(cfg);
          if (adapter == null) return;
          try {
            final hits = await adapter
                .search(_work.title)
                .timeout(const Duration(seconds: 8));
            if (hits.isEmpty || !mounted) return;
            final detail = await adapter
                .detail(hits.first)
                .timeout(const Duration(seconds: 8));
            if (detail.roads.isEmpty || !mounted) return;
            setState(() {
              _matchedSources.add(
                _MatchedSourceOption(adapter: adapter, roads: detail.roads),
              );
              if (_matchedSources.length == 1) {
                _selectedSourceIdx = 0;
                _matchedAdapter = adapter;
                _roads = detail.roads;
                _selectedRoad = detail.roads.keys.first;
              }
            });
          } catch (_) {}
        }),
      );
    } catch (_) {
    } finally {
      if (mounted) setState(() => _searchingSources = false);
    }
  }

  Future<void> _openStartWatchSheet() async {
    if (_matchedSources.isEmpty && !_searchingSources) {
      await _matchEnabledSources();
    }
    if (!mounted) return;
    var sheetSourceIdx = _selectedSourceIdx.clamp(
      0,
      _matchedSources.isEmpty ? 0 : _matchedSources.length - 1,
    );
    var sheetRoad = _selectedRoad;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final hasSources = _matchedSources.isNotEmpty;
          if (hasSources && sheetSourceIdx >= _matchedSources.length) {
            sheetSourceIdx = 0;
          }
          final activeOption =
              hasSources ? _matchedSources[sheetSourceIdx] : null;
          final roads = activeOption?.roads ?? const <String, List<EpisodeRef>>{};
          if (roads.isNotEmpty &&
              (sheetRoad == null || !roads.containsKey(sheetRoad))) {
            sheetRoad = roads.keys.first;
          }
          final episodes =
              sheetRoad != null ? (roads[sheetRoad] ?? const <EpisodeRef>[]) : const <EpisodeRef>[];

          return SafeArea(
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
              ),
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xF20D1016),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.09),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text(
                        '选择源与线路',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (_searchingSources)
                        const CupertinoActivityIndicator(radius: 8),
                      const Spacer(),
                      TextButton(
                        onPressed: _searchingSources
                            ? null
                            : () async {
                                await _matchEnabledSources();
                                if (ctx.mounted) setSheetState(() {});
                              },
                        child: const Text('重新搜索'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (!hasSources)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        _searchingSources
                            ? '正在并发搜索全部已启用源…'
                            : '暂未匹配到可用在线源，请先在「源中心」导入或启用规则源。',
                        style: const TextStyle(
                          fontSize: 13,
                          color: OmniTheme.textSecondary,
                        ),
                      ),
                    )
                  else ...[
                    // 多源切换条
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: List.generate(_matchedSources.length, (i) {
                          final opt = _matchedSources[i];
                          final active = i == sheetSourceIdx;
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(
                                '${opt.adapter.name} (${opt.roads.length})',
                              ),
                              selected: active,
                              onSelected: (_) {
                                setSheetState(() {
                                  sheetSourceIdx = i;
                                  sheetRoad = opt.roads.isNotEmpty
                                      ? opt.roads.keys.first
                                      : null;
                                });
                                _selectMatchedSource(i);
                              },
                            ),
                          );
                        }),
                      ),
                    ),
                    if (roads.length > 1) ...[
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: roads.keys.map((r) {
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(r),
                                selected: r == sheetRoad,
                                onSelected: (_) {
                                  setSheetState(() => sheetRoad = r);
                                  setState(() => _selectedRoad = r);
                                },
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: List.generate(episodes.length, (idx) {
                            return ActionChip(
                              label: Text(episodes[idx].title),
                              onPressed: () {
                                _selectMatchedSource(sheetSourceIdx);
                                setState(() => _selectedRoad = sheetRoad);
                                Navigator.pop(ctx);
                                _playEpisode(episodes, idx);
                              },
                            );
                          }),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _playEpisode(List<EpisodeRef> list, int index) async {
    final adapter = _matchedAdapter;
    if (adapter == null || index < 0 || index >= list.length) return;
    final ep = list[index];

    PlayableResource resource;
    try {
      resource = await adapter.resolve(ep);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('该线路暂时无法解析，请换一条线路重试')),
        );
      }
      return;
    }
    if (!mounted) return;
    await _dispatchPlayable(resource, adapter, list, index);
  }

  /// 依据解析结果选择消费者：原生播放器 / 无头嗅探 / 官方影院 / 漫画 / 小说
  Future<void> _dispatchPlayable(
    PlayableResource resource,
    SourceAdapter adapter,
    List<EpisodeRef> list,
    int index,
  ) async {
    if (resource is ComicPages) {
      await _openComicReader(resource, adapter, list, index);
      return;
    }

    if (resource is LocalComicArchive) {
      await Navigator.push(
        context,
        CupertinoPageRoute<void>(
          builder: (_) => ComicReaderPage(
            title: _work.title,
            workId: _work.id,
            archivePath: resource.path,
          ),
        ),
      );
      return;
    }

    if (resource is NovelChapter) {
      await _openNovelReader(resource, adapter, list, index);
      return;
    }

    if (resource is NativeStream) {
      await _openNativePlayer(resource, list, index);
      return;
    }

    if (resource is TheaterPage) {
      // 官方站点源：直接进入官方影院模式，由官方页面完成授权与解码
      if (adapter.kind == SourceKind.official) {
        await _openTheater(resource, list, index);
        return;
      }

      // 网页解析规则：先无头嗅探，明文流交原生播放器，DRM 交官方影院
      final outcome = await _sniffPage(resource);
      if (!mounted) return;
      final sniffed = outcome?.resource;
      if (sniffed is NativeStream) {
        await _openNativePlayer(sniffed, list, index);
        return;
      }
      final theater = sniffed is TheaterPage ? sniffed : resource;
      await _openTheater(theater, list, index);
      return;
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('该线路需要专用阅读器打开，请在对应频道页进入')),
    );
  }

  Future<void> _openNativePlayer(
    NativeStream stream,
    List<EpisodeRef> list,
    int index,
  ) async {
    final adapter = _matchedAdapter;
    final srcLabel = adapter == null
        ? null
        : (_selectedRoad == null
            ? adapter.name
            : '${adapter.name} · $_selectedRoad');
    await Navigator.push(
      context,
      CupertinoPageRoute<void>(
        builder: (_) => NativePlayerPage(
          workId: _work.id,
          title: _work.title,
          streamUrl: stream.url.toString(),
          headers: stream.headers,
          separateAudio: stream.separateAudio,
          episodes: list,
          initialEpisodeIndex: index,
          onResolveEpisode: adapter?.resolve,
          sourceName: srcLabel,
          channel: _work.channel,
        ),
      ),
    );
  }

  Future<void> _openTheater(
    TheaterPage page,
    List<EpisodeRef> list,
    int index,
  ) async {
    final adapter = _matchedAdapter;
    await Navigator.push(
      context,
      CupertinoPageRoute<void>(
        builder: (_) => OfficialTheaterPage(
          workId: _work.id,
          title: _work.title,
          pageUrl: page.pageUrl,
          siteKey: page.siteKey,
          theaterCss: page.theaterCss,
          episodes: list,
          initialEpisodeIndex: index,
          onResolveEpisode: adapter?.resolve,
        ),
      ),
    );
  }

  Future<void> _openComicReader(
    ComicPages pages,
    SourceAdapter adapter,
    List<EpisodeRef> list,
    int index,
  ) async {
    await Navigator.push(
      context,
      CupertinoPageRoute<void>(
        builder: (_) => ComicReaderPage(
          title: _work.title,
          workId: _work.id,
          sourceId: adapter.id,
          episodes: list,
          initialEpisodeIndex: index,
          onResolveEpisode: adapter.resolve,
          initialPages: pages.images,
          initialHeaders: pages.headers,
        ),
      ),
    );
  }

  Future<void> _openNovelReader(
    NovelChapter chapter,
    SourceAdapter adapter,
    List<EpisodeRef> list,
    int index,
  ) async {
    await Navigator.push(
      context,
      CupertinoPageRoute<void>(
        builder: (_) => NovelReaderPage(
          title: _work.title,
          workId: _work.id,
          sourceId: adapter.id,
          episodes: list,
          initialEpisodeIndex: index,
          onResolveEpisode: adapter.resolve,
          initialChapter: chapter,
        ),
      ),
    );
  }

  /// 显示轻盈玻璃加载提示并执行无头嗅探
  Future<SnifferOutcome?> _sniffPage(TheaterPage page) async {
    setState(() => _sniffing = true);
    SnifferOutcome? outcome;
    try {
      outcome = await HeadlessSniffer.sniff(
        pageUrl: page.pageUrl,
        siteKey: page.siteKey,
        theaterCss: page.theaterCss,
      );
    } catch (_) {
      outcome = null;
    } finally {
      if (mounted) setState(() => _sniffing = false);
    }
    return outcome;
  }

  Future<void> _showDirectUrlPlayDialog() async {
    final ctrl = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('直链播放测试（m3u8 / mp4）'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            hintText: '粘贴任意 .m3u8 或 .mp4 播放地址',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('立即播放'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (url != null && url.isNotEmpty && mounted) {
      await Navigator.push(
        context,
        CupertinoPageRoute<void>(
          builder: (_) => NativePlayerPage(
            workId: _work.id,
            title: _work.title,
            streamUrl: url,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final libraryWorks = ref.watch(libraryWorksProvider).valueOrNull ?? const [];
    final savedWork = libraryWorks.where((w) => w.id == _work.id).firstOrNull;
    final inLibrary = savedWork != null;
    final currentStatus = savedWork?.status ?? _work.status;
    final color = OmniTheme.channelColor(_work.channel);

    return GlassBackdrop(
      child: Stack(
        children: [
          Scaffold(
            backgroundColor: Colors.transparent,
            floatingActionButton: FloatingActionButton.extended(
              onPressed: _openStartWatchSheet,
              backgroundColor: OmniTheme.accent,
              foregroundColor: Colors.black,
              elevation: 4,
              icon: Icon(
                _work.channel == MediaChannel.comic ||
                        _work.channel == MediaChannel.novel
                    ? CupertinoIcons.book_fill
                    : CupertinoIcons.play_fill,
                size: 18,
              ),
              label: Text(
                _work.channel == MediaChannel.comic ||
                        _work.channel == MediaChannel.novel
                    ? '开始阅读'
                    : '开始观看',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            body: CustomScrollView(
          physics: OmniTheme.iosScrollPhysics,
          slivers: [
            // 沉浸式全幅海报头图
            SliverAppBar(
              expandedHeight: 280,
              pinned: true,
              backgroundColor: Colors.black.withValues(alpha: 0.72),
              flexibleSpace: FlexibleSpaceBar(
                background: Stack(
                  fit: StackFit.expand,
                  children: [
                    PosterArtwork(
                      imageUrl: _work.backdropUrl ?? _work.posterUrl ?? '',
                      title: _work.title,
                      fallbackColors: widget.fallbackPalette,
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.25),
                            Colors.black.withValues(alpha: 0.65),
                            Colors.black,
                          ],
                          stops: const [0.0, 0.65, 1.0],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 18,
                      right: 18,
                      bottom: 16,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: SizedBox(
                              width: 88,
                              height: 126,
                              child: PosterArtwork(
                                imageUrl: _work.posterUrl ?? '',
                                title: _work.title,
                                fallbackColors: widget.fallbackPalette,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: color.withValues(alpha: 0.24),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '${_work.channel.label}${_work.year != null ? ' · ${_work.year}' : ''}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: color,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  _work.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                if (_work.publicRating > 0) ...[
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      const Icon(
                                        CupertinoIcons.star_fill,
                                        size: 13,
                                        color: OmniTheme.warning,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        _work.publicRating.toStringAsFixed(1),
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 36),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 追更操作 + 直链试播
                    Row(
                      children: [
                        Expanded(
                          child: GlassPressable(
                            onTap: () async {
                              if (inLibrary) {
                                await ref
                                    .read(libraryWorksProvider.notifier)
                                    .remove(_work.id);
                              } else {
                                await ref
                                    .read(libraryWorksProvider.notifier)
                                    .upsert(
                                      _work.copyWith(
                                        status: WorkStatus.doing,
                                        updatedAtMs: DateTime.now()
                                            .millisecondsSinceEpoch,
                                      ),
                                    );
                              }
                            },
                            child: GlassSurface(
                              borderRadius: 16,
                              tintColor: inLibrary ? OmniTheme.success : color,
                              opacity: 0.16,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    inLibrary
                                        ? CupertinoIcons.bookmark_fill
                                        : CupertinoIcons.bookmark,
                                    size: 16,
                                    color: inLibrary
                                        ? OmniTheme.success
                                        : Colors.white,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    inLibrary
                                        ? '已在追更库 (${currentStatus.label})'
                                        : '加入追更库',
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        GlassPressable(
                          onTap: _showDirectUrlPlayDialog,
                          child: GlassSurface(
                            borderRadius: 16,
                            opacity: 0.08,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: const Row(
                              children: [
                                Icon(
                                  CupertinoIcons.play_fill,
                                  size: 15,
                                  color: OmniTheme.accentCyan,
                                ),
                                SizedBox(width: 5),
                                Text(
                                  '直链播放',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),

                    // 简介
                    if ((_work.summary ?? '').isNotEmpty) ...[
                      const SizedBox(height: 18),
                      const Text(
                        '简介',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _work.summary!,
                        style: const TextStyle(
                          fontSize: 13.5,
                          height: 1.65,
                          color: OmniTheme.textSecondary,
                        ),
                      ),
                    ],

                    // 可点击题材标签流（点击直达标签搜索）
                    if (_work.tags
                        .where((t) =>
                            t.trim().isNotEmpty &&
                            t != '自定义源' &&
                            t != _work.channel.label)
                        .isNotEmpty) ...[
                      const SizedBox(height: 18),
                      const Text(
                        '标签',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _work.tags
                            .where((t) =>
                                t.trim().isNotEmpty &&
                                t != '自定义源' &&
                                t != _work.channel.label)
                            .take(12)
                            .map(
                              (tag) => ActionChip(
                                label: Text(
                                  tag,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                onPressed: () => Navigator.push(
                                  context,
                                  CupertinoPageRoute<void>(
                                    builder: (_) => SearchPage(
                                      initialTag: tag,
                                      initialChannel: _work.channel,
                                    ),
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ],

                    // 已启用源匹配选集（支持多源切换）
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        const Text(
                          '在线播放源 / 选集',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (_searchingSources)
                          const CupertinoActivityIndicator(radius: 8),
                        const Spacer(),
                        if (_matchedSources.isNotEmpty)
                          Text(
                            '已匹配 ${_matchedSources.length} 个源',
                            style: const TextStyle(
                              fontSize: 12,
                              color: OmniTheme.textSecondary,
                            ),
                          ),
                      ],
                    ),
                    if (_matchedSources.length > 1) ...[
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: List.generate(_matchedSources.length, (i) {
                            final opt = _matchedSources[i];
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(opt.adapter.name),
                                selected: i == _selectedSourceIdx,
                                onSelected: (_) => _selectMatchedSource(i),
                              ),
                            );
                          }),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    if (_roads.isEmpty)
                      GlassSurface(
                        borderRadius: 18,
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          _searchingSources
                              ? '正在向已启用的视频接口源与网页解析规则并发匹配线路…'
                              : '尚未匹配到在线源：你可以在「源中心」添加视频接口源或网页解析规则，或点上方「直链播放」测试原生播放器。',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: OmniTheme.textSecondary,
                          ),
                        ),
                      )
                    else ...[
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: _roads.keys
                              .map(
                                (r) => Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    label: Text(r),
                                    selected: r == _selectedRoad,
                                    onSelected: (_) =>
                                        setState(() => _selectedRoad = r),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: List.generate(
                          (_roads[_selectedRoad] ?? const []).length,
                          (idx) {
                            final eps = _roads[_selectedRoad]!;
                            return GlassPressable(
                              onTap: () => _playEpisode(eps, idx),
                              child: GlassSurface(
                                borderRadius: 12,
                                opacity: 0.08,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                shadows: const [],
                                child: Text(
                                  eps[idx].title,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],

                    // 同 IP 跨媒介关联宇宙（Bangumi /relations 真实数据）
                    if (_loadingRelations || _relations.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      Row(
                        children: [
                          const Text(
                            '同 IP 跨媒介宇宙',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (_loadingRelations)
                            const CupertinoActivityIndicator(radius: 8),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (_relations.isNotEmpty)
                        SizedBox(
                          height: 186,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            physics: OmniTheme.iosScrollPhysics,
                            itemCount: _relations.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(width: 10),
                            itemBuilder: (_, idx) {
                              final rel = _relations[idx];
                              final rc =
                                  OmniTheme.channelColor(rel.work.channel);
                              return SizedBox(
                                width: 108,
                                child: GlassPressable(
                                  onTap: () => Navigator.push(
                                    context,
                                    CupertinoPageRoute<void>(
                                      builder: (_) => WorkDetailPage(
                                        initialWork: rel.work,
                                      ),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              PosterArtwork(
                                                imageUrl:
                                                    rel.work.posterUrl ?? '',
                                                title: rel.work.title,
                                                fallbackColors: [
                                                  rc.withValues(alpha: 0.6),
                                                  const Color(0xFF0A0D16),
                                                ],
                                              ),
                                              Positioned(
                                                left: 6,
                                                top: 6,
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: Colors.black
                                                        .withValues(alpha: 0.65),
                                                    borderRadius:
                                                        BorderRadius.circular(7),
                                                  ),
                                                  child: Text(
                                                    '${rel.work.channel.label}·${rel.relation}',
                                                    style: TextStyle(
                                                      fontSize: 9.5,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: rc,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      Text(
                                        rel.work.title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
        if (_sniffing) const _SniffingOverlay(),
      ],
    ),
  );
  }
}

/// 无头嗅探时的轻盈玻璃加载提示（仅提示，不改变任何页面逻辑）
class _SniffingOverlay extends StatelessWidget {
  const _SniffingOverlay();

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.55),
        child: Center(
          child: GlassSurface(
            borderRadius: 20,
            blurSigma: 28,
            opacity: 0.10,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: const [
                CupertinoActivityIndicator(radius: 10),
                SizedBox(height: 12),
                Text(
                  '正在嗅探可直连媒体流…',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  '若检测到受保护内容，将自动切换到官方影院模式',
                  style: TextStyle(
                    fontSize: 11,
                    color: OmniTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
