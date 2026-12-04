import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';

/// 离线缓存中心：iOS 毛玻璃空态与任务列表
class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 600;

    return GlassBackdrop(
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const GlassPageHeader(
              title: '离线缓存',
              subtitle: '视频 M3U8 · 漫画章节包 · 小说离线全文',
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(24, 0, 24, isWide ? 24 : 96),
                  child: GlassSurface(
                    borderRadius: 26,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 28,
                      vertical: 34,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.arrow_down_circle,
                          size: 48,
                          color: Colors.white.withValues(alpha: 0.35),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          '暂无离线缓存任务',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          '支持明文流、漫画章节与小说离线缓存（自动跳过 DRM 加密流）',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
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
}
