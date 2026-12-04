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
import '../theater/official_theater_page.dart';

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

  // 源匹配线路与选集
  bool _searchingSources = false;
  SourceAdapter? _matchedAdapter;
  Map<String, List<EpisodeRef>> _roads = const {};
  String? _selectedRoad;

  // 无头嗅探中的轻盈玻璃加载提示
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

  Future<void> _matchEnabledSources() async {
    final configs = ref.read(sourcesProvider).valueOrNull ?? const [];
    if (configs.isEmpty) return;
    setState(() => _searchingSources = true);
    try {
      final hits = await SourceRegistry.aggregateSearch(
        configs: configs,
        keyword: _work.title,
        channel: _work.channel,
      );
      if (!mounted) return;
      if (hits.isNotEmpty) {
        final firstHit = hits.first;
        final cfg = configs.firstWhere((c) => c.id == firstHit.sourceId);
        final adapter = SourceRegistry.buildAdapter(cfg);
        if (adapter != null) {
          final detail = await adapter.detail(firstHit);
          if (mounted) {
            setState(() {
              _matchedAdapter = adapter;
              _roads = detail.roads;
              _selectedRoad =
                  detail.roads.isNotEmpty ? detail.roads.keys.first : null;
            });
          }
        }
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _searchingSources = false);
    }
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
                      GlassSurface(
                        borderRadius: 20,
                        padding: const EdgeInsets.all(15),
                        child: Text(
                          _work.summary!,
                          style: const TextStyle(
                            fontSize: 13,
                            height: 1.55,
                            color: OmniTheme.textSecondary,
                          ),
                        ),
                      ),
                    ],

                    // 已启用源匹配选集
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        const Text(
                          '在线播放源 / 选集',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (_searchingSources)
                          const CupertinoActivityIndicator(radius: 8),
                      ],
                    ),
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
