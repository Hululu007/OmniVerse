/// 流媒体 DRM 保护检测结果（仅用于自动降级至官方影院模式，不做任何解密或规避）
enum DrmVerdict {
  /// 明文流或标准 AES-128 HLS（mpv 可直接原生播放）
  nativePlayable,

  /// 检测到商业 DRM 保护（Widevine / FairPlay / PlayReady / ChinaDRM），应无缝切入官方影院模式
  drmProtected,
}

class DrmDetectionResult {
  final DrmVerdict verdict;
  final String reason;
  final String? detectedSystem;

  const DrmDetectionResult({
    required this.verdict,
    required this.reason,
    this.detectedSystem,
  });

  bool get isDrm => verdict == DrmVerdict.drmProtected;
}

/// 纯 Dart 流媒体清单与 EME 信号 DRM 检测器
class DrmDetector {
  /// 注入官方网页的只读 EME 观察钩子（绝不拦截或篡改，仅在页面调用 EME 时通知宿主降级）
  static const String kEmeObserverScript = r'''
(function() {
  if (window.__omniEmeObserved) return;
  window.__omniEmeObserved = true;
  if (navigator && typeof navigator.requestMediaKeySystemAccess === 'function') {
    const orig = navigator.requestMediaKeySystemAccess.bind(navigator);
    navigator.requestMediaKeySystemAccess = function(keySystem, configs) {
      try {
        if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
          window.flutter_inappwebview.callHandler('omniEmeSignal', {
            keySystem: String(keySystem || '')
          });
        }
      } catch (_) {}
      return orig(keySystem, configs);
    };
  }
})();
''';

  static final RegExp _drmKeyFormatRegex = RegExp(
    r'KEYFORMAT\s*=\s*"?([^",\r\n]+)"?',
    caseSensitive: false,
  );

  static final RegExp _knownDrmUriMarkers = RegExp(
    r'(widevine|edef8ba9-79d6-4ace-a3c8-27dcd51d21ed|fairplay|com\.apple\.streamingkeydelivery|playready|9a04f079-9840-4286-ab92-e65be0885f95|chinadrm|3d5e6d35-9b9a-41e8-b843-dd3c6e72c42c)',
    caseSensitive: false,
  );

  /// 1. 检测 HLS (.m3u8) 清单内容
  static DrmDetectionResult inspectHlsManifest(String manifestContent) {
    final lines = manifestContent.split(RegExp(r'\r?\n'));
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (!line.startsWith('#EXT-X-KEY') &&
          !line.startsWith('#EXT-X-SESSION-KEY')) {
        continue;
      }

      final upper = line.toUpperCase();
      if (upper.contains('METHOD=NONE')) {
        continue;
      }

      // 显式匹配 DRM KEYFORMAT（Widevine / FairPlay / PlayReady / ChinaDRM）
      final kfMatch = _drmKeyFormatRegex.firstMatch(line);
      if (kfMatch != null) {
        final kf = kfMatch.group(1) ?? '';
        if (_knownDrmUriMarkers.hasMatch(kf)) {
          return DrmDetectionResult(
            verdict: DrmVerdict.drmProtected,
            reason: 'HLS 清单包含商业 DRM KEYFORMAT',
            detectedSystem: _identifySystem(kf),
          );
        }
      }

      // SAMPLE-AES / SAMPLE-AES-CTR / SAMPLE-AES-CENC 通常用于 FairPlay / Widevine
      if (upper.contains('METHOD=SAMPLE-AES')) {
        return DrmDetectionResult(
          verdict: DrmVerdict.drmProtected,
          reason: 'HLS 清单采用 SAMPLE-AES 商业加密',
          detectedSystem: _identifySystem(line) ?? 'SAMPLE-AES',
        );
      }

      // METHOD=AES-128 且未声明商业 DRM KEYFORMAT：属于标准 HLS 加密，libmpv 原生支持
      if (upper.contains('METHOD=AES-128')) {
        return const DrmDetectionResult(
          verdict: DrmVerdict.nativePlayable,
          reason: '标准 HLS AES-128 流（mpv 原生支持）',
        );
      }
    }

    return const DrmDetectionResult(
      verdict: DrmVerdict.nativePlayable,
      reason: '明文 HLS 流',
    );
  }

  /// 2. 检测 DASH (.mpd) XML 清单内容
  static DrmDetectionResult inspectDashManifest(String mpdXml) {
    final hasContentProtection = RegExp(
      r'<\s*(?:[a-zA-Z0-9_]+:)?ContentProtection\b',
      caseSensitive: false,
    ).hasMatch(mpdXml);

    if (hasContentProtection) {
      return DrmDetectionResult(
        verdict: DrmVerdict.drmProtected,
        reason: 'DASH MPD 包含 <ContentProtection> DRM 节点',
        detectedSystem: _identifySystem(mpdXml) ?? 'DASH-CENC',
      );
    }

    return const DrmDetectionResult(
      verdict: DrmVerdict.nativePlayable,
      reason: '明文 DASH 流',
    );
  }

  /// 3. 检测页面 EME 钩子回传的 keySystem 名称
  static DrmDetectionResult inspectEmeKeySystem(String keySystem) {
    final trimmed = keySystem.trim();
    if (trimmed.isEmpty) {
      return const DrmDetectionResult(
        verdict: DrmVerdict.nativePlayable,
        reason: '无 EME 信号',
      );
    }
    return DrmDetectionResult(
      verdict: DrmVerdict.drmProtected,
      reason: '网页触发 EME (requestMediaKeySystemAccess)',
      detectedSystem: _identifySystem(trimmed) ?? trimmed,
    );
  }

  static String? _identifySystem(String input) {
    final lower = input.toLowerCase();
    if (lower.contains('widevine') ||
        lower.contains('edef8ba9-79d6-4ace-a3c8-27dcd51d21ed')) {
      return 'Widevine';
    }
    if (lower.contains('fairplay') ||
        lower.contains('com.apple.fps') ||
        lower.contains('streamingkeydelivery')) {
      return 'FairPlay';
    }
    if (lower.contains('chinadrm') ||
        lower.contains('3d5e6d35-9b9a-41e8-b843-dd3c6e72c42c')) {
      return 'ChinaDRM';
    }
    if (lower.contains('playready') ||
        lower.contains('9a04f079-9840-4286-ab92-e65be0885f95')) {
      return 'PlayReady';
    }
    return null;
  }
}
