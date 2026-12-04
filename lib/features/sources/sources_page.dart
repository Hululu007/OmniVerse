import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/media_channel.dart';
import '../../core/models/source_config.dart';
import '../../core/providers/app_providers.dart';
import '../../core/sources/book_rule/book_rule_adapter.dart';
import '../../core/sources/kazumi/kazumi_adapter.dart';
import '../../core/sources/private/emby_adapter.dart';
import '../../core/sources/private/webdav_adapter.dart';
import '../../core/sources/store/rule_repo_client.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import '../comic/comic_reader_page.dart';
import '../novel/novel_reader_page.dart';
import 'rule_store_page.dart';

/// 源中心：规则仓库（扩展商店）、自定义视频源、粘贴/订阅导入网页解析规则，
/// 以及本地漫画(.cbz/.zip)与小说(.txt/.md)直读
class SourcesPage extends ConsumerStatefulWidget {
  const SourcesPage({super.key});

  @override
  ConsumerState<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends ConsumerState<SourcesPage> {
  final RuleRepoClient _client = RuleRepoClient();

  /// 各源最近一次测速结果（key 为源 ID）
  Map<String, SourceProbeResult> _probes = const {};
  bool _probing = false;

  Future<void> _openRuleStore() async {
    await Navigator.push(
      context,
      CupertinoPageRoute<void>(builder: (_) => const RuleStorePage()),
    );
  }

  Future<void> _probeAll() async {
    final list =
        ref.read(sourcesProvider).valueOrNull ?? const <SourceConfig>[];
    if (list.isEmpty) {
      _toast('还没有可测速的规则源');
      return;
    }
    setState(() => _probing = true);
    final results = await Future.wait(
      list.map((source) async {
        final result = await _client.probeSourceLatency(source);
        return MapEntry(source.id, result);
      }),
    );
    if (!mounted) return;
    setState(() {
      _probes = {for (final entry in results) entry.key: entry.value};
      _probing = false;
    });
  }

  Future<void> _confirmRemove(SourceConfig source) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('卸载规则源'),
        content: Text('确定要删除「${source.name}」吗？删除后可随时从规则仓库重新安装。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(sourcesProvider.notifier).remove(source);
    if (!mounted) return;
    setState(() => _probes = {..._probes}..remove(source.id));
    _toast('已删除「${source.name}」');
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
        // 书漫规则走独立入口与适配器，避免被误装成番剧网页解析规则
        if (BookRule.looksLikeBookRule(map)) continue;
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

  /// 书漫解析规则导入：支持单个 / 批量 JSON 粘贴（漫画与小说共用一套规则）
  Future<void> _importBookRulesDialog() async {
    final jsonCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入书漫解析规则'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: jsonCtrl,
              maxLines: 7,
              decoration: const InputDecoration(
                hintText: '粘贴单个书漫规则 JSON，或 JSON 数组批量导入\n'
                    '（支持 channel / searchList / chapterList / imageList / contentSelector）',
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
            onPressed: () {
              if (jsonCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('导入'),
          ),
        ],
      ),
    );
    final raw = jsonCtrl.text.trim();
    jsonCtrl.dispose();
    if (confirmed != true || !mounted) return;

    final result = await _importBookRuleJson(raw);
    if (!mounted) return;
    if (result.imported > 0) {
      _toast('已导入 ${result.imported} 条书漫解析规则');
    } else {
      _toast(result.error ?? '未找到可导入的书漫规则');
    }
  }

  Future<({int imported, String? error})> _importBookRuleJson(
      String raw) async {
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return (imported: 0, error: 'JSON 格式无效，请检查粘贴内容');
    }

    dynamic listSource = decoded;
    if (decoded is Map) {
      for (final key in const ['rules', 'data', 'list', 'items', 'sources']) {
        final value = decoded[key];
        if (value is List) {
          listSource = value;
          break;
        }
      }
      // 兼容 { name: "...", rule: { ... } } 包装
      final nested = decoded['rule'];
      if (listSource == decoded && nested is Map) {
        listSource = nested;
      }
    }
    final items = listSource is List ? listSource : [listSource];

    var imported = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item is! Map) continue;
      final map = <String, dynamic>{
        for (final entry in item.entries) entry.key.toString(): entry.value,
      };
      if (!BookRule.looksLikeBookRule(map)) continue;
      try {
        final rule = BookRule.fromJson(map);
        await ref.read(sourcesProvider.notifier).upsert(
              SourceConfig(
                id: 'book_${now}_$i',
                kind: SourceKind.bookRule,
                name: rule.name,
                channels: {rule.mediaChannel},
                configJson: jsonEncode({...map, 'name': rule.name}),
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

  /// 添加 Emby / Jellyfin 私有媒体库：支持直接填 API Key，
  /// 也可切换为用户名 + 密码一键登录换取 AccessToken
  Future<void> _addEmbySourceDialog() async {
    final nameCtrl = TextEditingController();
    final serverCtrl = TextEditingController();
    final keyCtrl = TextEditingController();
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    var serverType = EmbySourceConfig.serverTypeEmby;
    var useLogin = false;
    var busy = false;
    String? error;

    final config = await showDialog<SourceConfig>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          Future<void> save() async {
            final serverUrl =
                EmbySourceConfig.normalizeServerUrl(serverCtrl.text);
            if (serverUrl.isEmpty) {
              setLocal(() => error = '请填写服务器地址');
              return;
            }
            var apiKey = keyCtrl.text.trim();
            var userId = '';
            if (useLogin) {
              final username = userCtrl.text.trim();
              final password = passCtrl.text;
              if (username.isEmpty || password.isEmpty) {
                setLocal(() => error = '请填写用户名与密码');
                return;
              }
              setLocal(() {
                busy = true;
                error = null;
              });
              try {
                final auth = await EmbyAdapter.authenticateByName(
                  serverUrl: serverUrl,
                  username: username,
                  password: password,
                  serverType: serverType,
                );
                apiKey = auth.accessToken;
                userId = auth.userId;
              } catch (e) {
                setLocal(() {
                  busy = false;
                  error = '登录失败：$e';
                });
                return;
              }
            } else if (apiKey.isEmpty) {
              setLocal(() => error = '请填写 API Key，或切换为账号密码登录');
              return;
            }

            final now = DateTime.now().millisecondsSinceEpoch;
            final libraryName = nameCtrl.text.trim();
            final isJellyfin =
                serverType == EmbySourceConfig.serverTypeJellyfin;
            final source = SourceConfig(
              id: 'emby_$now',
              kind: SourceKind.emby,
              name: libraryName.isEmpty
                  ? (isJellyfin ? 'Jellyfin 媒体库' : 'Emby 媒体库')
                  : libraryName,
              channels: const {MediaChannel.video, MediaChannel.anime},
              configJson: jsonEncode(
                EmbySourceConfig(
                  serverUrl: serverUrl,
                  apiKey: apiKey,
                  userId: userId,
                  serverType: serverType,
                ).toJson(),
              ),
              updatedAtMs: now,
            );
            if (!ctx.mounted) return;
            Navigator.pop(ctx, source);
          }

          return AlertDialog(
            title: const Text('添加 Emby / Jellyfin'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: '名称（如：家庭影音库）',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: serverCtrl,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: '服务器地址（https://media.example.com）',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text(
                        '服务器类型',
                        style: TextStyle(
                          fontSize: 12,
                          color: OmniTheme.textSecondary,
                        ),
                      ),
                      ChoiceChip(
                        label: const Text('Emby'),
                        selected:
                            serverType == EmbySourceConfig.serverTypeEmby,
                        onSelected: busy
                            ? null
                            : (_) => setLocal(
                                  () => serverType =
                                      EmbySourceConfig.serverTypeEmby,
                                ),
                      ),
                      ChoiceChip(
                        label: const Text('Jellyfin'),
                        selected: serverType ==
                            EmbySourceConfig.serverTypeJellyfin,
                        onSelected: busy
                            ? null
                            : (_) => setLocal(
                                  () => serverType =
                                      EmbySourceConfig.serverTypeJellyfin,
                                ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '用账号密码登录获取 Token',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                      Switch(
                        value: useLogin,
                        onChanged: busy
                            ? null
                            : (value) => setLocal(() {
                                  useLogin = value;
                                  error = null;
                                }),
                      ),
                    ],
                  ),
                  if (!useLogin)
                    TextField(
                      controller: keyCtrl,
                      decoration: const InputDecoration(
                        labelText: 'API Key / AccessToken',
                      ),
                    )
                  else ...[
                    TextField(
                      controller: userCtrl,
                      decoration: const InputDecoration(labelText: '用户名'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: passCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: '密码'),
                    ),
                  ],
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      error!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: OmniTheme.danger,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: busy ? null : save,
                child: Text(busy ? '登录中…' : '保存'),
              ),
            ],
          );
        },
      ),
    );

    nameCtrl.dispose();
    serverCtrl.dispose();
    keyCtrl.dispose();
    userCtrl.dispose();
    passCtrl.dispose();

    if (config == null || !mounted) return;
    await ref.read(sourcesProvider.notifier).upsert(config);
    if (mounted) _toast('已添加私有媒体库「${config.name}」');
  }

  /// 添加 WebDAV / Alist 私有媒体库（可选 Basic Auth 与根目录）
  Future<void> _addWebDavSourceDialog() async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final rootCtrl = TextEditingController(text: '/');
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    String? error;

    final config = await showDialog<SourceConfig>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          void save() {
            final baseUrl = WebDavSourceConfig.normalizeBaseUrl(urlCtrl.text);
            if (baseUrl.isEmpty) {
              setLocal(() => error = '请填写 WebDAV 地址');
              return;
            }
            final now = DateTime.now().millisecondsSinceEpoch;
            final libraryName = nameCtrl.text.trim();
            Navigator.pop(
              ctx,
              SourceConfig(
                id: 'webdav_$now',
                kind: SourceKind.webdav,
                name: libraryName.isEmpty ? 'WebDAV 媒体库' : libraryName,
                channels: const {
                  MediaChannel.video,
                  MediaChannel.anime,
                  MediaChannel.comic,
                  MediaChannel.novel,
                },
                configJson: jsonEncode(
                  WebDavSourceConfig(
                    baseUrl: baseUrl,
                    username: userCtrl.text.trim(),
                    password: passCtrl.text,
                    rootPath:
                        WebDavSourceConfig.normalizeRootPath(rootCtrl.text),
                  ).toJson(),
                ),
                updatedAtMs: now,
              ),
            );
          }

          return AlertDialog(
            title: const Text('添加 WebDAV / Alist'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: '名称（如：家庭 NAS）',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: urlCtrl,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'WebDAV 地址（https://nas.example.com/dav）',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: rootCtrl,
                    decoration: const InputDecoration(
                      labelText: '根目录（默认 /）',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: userCtrl,
                    decoration: const InputDecoration(
                      labelText: '用户名（可选）',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: passCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: '密码（可选）',
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      error!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: OmniTheme.danger,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(onPressed: save, child: const Text('保存')),
            ],
          );
        },
      ),
    );

    nameCtrl.dispose();
    urlCtrl.dispose();
    rootCtrl.dispose();
    userCtrl.dispose();
    passCtrl.dispose();

    if (config == null || !mounted) return;
    await ref.read(sourcesProvider.notifier).upsert(config);
    if (mounted) _toast('已添加私有媒体库「${config.name}」');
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
      allowedExtensions: ['txt', 'md', 'epub'],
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

  Color _latencyColor(SourceProbeResult result) {
    final ms = result.latencyMs;
    if (!result.ok || ms == null) return OmniTheme.danger;
    if (ms <= 400) return OmniTheme.success;
    if (ms <= 2000) return OmniTheme.warning;
    return OmniTheme.danger;
  }

  String _latencyLabel(SourceProbeResult result) {
    final ms = result.latencyMs;
    if (!result.ok) return '超时';
    return ms == null ? '超时' : '${ms}ms';
  }

  @override
  Widget build(BuildContext context) {
    final sourcesAsync = ref.watch(sourcesProvider);
    final repoCount = ref.watch(omniSettingsProvider).ruleRepos.length;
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
              subtitle: '规则仓库 · 自定义视频源 · 本地漫画与小说',
            ),

            // 规则仓库入口
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
              child: GlassPressable(
                onTap: _openRuleStore,
                pressedScale: 0.985,
                child: GlassSurface(
                  borderRadius: 22,
                  blurSigma: 26,
                  opacity: 0.10,
                  borderOpacity: 0.22,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 15,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [OmniTheme.accent, OmniTheme.accentCyan],
                          ),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Icon(
                          CupertinoIcons.square_stack_3d_up_fill,
                          size: 21,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '规则仓库',
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              repoCount == 0
                                  ? '尚未订阅仓库 · 浏览并一键安装规则'
                                  : '已订阅 $repoCount 个仓库 · 一键安装 / 更新 / 卸载',
                              style: const TextStyle(
                                fontSize: 12,
                                color: OmniTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        CupertinoIcons.chevron_right,
                        size: 16,
                        color: OmniTheme.textTertiary,
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // 快捷操作玻璃按钮组
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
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
                    icon: CupertinoIcons.doc_text,
                    label: '+ 书漫解析规则',
                    color: const Color(0xFF5CE1E6),
                    onTap: _importBookRulesDialog,
                  ),
                  _QuickActionGlass(
                    icon: CupertinoIcons.play_rectangle,
                    label: '+ Emby / Jellyfin',
                    color: const Color(0xFF8B5CF6),
                    onTap: _addEmbySourceDialog,
                  ),
                  _QuickActionGlass(
                    icon: CupertinoIcons.cloud,
                    label: '+ WebDAV / Alist',
                    color: const Color(0xFF38BDF8),
                    onTap: _addWebDavSourceDialog,
                  ),
                  _QuickActionGlass(
                    icon: CupertinoIcons.collections,
                    label: '读本地漫画 (.cbz)',
                    color: const Color(0xFFFFCC5C),
                    onTap: _openLocalComic,
                  ),
                  _QuickActionGlass(
                    icon: CupertinoIcons.book,
                    label: '读本地小说 (.txt/.epub)',
                    color: const Color(0xFF4ADE80),
                    onTap: _openLocalNovel,
                  ),
                ],
              ),
            ),

            // 区块标题 + 一键测速
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 18, 10),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '已安装的规则源',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: OmniTheme.accentCyan,
                      ),
                    ),
                  ),
                  _ProbeButton(
                    busy: _probing,
                    onTap: _probing ? null : _probeAll,
                  ),
                ],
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
                        '还没有添加在线源：可在上方「规则仓库」浏览并一键安装，'
                        '或用快捷入口手动导入视频接口源与网页解析规则。',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.5,
                          color: OmniTheme.textSecondary,
                        ),
                      ),
                    );
                  }

                  return Column(
                    children: list.map((s) => _buildSourceRow(s)).toList(),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSourceRow(SourceConfig source) {
    final probe = _probes[source.id];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GlassSurface(
        borderRadius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    source.name,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          '${source.kind.label} · ${source.channels.map((c) => c.label).join(" / ")}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: OmniTheme.textSecondary,
                          ),
                        ),
                      ),
                      if (probe != null) ...[
                        const SizedBox(width: 8),
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: _latencyColor(probe),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _latencyLabel(probe),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: _latencyColor(probe),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            CupertinoSwitch(
              value: source.enabled,
              activeTrackColor: OmniTheme.accent,
              onChanged: (_) =>
                  ref.read(sourcesProvider.notifier).toggleEnabled(source),
            ),
            const SizedBox(width: 4),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _confirmRemove(source),
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Icon(
                  CupertinoIcons.delete,
                  size: 17,
                  color: OmniTheme.textTertiary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProbeButton extends StatelessWidget {
  final bool busy;
  final VoidCallback? onTap;

  const _ProbeButton({required this.busy, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GlassPressable(
      onTap: onTap,
      pressedScale: 0.94,
      child: GlassSurface(
        borderRadius: 14,
        blurSigma: 20,
        tintColor: OmniTheme.accentCyan,
        opacity: 0.09,
        borderOpacity: 0.20,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        shadows: const [],
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  valueColor:
                      AlwaysStoppedAnimation<Color>(OmniTheme.accentCyan),
                ),
              )
            else
              const Icon(
                CupertinoIcons.speedometer,
                size: 13,
                color: OmniTheme.accentCyan,
              ),
            const SizedBox(width: 5),
            Text(
              busy ? '测速中' : '一键测速',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: OmniTheme.accentCyan,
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
