import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Anime4K 实时超分档位
enum Anime4kMode {
  off('off', '关闭'),
  fast('fast', '效率'),
  hq('hq', '画质');

  final String key;
  final String label;

  const Anime4kMode(this.key, this.label);

  static Anime4kMode fromKey(String? raw) {
    for (final mode in Anime4kMode.values) {
      if (mode.key == raw) return mode;
    }
    return Anime4kMode.off;
  }

  /// 工具栏快捷循环：关 → 效率 → 画质 → 关
  Anime4kMode get next => switch (this) {
        Anime4kMode.off => Anime4kMode.fast,
        Anime4kMode.fast => Anime4kMode.hq,
        Anime4kMode.hq => Anime4kMode.off,
      };

  bool get isEnabled => this != Anime4kMode.off;

  String? get assetPath => switch (this) {
        Anime4kMode.off => null,
        Anime4kMode.fast => 'assets/shaders/anime4k/anime4k_fast.glsl',
        Anime4kMode.hq => 'assets/shaders/anime4k/anime4k_hq.glsl',
      };
}

/// 将 Anime4K 着色器资产落地为本地 .glsl 文件，并注入 libmpv。
///
/// 所有平台能力探测均以动态调用完成：不支持 GLSL hook 的后端
/// （部分移动端渲染管线）会安全返回 false，绝不影响正常播放。
class Anime4kShaderManager {
  Anime4kShaderManager();

  static final Anime4kShaderManager instance = Anime4kShaderManager();

  static const String _assetDir = 'shaders/anime4k';

  final Map<Anime4kMode, String> _resolvedPaths = {};

  /// 返回可直接交给 mpv `glsl-shaders` 的本地绝对路径；关闭档返回 null
  Future<String?> resolveShaderPath(Anime4kMode mode) async {
    final asset = mode.assetPath;
    if (asset == null) return null;
    final cached = _resolvedPaths[mode];
    if (cached != null && await File(cached).exists()) return cached;

    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(supportDir.path, _assetDir));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final fileName = p.basename(asset);
    final target = File(p.join(dir.path, fileName));
    final content = await rootBundle.loadString(asset);
    await target.writeAsString(content, flush: true);

    _resolvedPaths[mode] = target.path;
    return target.path;
  }

  /// 安全应用超分着色器；返回是否成功生效
  Future<bool> applyToPlayer(dynamic nativePlatform, Anime4kMode mode) async {
    if (nativePlatform == null) return false;
    try {
      final path = await resolveShaderPath(mode);
      await (nativePlatform as dynamic).setProperty(
        'glsl-shaders',
        path ?? '',
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
