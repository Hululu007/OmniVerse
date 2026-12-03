import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// 通用海报封面组件：
/// - 真机联网时通过 CachedNetworkImage 加载真实官方海报（TMDB / Bangumi）
/// - 离线或加载中时展示高颜值电影级艺术渐变封面占位（不与前景文字/角标重叠）
class PosterArtwork extends StatelessWidget {
  /// 单元测试 / Golden 截图环境下关闭磁盘缓存网络加载，避免依赖原生 path_provider
  static bool disableNetworkImagesForTest = false;

  final String imageUrl;
  final String title;
  final String? subtitle;
  final List<Color> fallbackColors;
  final BoxFit fit;

  const PosterArtwork({
    super.key,
    required this.imageUrl,
    required this.title,
    this.subtitle,
    required this.fallbackColors,
    this.fit = BoxFit.cover,
  });

  @override
  Widget build(BuildContext context) {
    final fallback = _ArtisticPosterFallback(
      title: title,
      colors: fallbackColors,
    );

    if (disableNetworkImagesForTest || imageUrl.trim().isEmpty) return fallback;

    return CachedNetworkImage(
      imageUrl: imageUrl,
      fit: fit,
      fadeInDuration: const Duration(milliseconds: 260),
      placeholder: (_, __) => fallback,
      errorWidget: (_, __, ___) => fallback,
    );
  }
}

class _ArtisticPosterFallback extends StatelessWidget {
  final String title;
  final List<Color> colors;

  const _ArtisticPosterFallback({
    required this.title,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    final c1 = colors.isNotEmpty ? colors.first : const Color(0xFF1D3557);
    final c2 = colors.length > 1 ? colors[1] : const Color(0xFF0A0D16);
    final accent = colors.length > 2 ? colors[2] : c1;
    final monogram = title.isNotEmpty ? title.substring(0, 1) : 'O';

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [c1, c2],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 右上电影柔光斑
          Positioned(
            top: -32,
            right: -28,
            child: Container(
              width: 140,
              height: 140,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    accent.withValues(alpha: 0.58),
                    accent.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          ),
          // 居中淡雅艺术首字水印（与上下角标完全零重叠）
          Center(
            child: Text(
              monogram,
              style: TextStyle(
                fontSize: 48,
                fontWeight: FontWeight.w900,
                color: Colors.white.withValues(alpha: 0.14),
              ),
            ),
          ),
          // 底部暗角增强层次
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.55),
                ],
                stops: const [0.55, 1.0],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
