import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/media_channel.dart';
import '../../core/models/source_config.dart';
import '../../core/providers/app_providers.dart';
import '../../core/sources/kazumi/kazumi_adapter.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import '../comic/comic_reader_page.dart';
import '../novel/novel_reader_page.dart';

/// 源中心：支持添加苹果 CMS 接口、粘贴导入 Kazumi 规则 JSON、本地漫画(.cbz/.zip)与小说(.txt/.md)直读
class SourcesPage extends ConsumerWidget {
  const SourcesPage({super.key});

  Future<void> _addMacCmsDialog(BuildContext context, WidgetRef ref) async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加苹果 CMS 影视源'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: '源名称（如：极速影视源）'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: urlCtrl,
              decoration: const InputDecoration(
                labelText: 'API 地址（.../api.php/provide/vod/）',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    final name = nameCtrl.text.trim();
    final url = urlCtrl.text.trim();
    nameCtrl.dispose();
    urlCtrl.dispose();

    if (ok == true && url.isNotEmpty) {
      final now = DateTime.now().millisecondsSinceEpoch;
      await ref.read(sourcesProvider.notifier).upsert(
            SourceConfig(
              id: 'cms_$now',
              kind: SourceKind.maccms,
              name: name.isEmpty ? '苹果 CMS 源' : name,
              channels: const {MediaChannel.video, MediaChannel.anime},
              configJson: jsonEncode({'apiUrl': url}),
              updatedAtMs: now,
            ),
          );
    }
  }

  Future<void> _importKazumiDialog(BuildContext context, WidgetRef ref) async {
    final jsonCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入 Kazumi 番剧规则 JSON'),
        content: TextField(
          controller: jsonCtrl,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: '粘贴 Kazumi 规则 JSON 对象（含 searchURL / searchList 等字段）',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    final raw = jsonCtrl.text.trim();
    jsonCtrl.dispose();

    if (ok == true && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final rule = KazumiRule.fromJson(decoded);
        final now = DateTime.now().millisecondsSinceEpoch;
        await ref.read(sourcesProvider.notifier).upsert(
              SourceConfig(
                id: 'kazumi_$now',
                kind: SourceKind.kazumi,
                name: rule.name,
                channels: const {MediaChannel.anime},
                configJson: raw,
                updatedAtMs: now,
              ),
            );
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('JSON 格式无效：$e')),
          );
        }
      }
    }
  }

  Future<void> _openLocalComic(BuildContext context) async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['cbz', 'zip'],
    );
    final path = res?.files.single.path;
    final name = res?.files.single.name ?? '本地漫画';
    if (path != null && context.mounted) {
      await Navigator.push(
        context,
        CupertinoPageRoute<void>(
          builder: (_) => ComicReaderPage(title: name, archivePath: path),
        ),
      );
    }
  }

  Future<void> _openLocalNovel(BuildContext context) async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['txt', 'md'],
    );
    final path = res?.files.single.path;
    final name = res?.files.single.name ?? '本地小说';
    if (path != null && context.mounted) {
      await Navigator.push(
        context,
        CupertinoPageRoute<void>(
          builder: (_) => NovelReaderPage(title: name, filePath: path),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sourcesAsync = ref.watch(sourcesProvider);
    final isWide = MediaQuery.sizeOf(context).width >= 600;

    return SafeArea(
      bottom: false,
      child: ListView(
        physics: OmniTheme.iosScrollPhysics,
        padding: EdgeInsets.fromLTRB(0, 0, 0, isWide ? 28 : 112),
        children: [
          const GlassPageHeader(
            title: '源中心',
            subtitle: '添加苹果 CMS / Kazumi 规则 · 本地漫画与小说直读',
          ),

          // 快捷操作玻璃按钮组
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _QuickActionGlass(
                  icon: CupertinoIcons.film,
                  label: '+ 苹果 CMS 源',
                  color: const Color(0xFF5AC8FA),
                  onTap: () => _addMacCmsDialog(context, ref),
                ),
                _QuickActionGlass(
                  icon: CupertinoIcons.tv,
                  label: '+ Kazumi 规则',
                  color: const Color(0xFFFF6BA9),
                  onTap: () => _importKazumiDialog(context, ref),
                ),
                _QuickActionGlass(
                  icon: CupertinoIcons.collections,
                  label: '读本地漫画 (.cbz)',
                  color: const Color(0xFFFFCC5C),
                  onTap: () => _openLocalComic(context),
                ),
                _QuickActionGlass(
                  icon: CupertinoIcons.book,
                  label: '读本地小说 (.txt)',
                  color: const Color(0xFF4ADE80),
                  onTap: () => _openLocalNovel(context),
                ),
              ],
            ),
          ),

          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text(
              '官方视频平台（本机登录 · DRM 自动切入影院模式）',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: OmniTheme.accentCyan,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: const [
                _OfficialSiteGlassCard(
                  name: '哔哩哔哩',
                  subtitle: 'DASH 合流 + 收藏同步',
                  tag: 'M3 规划',
                  color: Color(0xFFFF6BA9),
                ),
                _OfficialSiteGlassCard(
                  name: '腾讯视频',
                  subtitle: '追剧同步 · DRM 影院',
                  tag: 'M3 规划',
                  color: Color(0xFF5AC8FA),
                ),
                _OfficialSiteGlassCard(
                  name: '爱奇艺',
                  subtitle: '追剧同步 · DRM 影院',
                  tag: 'M3 规划',
                  color: Color(0xFF34D399),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text(
              '已安装的规则源',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: OmniTheme.accentCyan,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: sourcesAsync.when(
              loading: () => const Center(child: CupertinoActivityIndicator()),
              error: (e, _) => Text('读取源列表失败：$e'),
              data: (list) {
                if (list.isEmpty) {
                  return GlassSurface(
                    borderRadius: 20,
                    padding: const EdgeInsets.all(16),
                    child: const Text(
                      '还没有添加在线源，点上方「+ 苹果 CMS 源」或「+ Kazumi 规则」导入后，详情页和搜索页就会自动匹配可播放线路。',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        color: OmniTheme.textSecondary,
                      ),
                    ),
                  );
                }

                return Column(
                  children: list
                      .map(
                        (s) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: GlassSurface(
                            borderRadius: 18,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        s.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${s.kind.label} · ${s.channels.map((c) => c.label).join(" / ")}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: OmniTheme.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                CupertinoSwitch(
                                  value: s.enabled,
                                  activeTrackColor: OmniTheme.accent,
                                  onChanged: (_) => ref
                                      .read(sourcesProvider.notifier)
                                      .toggleEnabled(s),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                      .toList(),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickActionGlass extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _QuickActionGlass({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GlassPressable(
      onTap: onTap,
      child: GlassSurface(
        borderRadius: 16,
        tintColor: color,
        opacity: 0.10,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        shadows: const [],
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 7),
            Text(
              label,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

class _OfficialSiteGlassCard extends StatelessWidget {
  final String name;
  final String subtitle;
  final String tag;
  final Color color;

  const _OfficialSiteGlassCard({
    required this.name,
    required this.subtitle,
    required this.tag,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 196,
      child: GlassPressable(
        onTap: () {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('$name 官方站点适配器将在 M3 阶段启用')),
          );
        },
        child: GlassSurface(
          borderRadius: 20,
          tintColor: color,
          opacity: 0.08,
          borderOpacity: 0.20,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    tag,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                name,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: OmniTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
