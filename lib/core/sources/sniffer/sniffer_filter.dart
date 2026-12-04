import '../source_adapter.dart';
import 'drm_detector.dart';

/// 流媒体 URL 过滤与播放路由判定（纯 Dart 实现，可离线单测）
///
/// 边界约定：本类只做“是不是视频流 / 该交给谁播放”的技术判定，
/// 不做任何解密、去广告、去水印或规避 DRM 的行为。
class SnifferFilter {
  SnifferFilter._();

  /// 可直接交给原生播放器（libmpv）播放的流地址后缀
  static const Set<String> mediaExtensions = {
    '.m3u8',
    '.mpd',
    '.mp4',
    '.flv',
    '.m4s',
    '.webm',
  };

  /// 清单类后缀（需要拉取清单文本做 DRM 判定）
  static const Set<String> manifestExtensions = {'.m3u8', '.mpd'};

  /// 碎片化分片后缀（命中时仅作为低优先级候选）
  static const Set<String> segmentExtensions = {'.m4s'};

  /// 非视频资源的后缀黑名单
  static const List<String> _blockedSuffixes = [
    '.js',
    '.mjs',
    '.css',
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.webp',
    '.svg',
    '.ico',
    '.woff',
    '.woff2',
    '.ttf',
    '.otf',
    '.eot',
    '.map',
    '.json',
    '.html',
    '.htm',
  ];

  /// 统计 / 广告 / 埋点域名与路径片段黑名单
  static const List<String> _blockedFragments = [
    'analytics',
    'doubleclick',
    'googlesyndication',
    'google-analytics',
    'googletagmanager',
    'hm.baidu.com',
    'cnzz',
    'umeng',
    'adservice',
    'scorecardresearch',
    'sentry.io',
    '/collect?',
    '/beacon',
  ];

  /// 判定一个 URL 是否值得作为视频流候选
  ///
  /// - 放行：`.m3u8` / `.mpd` / `.mp4` / `.flv` / `.m4s` / `.webm`（允许携带查询参数）
  /// - 拦截：脚本、样式、图片、字体、统计与广告域名等干扰项
  static bool isCandidateMediaUrl(String url) {
    final raw = url.trim();
    if (raw.isEmpty) return false;

    final lower = raw.toLowerCase();
    // 只接受网络地址（忽略 blob: / data: / javascript: 等伪协议）
    if (!lower.startsWith('http://') &&
        !lower.startsWith('https://') &&
        !lower.startsWith('//')) {
      return false;
    }

    if (_containsBlockedFragment(lower)) return false;

    Uri? parsed;
    try {
      parsed = Uri.parse(lower.startsWith('//') ? 'https:$lower' : lower);
    } catch (_) {
      parsed = null;
    }

    final host = parsed?.host ?? '';
    if (host.isNotEmpty && _containsBlockedFragment(host)) return false;

    // 去掉查询串与锚点后再比对后缀，兼容 .m3u8?token=xxx 形式
    var path = parsed?.path.toLowerCase() ?? '';
    if (path.isEmpty) {
      path = lower.split('?').first.split('#').first;
    }
    if (path.isEmpty) return false;

    for (final suffix in _blockedSuffixes) {
      if (path.endsWith(suffix)) return false;
    }
    // 统计脚本常见路径片段（如 /js/monitor.js 被上面已拦截，这里兜底）
    if (path.contains('/analytics/') || path.contains('/advert/')) return false;

    return mediaExtensions.any(path.endsWith);
  }

  /// 是否属于需要拉取清单文本判定的流（HLS / DASH）
  static bool isManifestUrl(String url) {
    final path = _pathOf(url);
    return manifestExtensions.any(path.endsWith);
  }

  /// 是否分片地址
  static bool isSegmentUrl(String url) {
    final path = _pathOf(url);
    return segmentExtensions.any(path.endsWith);
  }

  /// 从候选列表中挑选最值得先尝试的地址：
  /// 清单（.m3u8/.mpd）> 完整文件（.mp4/.flv/.webm）> 分片（.m4s）
  static Uri? pickBestCandidate(Iterable<String> urls) {
    final candidates =
        urls.where(isCandidateMediaUrl).map((e) => e.trim()).toSet().toList();
    if (candidates.isEmpty) return null;

    int rank(String url) {
      final path = _pathOf(url);
      if (path.endsWith('.m3u8')) return 0;
      if (path.endsWith('.mpd')) return 1;
      if (path.endsWith('.mp4')) return 2;
      if (path.endsWith('.flv')) return 3;
      if (path.endsWith('.webm')) return 4;
      return 5;
    }

    candidates.sort((a, b) {
      final byRank = rank(a).compareTo(rank(b));
      if (byRank != 0) return byRank;
      return a.length.compareTo(b.length);
    });
    return Uri.tryParse(candidates.first);
  }

  /// 结合 DRM 检测结果给出最终可播放资源
  ///
  /// 优先级：
  /// 1. 页面触发过 EME → 商业 DRM → [TheaterPage]
  /// 2. 抓到清单 → 拉取到的清单文本做判定，明文/标准 AES-128 → [NativeStream]
  /// 3. 抓到完整视频文件（无清单）→ [NativeStream]
  /// 4. 未抓到任何流，或清单缺失/超时 → 安全降级 [TheaterPage]
  static PlayableResource decidePlaybackRoute({
    required Uri pageUrl,
    required String siteKey,
    Uri? mediaUrl,
    String? manifestBody,
    String? emeKeySystem,
    Map<String, String> headers = const {},
    String? theaterCss,
  }) {
    final theater = TheaterPage(
      pageUrl: pageUrl,
      siteKey: siteKey,
      theaterCss: theaterCss,
    );

    // 1. EME 信号：页面已请求浏览器受保护媒体扩展，一律走官方影院模式
    if (emeKeySystem != null && emeKeySystem.trim().isNotEmpty) {
      return theater;
    }

    // 2. 没有抓到任何候选流：安全降级
    if (mediaUrl == null || mediaUrl.toString().trim().isEmpty) {
      return theater;
    }

    final target = mediaUrl.toString();
    final path = _pathOf(target);
    final isManifest = manifestExtensions.any(path.endsWith);

    if (isManifest) {
      // 清单文本缺失（拉取超时 / 失败）时无法确认是否受保护，安全降级
      final body = manifestBody?.trim() ?? '';
      if (body.isEmpty) return theater;

      final verdict = path.endsWith('.mpd')
          ? DrmDetector.inspectDashManifest(body)
          : DrmDetector.inspectHlsManifest(body);
      if (verdict.isDrm) return theater;

      return NativeStream(
        url: mediaUrl,
        headers: headers,
        subtitles: _extractSubtitleUris(body, mediaUrl),
      );
    }

    // 3. 非清单类直接媒体文件（.mp4 / .flv / .m4s / .webm）
    return NativeStream(url: mediaUrl, headers: headers);
  }

  /// 提取清单内嵌字幕（HLS EXT-X-MEDIA:TYPE=SUBTITLES）的绝对地址
  static List<Uri> _extractSubtitleUris(String manifestBody, Uri base) {
    final result = <Uri>[];
    final pattern = RegExp(
      r'#EXT-X-MEDIA:[^\r\n]*TYPE=SUBTITLES[^\r\n]*URI="([^"]+)"',
      caseSensitive: false,
    );
    for (final match in pattern.allMatches(manifestBody)) {
      final raw = match.group(1);
      if (raw == null || raw.trim().isEmpty) continue;
      try {
        result.add(base.resolve(raw.trim()));
      } catch (_) {
        // 忽略无法解析的字幕地址
      }
    }
    return result;
  }

  static String _pathOf(String url) {
    final raw = url.trim().toLowerCase();
    try {
      final parsed = Uri.parse(raw.startsWith('//') ? 'https:$raw' : raw);
      final path = parsed.path.toLowerCase();
      if (path.isNotEmpty) return path;
    } catch (_) {
      // 落到下面的字符串截断兜底
    }
    return raw.split('?').first.split('#').first;
  }

  static bool _containsBlockedFragment(String lower) {
    for (final fragment in _blockedFragments) {
      if (lower.contains(fragment)) return true;
    }
    return false;
  }
}
