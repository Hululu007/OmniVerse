import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 跨平台 WebView 运行环境封装
///
/// - Windows：延迟创建并复用带自定义持久化目录（`.../webview2_data`）的
///   [WebViewEnvironment]，确保应用重启后官方站点的登录状态仍然保留在**本机**。
/// - 其他平台：直接返回 `null`，由系统默认 WebView（WKWebView / Android WebView）
///   自行持久化 Cookie。
///
/// 隐私边界：登录 Cookie 只落在本机 WebView 的持久化存储里，
/// 不写入 `SharedPreferences`、不落任何业务数据库、不上传云端。
class OmniWebViewEnv {
  OmniWebViewEnv._();

  static const String dataFolderName = 'webview2_data';

  static WebViewEnvironment? _environment;
  static Future<WebViewEnvironment?>? _pending;
  static bool _initFailed = false;

  /// 是否当前平台需要显式提供 WebView2 环境
  static bool get isSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isAndroid || Platform.isIOS);

  /// 是否 Windows（只有 Windows 需要注入 WebView2 环境）
  static bool get requiresEnvironment => !kIsWeb && Platform.isWindows;

  /// WebView2 用户数据目录（登录 Cookie / 缓存持久化位置）
  static Future<Directory> userDataDirectory() async {
    final support = await getApplicationSupportDirectory();
    return Directory(p.join(support.path, dataFolderName));
  }

  /// 获取（必要时创建）Windows 下的 WebView2 环境；非 Windows 返回 `null`。
  ///
  /// 任何初始化异常都会安全兜底为 `null`，让页面退化为系统默认 WebView，
  /// 避免因 WebView2 运行库缺失导致整页崩溃。
  static Future<WebViewEnvironment?> getEnvironment() async {
    if (!requiresEnvironment) return null;
    final cached = _environment;
    if (cached != null) return cached;
    if (_initFailed) return null;

    final pending = _pending;
    if (pending != null) return pending;

    final future = _createEnvironment();
    _pending = future;
    try {
      return await future;
    } finally {
      _pending = null;
    }
  }

  static Future<WebViewEnvironment?> _createEnvironment() async {
    try {
      final dir = await userDataDirectory();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final env = await WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(userDataFolder: dir.path),
      );
      _environment = env;
      return env;
    } catch (e) {
      _initFailed = true;
      debugPrint('OmniWebViewEnv: WebView2 环境初始化失败，降级系统默认 WebView ($e)');
      return null;
    }
  }

  /// 释放环境（应用退出或需要彻底重置登录态时调用）
  static Future<void> dispose() async {
    final env = _environment;
    _environment = null;
    _initFailed = false;
    if (env == null) return;
    try {
      await env.dispose();
    } catch (_) {
      // 环境已被系统回收时忽略
    }
  }
}
