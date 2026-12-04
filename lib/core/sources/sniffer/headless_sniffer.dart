import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../source_adapter.dart';
import 'drm_detector.dart';
import 'sniffer_filter.dart';
import 'webview_env.dart';

/// 无头嗅探结果
class SnifferOutcome {
  /// 最终应交给的应用内消费者（原生播放器 / 官方影院）
  final PlayableResource resource;

  /// 命中的候选媒体地址（未命中为 null）
  final Uri? mediaUrl;

  /// 判定说明（用于调试与界面轻提示，不含任何平台机密）
  final String? note;

  const SnifferOutcome({required this.resource, this.mediaUrl, this.note});

  NativeStream? get nativeStream =>
      resource is NativeStream ? resource as NativeStream : null;

  TheaterPage? get theaterPage =>
      resource is TheaterPage ? resource as TheaterPage : null;

  bool get isNative => resource is NativeStream;
}

/// 基于 `flutter_inappwebview` 无头 WebView 的媒体地址嗅探器
///
/// 设计边界：
/// - 仅在**只读**前提下观察页面自身发起的资源请求与 `<video>` / `fetch` / `XHR`
///   的媒体地址回传，不修改页面逻辑、不替换响应体。
/// - 一旦页面触发 EME（Widevine / FairPlay / PlayReady / ChinaDRM）立即停止嗅探并
///   安全降级到官方影院模式；绝不尝试解密、绕过或下载受保护内容。
/// - 12 秒硬超时，且严格在 `finally` 中释放 WebView，杜绝内存泄漏。
class HeadlessSniffer {
  HeadlessSniffer._();

  /// 默认嗅探超时
  static const Duration defaultTimeout = Duration(seconds: 12);

  /// 清单拉取超时（带 Referer / UA）
  static const Duration manifestTimeout = Duration(seconds: 5);

  /// 抓到完整文件（mp4/flv 等）后的短暂等待窗口：给清单类地址一个抢先机会
  static const Duration progressiveGraceWindow = Duration(seconds: 3);

  static const String _emeHandler = 'omniEmeSignal';
  static const String _mediaHandler = 'omniMediaUrl';

  /// 只读媒体地址观察脚本：观察 `<video>` / `<source>` 与 fetch / XHR 的请求 URL
  static const String kMediaObserverScript = r'''
(function() {
  if (window.__omniMediaObserver) return;
  window.__omniMediaObserver = true;

  function report(url) {
    try {
      if (!url) return;
      var text = String(url);
      if (text.indexOf('blob:') === 0 || text.indexOf('data:') === 0) return;
      if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
        window.flutter_inappwebview.callHandler('omniMediaUrl', text);
      }
    } catch (_) {}
  }

  function scanVideos() {
    try {
      var videos = document.querySelectorAll('video');
      for (var i = 0; i < videos.length; i++) {
        var v = videos[i];
        if (v.currentSrc) report(v.currentSrc);
        if (v.src) report(v.src);
        var sources = v.querySelectorAll('source');
        for (var j = 0; j < sources.length; j++) report(sources[j].src);
      }
    } catch (_) {}
  }

  try {
    var nativeFetch = window.fetch;
    if (typeof nativeFetch === 'function') {
      window.fetch = function(input, init) {
        try { report(typeof input === 'string' ? input : (input && input.url)); } catch (_) {}
        return nativeFetch.apply(this, arguments);
      };
    }
  } catch (_) {}

  try {
    var open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function(method, url) {
      try { report(url); } catch (_) {}
      return open.apply(this, arguments);
    };
  } catch (_) {}

  try {
    scanVideos();
    setInterval(scanVideos, 1200);
    document.addEventListener('playing', scanVideos, true);
    document.addEventListener('loadedmetadata', scanVideos, true);
  } catch (_) {}
})();
''';

  /// 嗅探指定网页，返回最终播放路由
  ///
  /// - [pageUrl] 需要嗅探的网页地址（通常是规则源给出的播放页）
  /// - [siteKey] 源标识，用于影院模式回写与进度归属
  /// - [theaterCss] 可选影院模式聚焦样式（仅隐藏外围导航，不动水印/广告）
  static Future<SnifferOutcome> sniff({
    required Uri pageUrl,
    required String siteKey,
    String? theaterCss,
    Map<String, String> headers = const {},
    Duration timeout = defaultTimeout,
  }) async {
    final fallback = TheaterPage(
      pageUrl: pageUrl,
      siteKey: siteKey,
      theaterCss: theaterCss,
    );

    if (!OmniWebViewEnv.isSupported) {
      return SnifferOutcome(
        resource: fallback,
        note: '当前平台不支持无头嗅探，已自动进入官方影院模式',
      );
    }

    final candidates = <String>[];
    String? emeKeySystem;
    var completed = false;
    final completer = Completer<void>();
    Timer? graceTimer;
    HeadlessInAppWebView? headless;
    InAppWebViewController? controller;
    var stoppedByEme = false;

    void finish() {
      if (!completed) {
        completed = true;
        if (!completer.isCompleted) completer.complete();
      }
    }

    void considerUrl(String? raw) {
      if (completed || raw == null) return;
      final url = raw.trim();
      if (!SnifferFilter.isCandidateMediaUrl(url)) return;
      if (!candidates.contains(url)) candidates.add(url);

      // 清单类地址命中即完成；完整文件给一个短暂的清单抢占窗口
      if (SnifferFilter.isManifestUrl(url)) {
        finish();
      } else {
        graceTimer ??= Timer(progressiveGraceWindow, finish);
      }
    }

    try {
      final environment = await OmniWebViewEnv.getEnvironment();
      final userAgent = headers['User-Agent'];
      headless = HeadlessInAppWebView(
        initialUrlRequest: URLRequest(
          url: WebUri(pageUrl.toString()),
          headers: headers,
        ),
        webViewEnvironment: environment,
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          // 跨平台通用：观察加载资源事件（不拦截、不修改任何响应）
          useOnLoadResource: true,
          // 不启用请求拦截，避免各平台实现差异导致编译/运行时异常
          useShouldInterceptRequest: false,
          mediaPlaybackRequiresUserGesture: false,
          transparentBackground: true,
          domStorageEnabled: true,
          thirdPartyCookiesEnabled: true,
          userAgent: userAgent,
        ),
        initialUserScripts: UnmodifiableListView<UserScript>([
          UserScript(
            source: DrmDetector.kEmeObserverScript,
            injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
            forMainFrameOnly: false,
          ),
          UserScript(
            source: kMediaObserverScript,
            injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
            forMainFrameOnly: false,
          ),
        ]),
        onWebViewCreated: (webViewController) {
          controller = webViewController;
          webViewController.addJavaScriptHandler(
            handlerName: _emeHandler,
            callback: (args) {
              final raw = args.isEmpty ? '' : args.first;
              if (raw is Map) {
                emeKeySystem = (raw['keySystem'] ?? '').toString();
              } else {
                emeKeySystem = raw?.toString() ?? '';
              }
              // 收到 EME 信号即判定为商业 DRM，立即停止嗅探
              stoppedByEme = true;
              finish();
              return null;
            },
          );
          webViewController.addJavaScriptHandler(
            handlerName: _mediaHandler,
            callback: (args) {
              if (args.isNotEmpty) considerUrl(args.first?.toString());
              return null;
            },
          );
        },
        onLoadResource: (webViewController, resource) {
          considerUrl(resource.url?.toString());
        },
        onLoadStop: (webViewController, url) {
          // 部分站点视频延迟挂载，加载完成后再触发一次只读扫描
          unawaited(
            webViewController
                .evaluateJavascript(
                  source: 'try { var v=document.querySelectorAll("video");'
                      'for (var i=0;i<v.length;i++){if(window.__omniMediaObserver){'
                      'if(v[i].currentSrc){window.flutter_inappwebview.callHandler("$_mediaHandler", v[i].currentSrc);}'
                      'if(v[i].src){window.flutter_inappwebview.callHandler("$_mediaHandler", v[i].src);}}} } catch(_) {}',
                )
                .catchError((_) => null),
          );
        },
      );

      await headless.run();
      await completer.future.timeout(timeout, onTimeout: () {});
    } catch (e) {
      debugPrint('HeadlessSniffer: 嗅探降级 ($e)');
    } finally {
      graceTimer?.cancel();
      try {
        await controller?.stopLoading();
      } catch (_) {}
      try {
        await headless?.dispose();
      } catch (_) {}
      headless = null;
      controller = null;
    }

    if (stoppedByEme) {
      return SnifferOutcome(
        resource: fallback,
        note: '页面触发受保护媒体扩展（EME），已自动切换官方影院模式',
      );
    }

    final mediaUrl = SnifferFilter.pickBestCandidate(candidates);
    if (mediaUrl == null) {
      return SnifferOutcome(
        resource: fallback,
        note: '未捕获到独立媒体流，已自动切换官方影院模式',
      );
    }

    String? manifestBody;
    if (SnifferFilter.isManifestUrl(mediaUrl.toString())) {
      manifestBody = await _fetchManifest(
        mediaUrl,
        pageUrl: pageUrl,
        headers: headers,
      );
    }

    final resource = SnifferFilter.decidePlaybackRoute(
      pageUrl: pageUrl,
      siteKey: siteKey,
      mediaUrl: mediaUrl,
      manifestBody: manifestBody,
      emeKeySystem: emeKeySystem,
      headers: headers,
      theaterCss: theaterCss,
    );

    return SnifferOutcome(
      resource: resource,
      mediaUrl: mediaUrl,
      note: resource is NativeStream ? '已捕获明文媒体流' : '媒体流受保护或不可直连，已切换官方影院模式',
    );
  }

  /// 用 Dio 拉取清单文本（带 Referer / User-Agent，5 秒超时）
  static Future<String?> _fetchManifest(
    Uri manifestUrl, {
    required Uri pageUrl,
    Map<String, String> headers = const {},
  }) async {
    final dio = Dio(
      BaseOptions(
        connectTimeout: manifestTimeout,
        receiveTimeout: manifestTimeout,
        sendTimeout: manifestTimeout,
        followRedirects: true,
        responseType: ResponseType.plain,
        validateStatus: (status) => status != null && status < 500,
        headers: {
          'Referer': pageUrl.toString(),
          'User-Agent': headers['User-Agent'] ??
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
          ...headers,
        },
      ),
    );
    try {
      final resp = await dio.get<String>(manifestUrl.toString());
      final data = resp.data;
      if (data == null) return null;
      return data;
    } catch (e) {
      debugPrint('HeadlessSniffer: 清单拉取失败 ($e)');
      return null;
    } finally {
      dio.close(force: true);
    }
  }
}
