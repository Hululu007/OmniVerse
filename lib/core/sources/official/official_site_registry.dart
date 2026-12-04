import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'bilibili_adapter.dart';
import 'iqiyi_adapter.dart';
import 'official_site_adapter.dart';
import 'tencent_adapter.dart';

export 'official_site_adapter.dart';

/// 官方站点适配器注册表
///
/// 只提供“本机是否已登录 / 有哪些收藏”的本地能力，
/// Cookie 始终留在设备本机 WebView 存储内，不进入业务数据库、不上传云端。
class OfficialSiteRegistry {
  OfficialSiteRegistry._();

  /// 当前内置支持的官方站点
  static const List<OfficialSiteAdapter> all = [
    BilibiliAdapter(),
    TencentVideoAdapter(),
    IqiyiAdapter(),
  ];

  /// 按站点标识查找适配器
  static OfficialSiteAdapter? byKey(String? key) {
    if (key == null || key.isEmpty) return null;
    for (final adapter in all) {
      if (adapter.siteKey == key) return adapter;
    }
    return null;
  }

  /// 该站点是否在本机 WebView 中留有登录 Cookie（异常统一视为未登录）
  static Future<bool> hasLocalCookies(String key) async {
    final adapter = byKey(key);
    if (adapter == null) return false;
    try {
      final cookies = await CookieManager.instance().getCookies(
        url: WebUri(adapter.loginUrl.toString()),
      );
      return cookies.any((c) => c.value.trim().isNotEmpty);
    } catch (_) {
      return false;
    }
  }

  /// 批量检测全部官方站点的本机登录状态
  static Future<Map<String, bool>> localConnectionStatus() async {
    final result = <String, bool>{};
    for (final adapter in all) {
      result[adapter.siteKey] = await hasLocalCookies(adapter.siteKey);
    }
    return result;
  }
}
