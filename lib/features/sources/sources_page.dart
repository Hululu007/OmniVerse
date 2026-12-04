import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/media_channel.dart';
import '../../core/models/source_config.dart';
import '../../core/providers/app_providers.dart';
import '../../core/sources/kazumi/kazumi_adapter.dart';
import '../../core/sources/official/official_site_registry.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import '../comic/comic_reader_page.dart';
import '../novel/novel_reader_page.dart';
import 'official_site_hub_page.dart';

/// 源中心：支持添加视频接口源、粘贴/订阅导入网页解析规则、
/// 本机官方站点登录同步，以及本地漫画(.cbz/.zip)与小说(.txt/.md)直读
class SourcesPage extends ConsumerStatefulWidget {
  const SourcesPage({super.key});

  @override
  ConsumerState<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends ConsumerState<SourcesPage> {
  /// 各官方站点在本机 WebView 中的登录状态
  Map<String, bool> _officialStatus = const {};

  @override
  void initState() {
    super.initState();
    _loadOfficialStatus();
  }

  Future<void> _loadOfficialStatus() async {
    final status = await OfficialSiteRegistry.localConnectionStatus();
    if (!mounted) return;
    setState(() => _officialStatus = status);
  }

  Future<void> _addInterfaceSourceDialog() async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加视频接口源'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: '源名称（如：高清影视源）'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: urlCtrl,
              decoration: const InputDecoration(
                labelText: '接口地址（.../api.php/provide/vod/）',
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

    if (ok != true || url.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await ref.read(sourcesProvider.notifier).upsert(
          SourceConfig(
            id: 'interface_$now',
            kind: SourceKind.maccms,
            name: name.isEmpty ? '视频接口源' : name,
            channels: const {MediaChannel.video, MediaChannel.anime},
            configJson: jsonEncode({'apiUrl': url}),
            updatedAtMs: now,
          ),
        );
  }

  /// 网页解析规则导入：支持粘贴单个 / 批量 JSON，也支持订阅 URL 一键拉取
  Future<void> _importRulesDialog() async {
    final jsonCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    var fromSubscription = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入网页解析规则'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: jsonCtrl,
                maxLines: 6,
                decoration: const InputDecoration(
                  hintText: '粘贴单个规则 JSON 对象，或 JSON 数组批量导入\n'
                      '（含 searchURL / searchList / chapterResult 等字段）',
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                '或从规则订阅地址拉取',
                style: TextStyle(fontSize: 12, color: OmniTheme.textSecondary),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(
                  hintText: 'https://example.com/rules.json',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              if (urlCtrl.text.trim().isEmpty) return;
              fromSubscription = true;
              Navigator.pop(ctx, true);
            },
            child: const Text('从订阅导入'),
          ),
          FilledButton(
            onPressed: () {
              if (jsonCtrl.text.trim().isEmpty) return;
              fromSubscription = false;
              Navigator.pop(ctx, true);
            },
            child: const Text('导入粘贴内容'),
          ),
        ],
      ),
    );
    final jsonText = jsonCtrl.text.trim();
    final subscriptionUrl = urlCtrl.text.trim();
    jsonCtrl.dispose();
    urlCtrl.dispose();
    if (confirmed != true || !mounted) return;

    var raw = jsonText;
    if (fromSubscription) {
      final downloaded = await _downloadRuleSubscription(subscriptionUrl);
      if (!mounted) return;
      if (downloaded == null || downloaded.trim().isEmpty) {
        _toast('订阅地址未返回可用的规则 JSON');
        return;
      }
      raw = downloaded;
    }
    if (!mounted) return;

    final result = await _importRuleJson(raw);
    if (!mounted) return;
    if (result.imported > 0) {
      _toast('已导入 ${result.imported} 条网页解析规则');
    } else {
      _toast(result.error ?? '未找到可导入的规则内容');
    }
  }

  Future<String?> _downloadRuleSubscription(String url) async {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 12),
        responseType: ResponseType.plain,
      ),
    );
    try {
      final resp = await dio.get<String>(url);
      return resp.data;
    } catch (_) {
      return null;
    } finally {
      dio.close(force: true);
    }
  }

  Future<({int imported, String? error})> _importRuleJson(String raw) async {
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return (imported: 0, error: 'JSON 格式无效，请检查粘贴内容');
    }

    // 兼容 { rules: [...] } / { data: [...] } 这类订阅包装
    dynamic listSource = decoded;
    if (decoded is Map) {
      for (final key in const ['rules', 'data', 'list', 'items']) {
        final value = decoded[key];
        if (value is List) {
          listSource = value;
          break;
        }
      }
    }
    final items = listSource is List ? listSource : [listSource];

    var imported = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item is! Map) continue;
      try {
        final map = <String, dynamic>{
          for (final entry in item.entries) entry.key.toString(): entry.value,
        };
        final rule = KazumiRule.fromJson(map);
        if (rule.searchURL.isEmpty || rule.searchList.isEmpty) continue;
        await ref.read(sourcesProvider.notifier).upsert(
              SourceConfig(
                id: 'rule_${now}_$i',
                kind: SourceKind.kazumi,
                name: rule.name,
                channels: const {MediaChannel.anime, MediaChannel.video},
                configJson: jsonEncode(map),
                updatedAtMs: now,
              ),
            );
        imported++;
      } catch (_) {
        // 单条规则字段缺失时跳过，不影响其余规则导入
      }
    }
    return (imported: imported, error: null);
  }

  Future<void> _openOfficialHub(OfficialSiteAdapter adapter) async {
    await Navigator.push(
      context,
      CupertinoPageRoute<void>(
        builder: (_) => OfficialSiteHubPage(adapter: adapter),
      ),
    );
    await _loadOfficialStatus();
  }

  Future<void> _openLocalComic() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['cbz', 'zip'],
    );
    final path = res?.files.single.path;
    final name = res?.files.single.name ?? '本地漫画';
    if (path != null && mounted) {
      await Navigator.push(
        context,
        CupertinoPageRoute<void>(
          builder: (_) => ComicReaderPage(title: name, archivePath: path),
        ),
      );
    }
  }

  Future<void> _openLocalNovel() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['txt', 'md'],
    );
    final path = res?.files.single.path;
    final name = res?.files.single.name ?? '本地小说';
    if (path != null && mounted) {
      await Navigator.push(
        context,
        CupertinoPageRoute<void>(
          builder: (_) => NovelReaderPage(title: name, filePath: path),
        ),
      );
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sourcesAsync = ref.watch(sourcesProvider);
    final isWide = MediaQuery.sizeOf(context).width >= 600;

    return GlassBackdrop(
      child: SafeArea(
        bottom: false,
        child: ListView(
          physics: OmniTheme.iosScrollPhysics,
          padding: EdgeInsets.fromLTRB(0, 0, 0, isWide ? 28 : 112),
          children: [
            const GlassPageHeader(
              title: '源中心',
              subtitle: '添加视频接口源 / 网页解析规则 · 本地漫画与小说直读',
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
                    label: '+ 视频接口源',
                    color: const Color(0xFF5AC8FA),
                    onTap: _addInterfaceSourceDialog,
                  ),
                  _QuickActionGlass(
                    icon: CupertinoIcons.tv,
                    label: '+ 网页解析规则',
                    color: const Color(0xFFFF6BA9),
                    onTap: _importRulesDialog,
                  ),
                  _QuickActionGlass(
                    icon: CupertinoIcons.collections,
                    label: '读本地漫画 (.cbz)',
                    color: const Color(0xFFFFCC5C),
                    onTap: _openLocalComic,
                  ),
                  _QuickActionGlass(
                    icon: CupertinoIcons.book,
                    label: '读本地小说 (.txt)',
                    color: const Color(0xFF4ADE80),
                    onTap: _openLocalNovel,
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
                children: [
                  for (final adapter in OfficialSiteRegistry.all)
                    _OfficialSiteGlassCard(
                      name: adapter.displayName,
                      subtitle: '追剧同步 · 影院模式',
                      connected: _officialStatus[adapter.siteKey] ?? false,
                      color: switch (adapter.siteKey) {
                        'bilibili' => const Color(0xFFFF6BA9),
                        'tencent' => const Color(0xFF5AC8FA),
                        _ => const Color(0xFF34D399),
                      },
                      onTap: () => _openOfficialHub(adapter),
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
                loading: () =>
                    const Center(child: CupertinoActivityIndicator()),
                error: (e, _) => Text('读取源列表失败：$e'),
                data: (list) {
                  if (list.isEmpty) {
                    return GlassSurface(
                      borderRadius: 20,
                      padding: const EdgeInsets.all(16),
                      child: const Text(
                        '还没有添加在线源，点上方「+ 视频接口源」或「+ 网页解析规则」导入后，详情页和搜索页就会自动匹配可播放线路。',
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
  final bool connected;
  final Color color;
  final VoidCallback onTap;

  const _OfficialSiteGlassCard({
    required this.name,
    required this.subtitle,
    required this.connected,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tag = connected ? '已配置本机连接' : '点此登录同步';
    return SizedBox(
      width: 196,
      child: GlassPressable(
        onTap: onTap,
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
                      color: connected ? OmniTheme.success : color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    tag,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: connected ? OmniTheme.success : color,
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
