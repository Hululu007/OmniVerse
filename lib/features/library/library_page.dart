import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/media_channel.dart';
import '../../core/models/work.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import '../detail/work_detail_page.dart';

/// 追更库：iOS 玻璃卡片列表 + 跨频道过滤 + 本地 SQLite 实时写入验证
class LibraryPage extends ConsumerWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedChannelProvider);
    final worksAsync = ref.watch(libraryWorksProvider);
    final isWide = MediaQuery.sizeOf(context).width >= 600;

    return GlassBackdrop(
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            GlassPageHeader(
              title: '追更库',
              subtitle: '跨设备同步你的追番、观影、书架与漫架',
              actions: [
                GlassIconButton(
                  icon: CupertinoIcons.add,
                  tooltip: '写入一条示例作品到 SQLite',
                  onTap: () async {
                    final now = DateTime.now().millisecondsSinceEpoch;
                    final ch = selected ?? MediaChannel.anime;
                    await ref.read(libraryWorksProvider.notifier).upsert(
                          Work(
                            id: 'demo_${ch.key}_$now',
                            channel: ch,
                            title: '示例${ch.label}作品 #${now % 1000}',
                            tags: [ch.label, '跨端同步'],
                            publicRating: 8.9,
                            status: WorkStatus.doing,
                            updatedAtMs: now,
                          ),
                        );
                  },
                ),
              ],
            ),
            Expanded(
              child: worksAsync.when(
                loading: () =>
                    const Center(child: CupertinoActivityIndicator()),
                error: (e, _) => Center(child: Text('加载追更库失败：$e')),
                data: (works) {
                  final filtered = selected == null
                      ? works
                      : works.where((w) => w.channel == selected).toList();
                  if (filtered.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          24,
                          0,
                          24,
                          isWide ? 24 : 96,
                        ),
                        child: GlassSurface(
                          borderRadius: 26,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 28,
                            vertical: 32,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                CupertinoIcons.bookmark,
                                size: 46,
                                color: Colors.white.withValues(alpha: 0.35),
                              ),
                              const SizedBox(height: 14),
                              const Text(
                                '追更库还是空的',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                '点击右上角 + 体验本地入库，或在源中心同步你的官方收藏',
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
                    );
                  }

                  return ListView.separated(
                    physics: OmniTheme.iosScrollPhysics,
                    padding: EdgeInsets.fromLTRB(20, 6, 20, isWide ? 28 : 112),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (context, idx) {
                      final w = filtered[idx];
                      final color = OmniTheme.channelColor(w.channel);
                      return GlassPressable(
                        onTap: () => Navigator.push(
                          context,
                          CupertinoPageRoute<void>(
                            builder: (_) => WorkDetailPage(initialWork: w),
                          ),
                        ),
                        child: GlassSurface(
                          borderRadius: 20,
                          blurSigma: 20,
                          opacity: 0.11,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: 0.22),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: color.withValues(alpha: 0.4),
                                    width: 0.8,
                                  ),
                                ),
                                child: Icon(w.channel.icon,
                                    color: color, size: 20),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      w.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      '${w.channel.label} · ${w.status.label}'
                                      '${w.publicRating > 0 ? ' · ★ ${w.publicRating.toStringAsFixed(1)}' : ''}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: OmniTheme.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              GlassIconButton(
                                icon: CupertinoIcons.trash,
                                size: 36,
                                iconColor: OmniTheme.textSecondary,
                                onTap: () => ref
                                    .read(libraryWorksProvider.notifier)
                                    .remove(w.id),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
