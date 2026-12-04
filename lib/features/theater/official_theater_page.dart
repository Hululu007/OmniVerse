import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/models/progress.dart';
import '../../core/sources/sniffer/webview_env.dart';
import '../../core/sources/source_adapter.dart';
import '../../core/storage/omni_database.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import '../player/native_player_page.dart';

/// 全屏官方影院模式
///
/// 定位：当检测到商业 DRM（Widevine / FairPlay / PlayReady / ChinaDRM）或页面
/// 无法直连媒体流时，无缝退回**官方网页播放器**，由官方页面自行完成授权与解码。
///
/// 边界：
/// - 不拦截广告、不去除平台水印、不规避任何 DRM、不下载受保护内容；
/// - [theaterCss] 只隐藏外围站内导航/页脚，聚焦播放器区域；
/// - 只读轮询 `<video>` 的进度并写回本机数据库，用于跨设备续看。
class OfficialTheaterPage extends StatefulWidget {
  final String workId;
  final String title;
  final Uri pageUrl;
  final String siteKey;
  final String? theaterCss;
  final List<EpisodeRef> episodes;
  final int initialEpisodeIndex;
  final Future<PlayableResource> Function(EpisodeRef ep)? onResolveEpisode;

  const OfficialTheaterPage({
    super.key,
    required this.workId,
    required this.title,
    required this.pageUrl,
    required this.siteKey,
    this.theaterCss,
    this.episodes = const [],
    this.initialEpisodeIndex = 0,
    this.onResolveEpisode,
  });

  @override
  State<OfficialTheaterPage> createState() => _OfficialTheaterPageState();
}

class _OfficialTheaterPageState extends State<OfficialTheaterPage> {
  /// 只读进度探针：仅读取主 `<video>` 的 currentTime / duration，不触碰播放逻辑
  static const String _progressProbeScript = r'''
(function () {
  try {
    var v = document.querySelector('video');
    if (!v) return '{}';
    return JSON.stringify({
      t: Math.floor(Number(v.currentTime) || 0),
      d: Math.floor(Number(v.duration) || 0)
    });
  } catch (e) { return '{}'; }
})();
''';

  late final Future<WebViewEnvironment?> _environment =
      OmniWebViewEnv.getEnvironment();
  InAppWebViewController? _controller;
  Timer? _progressTimer;
  bool _loading = true;
  bool _barCollapsed = false;
  bool _cssInjected = false;
  late int _epIndex;

  @override
  void initState() {
    super.initState();
    _epIndex = _normalizeIndex(widget.initialEpisodeIndex);
    _progressTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _syncProgress(),
    );
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _syncProgress();
    super.dispose();
  }

  int _normalizeIndex(int index) {
    if (widget.episodes.isEmpty) return 0;
    if (index < 0) return 0;
    if (index >= widget.episodes.length) return widget.episodes.length - 1;
    return index;
  }

  String? get _currentEpisodeLabel {
    if (widget.episodes.isEmpty || _epIndex >= widget.episodes.length) {
      return null;
    }
    return widget.episodes[_epIndex].title;
  }

  /// 只读同步官方播放器进度（每 5 秒）
  Future<void> _syncProgress() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      final raw = await controller.evaluateJavascript(
        source: _progressProbeScript,
      );
      final data = _decodeProbe(raw);
      if (data == null) return;
      final position = (data['t'] as num?)?.toInt() ?? 0;
      final duration = (data['d'] as num?)?.toInt() ?? 0;
      if (position <= 3) return;
      await OmniDatabase.instance.upsertProgress(
        MediaProgress(
          workId: widget.workId,
          episodeIndex: _epIndex,
          episodeLabel: _currentEpisodeLabel,
          positionSec: position,
          durationSec: duration,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } catch (_) {
      // 页面尚未挂载 video 或 WebView 已销毁：静默跳过本次同步
    }
  }

  Map<String, dynamic>? _decodeProbe(dynamic raw) {
    dynamic decoded = raw;
    if (decoded is String) {
      final text = decoded.trim();
      if (text.isEmpty || text == '{}') return null;
      try {
        decoded = jsonDecode(text);
      } catch (_) {
        return null;
      }
    }
    if (decoded is Map) {
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    }
    return null;
  }

  Future<void> _injectTheaterCss(InAppWebViewController controller) async {
    final css = widget.theaterCss;
    if (_cssInjected || css == null || css.trim().isEmpty) return;
    _cssInjected = true;
    try {
      await controller.injectCSSCode(source: css);
    } catch (_) {
      // 样式注入失败不影响官方页面本身的正常播放
    }
  }

  Future<void> _reload() async {
    try {
      _cssInjected = false;
      await _controller?.reload();
    } catch (_) {}
  }

  Future<void> _switchEpisode(int index) async {
    final target = _normalizeIndex(index);
    setState(() => _epIndex = target);
    final resolver = widget.onResolveEpisode;
    if (resolver == null || target >= widget.episodes.length) return;

    try {
      final resolved = await resolver(widget.episodes[target]);
      if (!mounted) return;
      if (resolved is NativeStream) {
        await Navigator.push(
          context,
          CupertinoPageRoute<void>(
            builder: (_) => NativePlayerPage(
              workId: widget.workId,
              title: widget.title,
              streamUrl: resolved.url.toString(),
              headers: resolved.headers,
              separateAudio: resolved.separateAudio,
              episodes: widget.episodes,
              initialEpisodeIndex: target,
              onResolveEpisode: resolver,
            ),
          ),
        );
        return;
      }
      if (resolved is TheaterPage) {
        _cssInjected = false;
        await _controller?.loadUrl(
          urlRequest: URLRequest(url: WebUri(resolved.pageUrl.toString())),
        );
      }
    } catch (_) {
      // 换集失败时保持当前官方页面，不做任何强制跳转
    }
  }

  void _openEpisodeSheet() {
    if (widget.episodes.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(14),
        child: GlassSurface(
          borderRadius: 24,
          blurSigma: 30,
          opacity: 0.12,
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '选集播放',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: List.generate(widget.episodes.length, (i) {
                      return ChoiceChip(
                        label: Text(widget.episodes[i].title),
                        selected: i == _epIndex,
                        onSelected: (_) {
                          Navigator.pop(ctx);
                          _switchEpisode(i);
                        },
                      );
                    }),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            Positioned.fill(child: _buildWebViewArea()),
            _buildTopBar(context),
            if (_barCollapsed)
              Positioned(
                top: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8, right: 12),
                    child: GlassIconButton(
                      icon: CupertinoIcons.chevron_down,
                      tooltip: '展开顶栏',
                      size: 36,
                      onTap: () => setState(() => _barCollapsed = false),
                    ),
                  ),
                ),
              ),
            if (_loading)
              const Positioned.fill(
                child: IgnorePointer(
                  child: Center(
                    child: GlassSurface(
                      borderRadius: 18,
                      blurSigma: 26,
                      opacity: 0.10,
                      padding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CupertinoActivityIndicator(radius: 8),
                          SizedBox(width: 10),
                          Text(
                            '正在进入官方播放页…',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: OmniTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildWebViewArea() {
    return FutureBuilder<WebViewEnvironment?>(
      future: _environment,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox.expand();
        }
        return _buildWebView(snapshot.data);
      },
    );
  }

  Widget _buildWebView(WebViewEnvironment? environment) {
    return InAppWebView(
      webViewEnvironment: environment,
      initialUrlRequest: URLRequest(url: WebUri(widget.pageUrl.toString())),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        // 官方播放器需要页面自身的授权流程，这里只关闭“必须手势”限制
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        transparentBackground: true,
        domStorageEnabled: true,
        thirdPartyCookiesEnabled: true,
        // 不启用请求拦截，避免各平台实现差异
        useOnLoadResource: false,
        useShouldInterceptRequest: false,
      ),
      onWebViewCreated: (controller) {
        _controller = controller;
      },
      onLoadStop: (controller, url) async {
        if (mounted && _loading) setState(() => _loading = false);
        await _injectTheaterCss(controller);
      },
      onProgressChanged: (controller, progress) {
        if (progress >= 100 && _loading && mounted) {
          setState(() => _loading = false);
        }
      },
    );
  }

  Widget _buildTopBar(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: AnimatedSlide(
          offset: _barCollapsed ? const Offset(0, -1.2) : Offset.zero,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          child: IgnorePointer(
            ignoring: _barCollapsed,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: GlassSurface(
                borderRadius: 20,
                blurSigma: 26,
                opacity: 0.10,
                borderOpacity: 0.22,
                shadows: const [],
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: CupertinoIcons.back,
                      tooltip: '返回',
                      size: 34,
                      onTap: () => Navigator.maybePop(context),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            _currentEpisodeLabel == null
                                ? '官方影院模式'
                                : '官方影院模式 · $_currentEpisodeLabel',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: OmniTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.episodes.isNotEmpty)
                      GlassIconButton(
                        icon: CupertinoIcons.list_bullet,
                        tooltip: '选集',
                        size: 34,
                        onTap: _openEpisodeSheet,
                      ),
                    const SizedBox(width: 6),
                    GlassIconButton(
                      icon: CupertinoIcons.arrow_clockwise,
                      tooltip: '刷新',
                      size: 34,
                      onTap: _reload,
                    ),
                    const SizedBox(width: 6),
                    GlassIconButton(
                      icon: CupertinoIcons.chevron_up,
                      tooltip: '收起顶栏（纯全屏观看）',
                      size: 34,
                      onTap: () => setState(() => _barCollapsed = true),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
