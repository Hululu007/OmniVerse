import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/metadata/bangumi_client.dart';
import '../../core/metadata/tmdb_client.dart';
import '../../core/models/media_channel.dart';
import '../../core/models/work.dart';
import '../../core/providers/app_providers.dart';
import '../../core/sources/maccms/maccms_adapter.dart';
import '../../core/sources/source_registry.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import '../../core/widgets/poster_artwork.dart';
import '../detail/work_detail_page.dart';
import '../search/search_page.dart';

class _DiscoverItem {
  final Work work;
  final String subtitle;
  final String badge;
  final String episodeLabel;
  final List<Color> palette;

  const _DiscoverItem({
    required this.work,
    required this.subtitle,
    required this.badge,
    required this.episodeLabel,
    required this.palette,
  });
}

/// 万象发现页：沉浸式首页布局（大封面轮播 + 实时 Bangumi 放送表 + 2:3 全幅海报墙）
/// 结合 OLED 纯黑背景与高通透玻璃组件
class DiscoverPage extends ConsumerStatefulWidget {
  const DiscoverPage({super.key});

  @override
  ConsumerState<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends ConsumerState<DiscoverPage> {
  final PageController _bannerController =
      PageController(viewportFraction: 0.92);
  int _bannerIndex = 0;

  // 实时元数据状态（联网自动刷新最新热播，离线或测试环境无缝回退内置精选）
  List<BangumiCalendarDay> _calendarDays = const [];
  int _selectedWeekday = DateTime.now().weekday; // 1..7
  List<_DiscoverItem> _liveHotItems = const [];

  static final List<_DiscoverItem> _builtinCatalog = [
    _DiscoverItem(
      work: const Work(
        id: 'bgm_400602',
        channel: MediaChannel.anime,
        title: '葬送的芙莉莲',
        originalTitle: '葬送のフリーレン',
        posterUrl: 'https://lain.bgm.tv/pic/cover/l/13/c5/400602_ZI8Y9.jpg',
        backdropUrl: 'https://lain.bgm.tv/pic/cover/l/13/c5/400602_ZI8Y9.jpg',
        summary: '勇者一行打倒魔王后的余生旅途。追完动画第 28 集，一键无缝衔接原作漫画与官方轻小说。',
        year: 2023,
        bangumiId: '400602',
        tags: ['奇幻', '冒险', '治愈'],
        publicRating: 9.1,
        updatedAtMs: 1,
      ),
      subtitle: '奇幻 · 冒险 · 治愈',
      badge: '同 IP 联动',
      episodeLabel: '全28集',
      palette: const [Color(0xFF2B3A67), Color(0xFF0E1324), Color(0xFF63D2FF)],
    ),
    _DiscoverItem(
      work: const Work(
        id: 'tmdb_movie_693134',
        channel: MediaChannel.video,
        title: '沙丘 2',
        originalTitle: 'Dune: Part Two',
        posterUrl:
            'https://image.tmdb.org/t/p/w500/1pdfLvkbY9ohJlCjQH2CZjjYVvJ.jpg',
        backdropUrl:
            'https://image.tmdb.org/t/p/w1280/xOMo8BRK7PfcJv9JCnx7s5hj0PX.jpg',
        summary: '保罗·厄崔迪与弗雷曼人同行，在厄拉科斯无垠沙海掀起命运风暴。',
        year: 2024,
        tmdbId: 'movie:693134',
        tags: ['科幻', '史诗'],
        publicRating: 8.3,
        updatedAtMs: 2,
      ),
      subtitle: '科幻 · 史诗 · 4K HDR',
      badge: 'TMDB 热榜',
      episodeLabel: 'HD 正片',
      palette: const [Color(0xFF8C4A1C), Color(0xFF1A0E07), Color(0xFFFFB74D)],
    ),
    _DiscoverItem(
      work: const Work(
        id: 'bgm_467461',
        channel: MediaChannel.anime,
        title: '胆大党',
        originalTitle: 'ダンダダン',
        posterUrl: 'https://lain.bgm.tv/pic/cover/l/04/a4/467461_54l6B.jpg',
        backdropUrl: 'https://lain.bgm.tv/pic/cover/l/04/a4/467461_54l6B.jpg',
        summary: '相信幽灵的辣妹与相信外星人的阿宅，开启脑洞炸裂的超自然高速冒险。',
        year: 2024,
        bangumiId: '467461',
        tags: ['超自然', '动作', '喜剧'],
        publicRating: 8.4,
        updatedAtMs: 3,
      ),
      subtitle: '超自然 · 动作 · 喜剧',
      badge: '新番热播',
      episodeLabel: '更新至12集',
      palette: const [Color(0xFF9B1D54), Color(0xFF180814), Color(0xFFFF5E9C)],
    ),
    _DiscoverItem(
      work: const Work(
        id: 'bgm_117615',
        channel: MediaChannel.comic,
        title: '迷宫饭',
        originalTitle: 'ダンジョン飯',
        posterUrl: 'https://lain.bgm.tv/pic/cover/l/c5/88/117615_b1A9g.jpg',
        backdropUrl: 'https://lain.bgm.tv/pic/cover/l/c5/88/117615_b1A9g.jpg',
        summary: '在地下城里把魔物做成料理！支持日漫右翻、条漫瀑布流与平板双页拼合。',
        year: 2014,
        bangumiId: '117615',
        tags: ['美食', '奇幻'],
        publicRating: 8.8,
        updatedAtMs: 4,
      ),
      subtitle: '美食 · 奇幻 · 冒险',
      badge: '完结神作',
      episodeLabel: '全97话',
      palette: const [Color(0xFF7D5A18), Color(0xFF191206), Color(0xFFFFD166)],
    ),
    _DiscoverItem(
      work: const Work(
        id: 'bgm_101114',
        channel: MediaChannel.novel,
        title: '无职转生',
        originalTitle: '無職転生',
        posterUrl: 'https://lain.bgm.tv/pic/cover/l/33/67/101114_P862s.jpg',
        backdropUrl: 'https://lain.bgm.tv/pic/cover/l/33/67/101114_P862s.jpg',
        summary: '完整保留原版彩插与卷末后记，支持在线多书源一键换源与护眼排版。',
        year: 2014,
        bangumiId: '101114',
        tags: ['异世界', '轻小说'],
        publicRating: 8.6,
        updatedAtMs: 5,
      ),
      subtitle: '异世界 · 成长 · 插图版',
      badge: 'EPUB 图文',
      episodeLabel: '全26卷',
      palette: const [Color(0xFF1B5E4B), Color(0xFF071914), Color(0xFF4ADE80)],
    ),
    _DiscoverItem(
      work: const Work(
        id: 'tmdb_movie_157336',
        channel: MediaChannel.video,
        title: '星际穿越',
        originalTitle: 'Interstellar',
        posterUrl:
            'https://image.tmdb.org/t/p/w500/gEU2QniE6E77NI6lCU6MxlNBvIx.jpg',
        backdropUrl:
            'https://image.tmdb.org/t/p/w1280/xJHokMbljvjADYdit5fK5VQsXEG.jpg',
        summary: '穿越虫洞跨越星海，爱是唯一能够超越时间与空间维度的力量。',
        year: 2014,
        tmdbId: 'movie:157336',
        tags: ['科幻', '悬疑'],
        publicRating: 9.4,
        updatedAtMs: 6,
      ),
      subtitle: '科幻 · 悬疑 · 经典',
      badge: '高分神作',
      episodeLabel: '4K 原盘',
      palette: const [Color(0xFF1F3C66), Color(0xFF070C17), Color(0xFF5AC8FA)],
    ),
    _DiscoverItem(
      work: const Work(
        id: 'bgm_464376',
        channel: MediaChannel.anime,
        title: '败犬女主太多了！',
        originalTitle: '負けヒロインが多すぎる！',
        posterUrl: 'https://lain.bgm.tv/pic/cover/l/1a/9d/464376_52172.jpg',
        backdropUrl: 'https://lain.bgm.tv/pic/cover/l/1a/9d/464376_52172.jpg',
        summary: 'A-1 Pictures 电影级作画质感，支持 Anime4K 实时超分与弹弹Play 弹幕。',
        year: 2024,
        bangumiId: '464376',
        tags: ['校园', '恋爱'],
        publicRating: 8.3,
        updatedAtMs: 7,
      ),
      subtitle: '校园 · 恋爱 · 喜剧',
      badge: '口碑黑马',
      episodeLabel: '全12集',
      palette: const [Color(0xFF1E6091), Color(0xFF081421), Color(0xFF72EFDD)],
    ),
    _DiscoverItem(
      work: const Work(
        id: 'bgm_268545',
        channel: MediaChannel.comic,
        title: '电锯人',
        originalTitle: 'チェンソーマン',
        posterUrl: 'https://lain.bgm.tv/pic/cover/l/75/72/268545_o9g1V.jpg',
        backdropUrl: 'https://lain.bgm.tv/pic/cover/l/75/72/268545_o9g1V.jpg',
        summary: '藤本树最具冲击力的分镜美学，支持高清预加载与 CBZ 离线章节打包。',
        year: 2018,
        bangumiId: '268545',
        tags: ['暗黑', '热血'],
        publicRating: 8.5,
        updatedAtMs: 8,
      ),
      subtitle: '暗黑 · 热血 · 漫改',
      badge: '连载中',
      episodeLabel: '更新至186话',
      palette: const [Color(0xFF8B1E24), Color(0xFF1A0608), Color(0xFFFF6B6B)],
    ),
    _DiscoverItem(
      work: const Work(
        id: 'novel_lotm',
        channel: MediaChannel.novel,
        title: '诡秘之主',
        originalTitle: 'Lord of the Mysteries',
        summary: '蒸汽与机械的浪潮中，谁能触及非凡？支持多书源并发搜书与一键换源。',
        year: 2018,
        tags: ['克苏鲁', '奇幻'],
        publicRating: 9.3,
        updatedAtMs: 9,
      ),
      subtitle: '克苏鲁 · 蒸汽朋克 · 悬疑',
      badge: '网文巅峰',
      episodeLabel: '全1432章',
      palette: const [Color(0xFF3E2A6E), Color(0xFF0E091A), Color(0xFFA78BFA)],
    ),
  ];

  @override
  void initState() {
    super.initState();
    if (!PosterArtwork.disableNetworkImagesForTest) {
      _loadLiveMetadata();
    }
  }

  Future<void> _loadLiveMetadata() async {
    final collected = <_DiscoverItem>[];
    final seenIds = <String>{};

    void appendWorks(List<Work> works, String badge, Color accent) {
      for (final w in works) {
        if (!seenIds.add(w.id)) continue;
        collected.add(
          _DiscoverItem(
            work: w,
            subtitle: w.tags.isNotEmpty
                ? w.tags.take(3).join(' · ')
                : (w.originalTitle ?? w.channel.label),
            badge: badge,
            episodeLabel: w.publicRating > 0
                ? '★ ${w.publicRating.toStringAsFixed(1)}'
                : (w.year != null ? '${w.year}' : '热播'),
            palette: [accent, const Color(0xFF0A0D16), accent],
          ),
        );
      }
    }

    // 1. 并发拉取 Bangumi 当季每日放送 + 近一年高热新番/新漫/轻小说 + TMDB 本周热播
    final token = ref.read(omniSettingsProvider).tmdbReadToken;
    final futures = await Future.wait<dynamic>([
      BangumiClient.fetchCalendar().catchError((_) => const <BangumiCalendarDay>[]),
      BangumiClient.fetchRecentHotWorks(channel: MediaChannel.anime, limit: 16)
          .catchError((_) => const <Work>[]),
      BangumiClient.fetchRecentHotWorks(channel: MediaChannel.comic, limit: 10)
          .catchError((_) => const <Work>[]),
      BangumiClient.fetchRecentHotWorks(channel: MediaChannel.novel, limit: 10)
          .catchError((_) => const <Work>[]),
      if (token.isNotEmpty)
        TmdbClient.fetchHotWorks(readToken: token, limit: 18)
            .catchError((_) => const <Work>[])
      else
        Future.value(const <Work>[]),
    ]);

    final days = futures[0] as List<BangumiCalendarDay>;
    if (mounted && days.isNotEmpty) {
      setState(() => _calendarDays = days);
    }

    appendWorks(futures[4] as List<Work>, '本周热播', const Color(0xFF5AC8FA));
    appendWorks(futures[1] as List<Work>, '当季新番', const Color(0xFFFF6BA9));
    appendWorks(futures[2] as List<Work>, '近期热漫', const Color(0xFFFFCC5C));
    appendWorks(futures[3] as List<Work>, '近期轻小说', const Color(0xFF4ADE80));

    // 2. 若未填 TMDB Token，则从已启用的视频接口源自动拉取最新更新热播剧补充影视区
    if (token.isEmpty) {
      try {
        final configs = ref.read(sourcesProvider).valueOrNull ?? const [];
        final vodConfig = configs
            .where((c) => c.enabled && c.kind == SourceKind.maccms)
            .firstOrNull;
        if (vodConfig != null) {
          final adapter = SourceRegistry.buildAdapter(vodConfig);
          if (adapter is MacCmsAdapter) {
            final latestHits = await adapter
                .fetchLatest(page: 1)
                .timeout(const Duration(seconds: 8));
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            final latestWorks = latestHits
                .take(14)
                .map(
                  (h) => Work(
                    id: 'src_${h.sourceId}_${h.remoteKey}',
                    channel: h.channel,
                    title: h.title,
                    posterUrl: h.posterUrl,
                    year: h.year,
                    tags: h.tags,
                    updatedAtMs: nowMs,
                  ),
                )
                .toList();
            appendWorks(latestWorks, '最新热播', const Color(0xFF5AC8FA));
          }
        }
      } catch (_) {}
    }

    if (mounted && collected.isNotEmpty) {
      setState(() => _liveHotItems = collected);
    }
  }

  @override
  void dispose() {
    _bannerController.dispose();
    super.dispose();
  }

  void _openDetail(_DiscoverItem item) {
    Navigator.push(
      context,
      CupertinoPageRoute<void>(
        builder: (_) => WorkDetailPage(
          initialWork: item.work,
          fallbackPalette: item.palette,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(selectedChannelProvider);
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 600;
    final gridCols = width >= 1200 ? 6 : (width >= 700 ? 4 : 3);

    // 联网拉到实时热播数据时直接主推新片新番；仅离线/测试环境才回退静态样本
    final mergedCatalog =
        _liveHotItems.isNotEmpty ? _liveHotItems : _builtinCatalog;
    final filtered = selected == null
        ? mergedCatalog
        : mergedCatalog.where((e) => e.work.channel == selected).toList();
    final bannerItems = filtered.take(3).toList();

    // 当日 Bangumi 实时放送条目
    final todayDay =
        _calendarDays.where((d) => d.weekdayId == _selectedWeekday).firstOrNull;
    final horizontalItems = todayDay != null && todayDay.items.isNotEmpty
        ? todayDay.items
            .map(
              (w) => _DiscoverItem(
                work: w,
                subtitle: w.originalTitle ?? 'Bangumi 新番',
                badge: todayDay.weekdayCn,
                episodeLabel: w.publicRating > 0
                    ? '★ ${w.publicRating.toStringAsFixed(1)}'
                    : '新番',
                palette: const [
                  Color(0xFF2B3A67),
                  Color(0xFF0E1324),
                  Color(0xFFFF6BA9),
                ],
              ),
            )
            .toList()
        : filtered;

    return GlassBackdrop(
      child: SafeArea(
        bottom: false,
        child: CustomScrollView(
          physics: OmniTheme.iosScrollPhysics,
          slivers: [
            SliverToBoxAdapter(
              child: GlassPageHeader(
                title: '万象发现',
                actions: [
                  GlassIconButton(
                    icon: CupertinoIcons.search,
                    tooltip: '全网聚合搜索',
                    onTap: () => Navigator.push(
                      context,
                      CupertinoPageRoute<void>(
                        builder: (_) => const SearchPage(),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // 高通透背景模糊频道胶囊条
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: OmniTheme.iosScrollPhysics,
                  child: GlassSurface(
                    borderRadius: 24,
                    blurSigma: 26,
                    opacity: 0.055,
                    borderOpacity: 0.18,
                    padding: const EdgeInsets.all(3.5),
                    shadows: const [],
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ChannelPill(
                          label: '全部',
                          active: selected == null,
                          accentColor: OmniTheme.accentCyan,
                          onTap: () => ref
                              .read(selectedChannelProvider.notifier)
                              .state = null,
                        ),
                        ...MediaChannel.values.map(
                          (c) => _ChannelPill(
                            label: c.label,
                            icon: c.icon,
                            active: selected == c,
                            accentColor: OmniTheme.channelColor(c),
                            onTap: () => ref
                                .read(selectedChannelProvider.notifier)
                                .state = c,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // 沉浸式大封面 Hero Banner 轮播
            if (bannerItems.isNotEmpty)
              SliverToBoxAdapter(
                child: Column(
                  children: [
                    SizedBox(
                      height: isWide ? 240 : 196,
                      child: PageView.builder(
                        controller: _bannerController,
                        physics: OmniTheme.iosScrollPhysics,
                        itemCount: bannerItems.length,
                        onPageChanged: (i) => setState(() => _bannerIndex = i),
                        itemBuilder: (context, idx) {
                          final item = bannerItems[idx];
                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: _HeroBannerCard(
                              item: item,
                              onTap: () => _openDetail(item),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(bannerItems.length, (i) {
                        final active = i == (_bannerIndex % bannerItems.length);
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          width: active ? 18 : 6,
                          height: 5,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            color: active
                                ? Colors.white.withValues(alpha: 0.9)
                                : Colors.white.withValues(alpha: 0.25),
                          ),
                        );
                      }),
                    ),
                  ],
                ),
              ),

            // 实时新番放送表 / 追更速递
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
                child: Row(
                  children: [
                    Text(
                      _calendarDays.isNotEmpty ? '每日新番放送表' : '正在热播 · 追更速递',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const Spacer(),
                    if (_calendarDays.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: List.generate(7, (i) {
                          final dayId = i + 1;
                          const names = ['一', '二', '三', '四', '五', '六', '日'];
                          final active = dayId == _selectedWeekday;
                          return GestureDetector(
                            onTap: () =>
                                setState(() => _selectedWeekday = dayId),
                            child: Container(
                              margin: const EdgeInsets.only(left: 4),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: active
                                    ? Colors.white.withValues(alpha: 0.18)
                                    : Colors.transparent,
                              ),
                              child: Text(
                                names[i],
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: active
                                      ? FontWeight.w700
                                      : FontWeight.normal,
                                  color: active
                                      ? OmniTheme.accentCyan
                                      : OmniTheme.textTertiary,
                                ),
                              ),
                            ),
                          );
                        }),
                      )
                    else
                      Text(
                        'Bangumi / TMDB',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Colors.white.withValues(alpha: 0.42),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            SliverToBoxAdapter(
              child: SizedBox(
                height: 196,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: OmniTheme.iosScrollPhysics,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  itemCount: horizontalItems.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 11),
                  itemBuilder: (context, idx) {
                    final item = horizontalItems[idx];
                    return SizedBox(
                      width: 112,
                      child: _PosterGridCard(
                        item: item,
                        compact: true,
                        onTap: () => _openDetail(item),
                      ),
                    );
                  },
                ),
              ),
            ),

            // 经典 2:3 竖版全幅海报墙
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
                child: Row(
                  children: [
                    Text(
                      selected == null ? '全频道精选海报墙' : '${selected.label}精选',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${filtered.length} 部',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.white.withValues(alpha: 0.42),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            SliverPadding(
              padding: EdgeInsets.fromLTRB(18, 0, 18, isWide ? 28 : 114),
              sliver: SliverToBoxAdapter(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 240),
                  switchInCurve: Curves.easeOutCubic,
                  child: GridView.builder(
                    key: ValueKey(selected?.key ?? 'all'),
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: gridCols,
                      mainAxisSpacing: 14,
                      crossAxisSpacing: 11,
                      childAspectRatio: 0.56,
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (context, idx) {
                      final item = filtered[idx];
                      return _PosterGridCard(
                        item: item,
                        onTap: () => _openDetail(item),
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroBannerCard extends StatelessWidget {
  final _DiscoverItem item;
  final VoidCallback onTap;

  const _HeroBannerCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final w = item.work;
    final color = OmniTheme.channelColor(w.channel);
    final ratingStr =
        w.publicRating > 0 ? w.publicRating.toStringAsFixed(1) : 'NEW';
    return GlassPressable(
      onTap: onTap,
      pressedScale: 0.98,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          fit: StackFit.expand,
          children: [
            PosterArtwork(
              imageUrl: w.backdropUrl ?? w.posterUrl ?? '',
              title: w.title,
              subtitle: w.originalTitle,
              fallbackColors: item.palette,
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.12),
                    Colors.black.withValues(alpha: 0.35),
                    Colors.black.withValues(alpha: 0.88),
                  ],
                  stops: const [0.0, 0.52, 1.0],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.18),
                  width: 0.85,
                ),
              ),
            ),
            Positioned(
              left: 14,
              top: 14,
              child: _MiniGlassBadge(
                text: '${w.channel.label} · ${item.badge}',
                dotColor: color,
              ),
            ),
            Positioned(
              right: 14,
              top: 14,
              child: _MiniGlassBadge(
                text: ratingStr,
                icon: CupertinoIcons.star_fill,
                iconColor: OmniTheme.warning,
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 14,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    w.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${item.episodeLabel} · ${item.subtitle}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.white.withValues(alpha: 0.78),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PosterGridCard extends StatelessWidget {
  final _DiscoverItem item;
  final bool compact;
  final VoidCallback onTap;

  const _PosterGridCard({
    required this.item,
    this.compact = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final w = item.work;
    final color = OmniTheme.channelColor(w.channel);
    final ratingStr =
        w.publicRating > 0 ? w.publicRating.toStringAsFixed(1) : 'NEW';
    return GlassPressable(
      onTap: onTap,
      pressedScale: 0.955,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  PosterArtwork(
                    imageUrl: w.posterUrl ?? '',
                    title: w.title,
                    subtitle: compact ? null : w.originalTitle,
                    fallbackColors: item.palette,
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.16),
                        width: 0.75,
                      ),
                    ),
                  ),
                  Positioned(
                    left: 6,
                    top: 6,
                    child: _MiniGlassBadge(
                      text: w.channel.label,
                      dotColor: color,
                      dense: true,
                    ),
                  ),
                  Positioned(
                    right: 6,
                    top: 6,
                    child: _MiniGlassBadge(
                      text: ratingStr,
                      icon: CupertinoIcons.star_fill,
                      iconColor: OmniTheme.warning,
                      dense: true,
                    ),
                  ),
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: _MiniGlassBadge(
                      text: item.episodeLabel,
                      dense: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            w.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: OmniTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 1.5),
          Text(
            item.subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10.5,
              color: OmniTheme.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniGlassBadge extends StatelessWidget {
  final String text;
  final IconData? icon;
  final Color? iconColor;
  final Color? dotColor;
  final bool dense;

  const _MiniGlassBadge({
    required this.text,
    this.icon,
    this.iconColor,
    this.dotColor,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(dense ? 8 : 12),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: dense ? 6 : 9,
            vertical: dense ? 2.5 : 4,
          ),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.36),
            borderRadius: BorderRadius.circular(dense ? 8 : 12),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.20),
              width: 0.65,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (dotColor != null) ...[
                Container(
                  width: dense ? 5 : 6,
                  height: dense ? 5 : 6,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 4),
              ],
              if (icon != null) ...[
                Icon(icon, size: dense ? 9.5 : 11, color: iconColor),
                const SizedBox(width: 3),
              ],
              Text(
                text,
                style: TextStyle(
                  fontSize: dense ? 9.5 : 11,
                  fontWeight: FontWeight.w700,
                  color: Colors.white.withValues(alpha: 0.94),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChannelPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool active;
  final Color accentColor;
  final VoidCallback onTap;

  const _ChannelPill({
    required this.label,
    this.icon,
    required this.active,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GlassPressable(
      onTap: onTap,
      pressedScale: 0.94,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: active
              ? Colors.white.withValues(alpha: 0.16)
              : Colors.transparent,
          border: active
              ? Border.all(
                  color: Colors.white.withValues(alpha: 0.24),
                  width: 0.75,
                )
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 13.5,
                color: active ? accentColor : OmniTheme.textSecondary,
              ),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? OmniTheme.textPrimary : OmniTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
