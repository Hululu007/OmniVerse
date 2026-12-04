/// 第三方源请求的公共请求头工具（纯 Dart，无平台依赖）
library;

/// 默认桌面浏览器 User-Agent。
///
/// 不少影视 / 书漫站点会直接拒绝缺少 UA 的请求，或者对无 UA 请求返回
/// 精简版页面（选择器失配），因此所有自建 Dio 实例都默认带上该 UA；
/// 规则显式声明 `userAgent` 时以规则为准。
const String kDefaultDesktopUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

/// 从接口地址推导站点根地址（`scheme://host/`），用作默认 `Referer`。
///
/// 非 http / https 或无法解析时返回 `null`。
String? originRefererOf(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  return '$scheme://${uri.host}/';
}

/// 规则声明的 UA 为空时回退到默认桌面浏览器 UA。
String resolveUserAgent(String? rawUserAgent) {
  final ua = (rawUserAgent ?? '').trim();
  return ua.isEmpty ? kDefaultDesktopUserAgent : ua;
}
