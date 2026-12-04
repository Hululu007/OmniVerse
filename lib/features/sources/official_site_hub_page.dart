import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/media_channel.dart';
import '../../core/models/work.dart';
import '../../core/providers/app_providers.dart';
import '../../core/sources/official/official_site_registry.dart';
import '../../core/sources/sniffer/webview_env.dart';
import '../../core/storage/omni_database.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import '../../core/widgets/poster_artwork.dart';
import '../theater/official_theater_page.dart';

/// 官方站点本机登录与追剧同步中心
///
/// 体验设计：
/// 1. 内嵌官方站点页面（登录页 / 我的追剧一键切换）；
/// 2. 只读提取当前页的追剧 / 收藏条目，可单项或一键导入追更库；
/// 3. 点击任意条目直接以官方影院模式打开播放。
///
/// 隐私边界：登录 Cookie 仅保存在本机 WebView 持久化存储内，
/// 不写入 SharedPreferences、不进入业务数据库、不上传云同步。
class OfficialSiteHubPage extends ConsumerStatefulWidget {
  final OfficialSiteAdapter adapter;

  const OfficialSiteHubPage({super.key, required this.adapter});

  @override
  ConsumerState<OfficialSiteHubPage> createState() =>
      _OfficialSiteHubPageState();
}

class _OfficialSiteHubPageState extends ConsumerState<OfficialSiteHubPage> {
  late final Future<WebViewEnvironment?> _environment =
      OmniWebViewEnv.getEnvironment();
  InAppWebViewController? _webController;

  bool _showFavoritesPage = false;
  bool _showExtractedList = false;
  bool _loading = true;
  bool _extracting = false;
  bool _importing = false;
  List<OfficialFavorite> _favorites = const [];
  final Set<String> _importedKeys = {};

  String get _siteName => widget.adapter.displayName;

  Uri get _currentUrl => _showFavoritesPage
      ? widget.adapter.favoritesUrl
      : widget.adapter.loginUrl;

  void _switchPage(bool toFavorites) {
    if (_showFavoritesPage == toFavorites) return;
    setState(() {
      _showFavoritesPage = toFavorites;
      if (!toFavorites) _showExtractedList = false;
      _loading = true;
    });
    _webController?.loadUrl(
      urlRequest: URLRequest(url: WebUri(_currentUrl.toString())),
    );
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      await _webController?.reload();
    } catch (_) {}
  }

  /// 只读提取当前页的追剧 / 收藏条目
  Future<void> _extractFavorites() async {
    final controller = _webController;
    if (controller == null || _extracting) return;
    setState(() => _extracting = true);
    try {
      final raw = await controller.evaluateJavascript(
        source: widget.adapter.favoritesExtractScript,
      );
      final parsed = widget.adapter.parseFavorites(raw);
      if (!mounted) return;
      setState(() {
        _favorites = parsed;
        _showExtractedList = true;
      });
      _toast(
        parsed.isEmpty
            ? '当前页面暂无可提取的追剧 / 收藏条目，请先登录并打开「我的追剧」'
            : '已提取 ${parsed.length} 条追剧 / 收藏',
      );
    } catch (_) {
      if (mounted) _toast('提取失败：请确认已在本页完成登录');
    } finally {
      if (mounted) setState(() => _extracting = false);
    }
  }

  /// 写入追更库（works 表）并绑定官方源链接，天然按作品 id 去重
  Future<void> _importFavorite(OfficialFavorite favorite) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final workId = _workIdFor(favorite.pageUrl);
    final work = Work(
      id: workId,
      channel: MediaChannel.video,
      title: favorite.title,
      posterUrl: favorite.posterUrl,
      summary: '来自「$_siteName」官方追剧记录',
      status: WorkStatus.doing,
      updatedAtMs: now,
    );
    await OmniDatabase.instance.upsertWork(work);
    await OmniDatabase.instance.upsertWorkSource(
      WorkSourceBinding(
        id: '${workId}_${widget.adapter.siteKey}',
        workId: workId,
        sourceId: widget.adapter.siteKey,
        remoteKey: favorite.pageUrl.toString(),
        isPreferred: true,
        latestEpisodeLabel: favorite.latestEpisodeLabel,
        updatedAtMs: now,
      ),
    );
    _importedKeys.add(favorite.pageUrl.toString());
    await ref.read(libraryWorksProvider.notifier).refresh();
  }

  Future<void> _importSingle(OfficialFavorite favorite) async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      await _importFavorite(favorite);
      if (mounted) {
        setState(() {});
        _toast('已导入追更库：${favorite.title}');
      }
    } catch (_) {
      if (mounted) _toast('导入失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _importAll() async {
    if (_importing || _favorites.isEmpty) return;
    setState(() => _importing = true);
    var count = 0;
    try {
      for (final favorite in _favorites) {
        if (_importedKeys.contains(favorite.pageUrl.toString())) continue;
        await _importFavorite(favorite);
        count++;
      }
      if (mounted) {
        setState(() {});
        _toast(count == 0 ? '追更库中已包含全部条目' : '已全部导入 $count 条到追更库');
      }
    } catch (_) {
      if (mounted) _toast('批量导入中断，请检查后重试');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _openTheater(OfficialFavorite favorite) async {
    await Navigator.push(
      context,
      CupertinoPageRoute<void>(
        builder: (_) => OfficialTheaterPage(
          workId: _workIdFor(favorite.pageUrl),
          title: favorite.title,
          pageUrl: favorite.pageUrl,
          siteKey: widget.adapter.siteKey,
          theaterCss: widget.adapter.theaterCss,
        ),
      ),
    );
  }

  /// 稳定的作品标识：同一官方页面始终映射到同一追更条目
  String _workIdFor(Uri pageUrl) {
    var hash = 0x811c9dc5;
    for (final code in pageUrl.toString().codeUnits) {
      hash ^= code;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return 'official_${widget.adapter.siteKey}_${hash.toRadixString(16)}';
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              GlassPageHeader(
                title: _siteName,
                subtitle: '本机登录 · 追剧同步 · 官方影院模式',
                actions: [
                  GlassIconButton(
                    icon: CupertinoIcons.back,
                    tooltip: '返回',
                    onTap: () => Navigator.maybePop(context),
                  ),
                ],
              ),
              _buildPrivacyNotice(),
              _buildSwitcher(),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: _showExtractedList
                      ? _buildExtractedList()
                      : _buildWebViewArea(),
                ),
              ),
              _buildActionBar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPrivacyNotice() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
      child: GlassSurface(
        borderRadius: 16,
        tintColor: OmniTheme.accentCyan,
        opacity: 0.08,
        borderOpacity: 0.18,
        shadows: const [],
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: [
            const Icon(
              CupertinoIcons.lock_shield,
              size: 14,
              color: OmniTheme.accentCyan,
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                '登录状态仅存本机，不随云同步上传',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: OmniTheme.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSwitcher() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        children: [
          Expanded(
            child: CupertinoSlidingSegmentedControl<bool>(
              groupValue: _showFavoritesPage,
              backgroundColor: Colors.white.withValues(alpha: 0.06),
              thumbColor: const Color(0xFF1B2030),
              children: const {
                false: Padding(
                  padding: EdgeInsets.symmetric(vertical: 7),
                  child: Text('登录页', style: TextStyle(fontSize: 12.5)),
                ),
                true: Padding(
                  padding: EdgeInsets.symmetric(vertical: 7),
                  child: Text('我的追剧', style: TextStyle(fontSize: 12.5)),
                ),
              },
              onValueChanged: (value) => _switchPage(value ?? false),
            ),
          ),
          const SizedBox(width: 8),
          GlassIconButton(
            icon: CupertinoIcons.arrow_clockwise,
            tooltip: '刷新页面',
            size: 34,
            onTap: _reload,
          ),
        ],
      ),
    );
  }

  Widget _buildWebViewArea() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: ColoredBox(
        color: const Color(0xFF05070C),
        child: Stack(
          children: [
            Positioned.fill(
              child: FutureBuilder<WebViewEnvironment?>(
                future: _environment,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const SizedBox.expand();
                  }
                  return _buildWebView(snapshot.data);
                },
              ),
            ),
            if (_loading)
              const Positioned.fill(
                child: IgnorePointer(
                  child: Center(child: CupertinoActivityIndicator(radius: 10)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildWebView(WebViewEnvironment? environment) {
    return InAppWebView(
      webViewEnvironment: environment,
      initialUrlRequest: URLRequest(url: WebUri(_currentUrl.toString())),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        domStorageEnabled: true,
        thirdPartyCookiesEnabled: true,
        transparentBackground: true,
        useOnLoadResource: false,
        useShouldInterceptRequest: false,
      ),
      onWebViewCreated: (controller) {
        _webController = controller;
      },
      onLoadStop: (controller, url) {
        if (mounted && _loading) setState(() => _loading = false);
      },
      onProgressChanged: (controller, progress) {
        if (progress >= 100 && _loading && mounted) {
          setState(() => _loading = false);
        }
      },
    );
  }

  Widget _buildExtractedList() {
    if (_favorites.isEmpty) {
      return Center(
        child: GlassSurface(
          borderRadius: 18,
          padding: const EdgeInsets.all(18),
          child: const Text(
            '暂无可同步条目：请切到「我的追剧」，登录后再次点击下方「提取当前页追剧/收藏」。',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.5,
              color: OmniTheme.textSecondary,
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '已提取 ${_favorites.length} 条',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: OmniTheme.accentCyan,
                ),
              ),
            ),
            GlassPressable(
              onTap: _importing ? null : _importAll,
              child: GlassSurface(
                borderRadius: 14,
                tintColor: OmniTheme.success,
                opacity: 0.12,
                shadows: const [],
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                child: Text(
                  _importing ? '导入中…' : '一键全部导入',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            GlassIconButton(
              icon: CupertinoIcons.chevron_back,
              tooltip: '返回网页',
              size: 32,
              onTap: () => setState(() => _showExtractedList = false),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: ListView.separated(
            physics: OmniTheme.iosScrollPhysics,
            padding: const EdgeInsets.only(bottom: 16),
            itemCount: _favorites.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final favorite = _favorites[index];
              final imported =
                  _importedKeys.contains(favorite.pageUrl.toString());
              return GlassPressable(
                onTap: () => _openTheater(favorite),
                child: GlassSurface(
                  borderRadius: 16,
                  opacity: 0.07,
                  shadows: const [],
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: 44,
                          height: 60,
                          child: PosterArtwork(
                            imageUrl: favorite.posterUrl ?? '',
                            title: favorite.title,
                            fallbackColors: const [
                              Color(0xFF2B3A67),
                              Color(0xFF0E1324),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              favorite.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if ((favorite.latestEpisodeLabel ?? '').isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 3),
                                child: Text(
                                  favorite.latestEpisodeLabel!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: OmniTheme.textSecondary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      GlassPressable(
                        onTap: imported || _importing
                            ? null
                            : () => _importSingle(favorite),
                        child: GlassSurface(
                          borderRadius: 12,
                          tintColor: imported
                              ? OmniTheme.success
                              : OmniTheme.accentCyan,
                          opacity: 0.10,
                          shadows: const [],
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          child: Text(
                            imported ? '已导入' : '导入',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: imported
                                  ? OmniTheme.success
                                  : OmniTheme.accentCyan,
                            ),
                          ),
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
    );
  }

  Widget _buildActionBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: GlassSurface(
        borderRadius: 20,
        blurSigma: 26,
        opacity: 0.10,
        shadows: const [],
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            Expanded(
              child: GlassPressable(
                onTap: _extracting ? null : _extractFavorites,
                child: GlassSurface(
                  borderRadius: 14,
                  tintColor: OmniTheme.accent,
                  opacity: 0.14,
                  shadows: const [],
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (_extracting)
                        const CupertinoActivityIndicator(radius: 8)
                      else
                        const Icon(
                          CupertinoIcons.arrow_down_doc,
                          size: 15,
                          color: OmniTheme.textPrimary,
                        ),
                      const SizedBox(width: 7),
                      Text(
                        _extracting ? '正在提取…' : '提取当前页追剧/收藏',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            GlassIconButton(
              icon: _showExtractedList
                  ? CupertinoIcons.square_grid_2x2
                  : CupertinoIcons.list_bullet,
              tooltip: _showExtractedList ? '返回官方网页' : '查看已提取列表',
              size: 38,
              onTap: () => setState(
                () => _showExtractedList = !_showExtractedList,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
