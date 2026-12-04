import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/source_config.dart';
import '../../core/providers/app_providers.dart';
import '../../core/sources/store/rule_repo_client.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';

/// 规则仓库（扩展商店）：订阅仓库、搜索规则、一键安装 / 更新 / 卸载
class RuleStorePage extends ConsumerStatefulWidget {
  const RuleStorePage({super.key});

  @override
  ConsumerState<RuleStorePage> createState() => _RuleStorePageState();
}

class _RuleStorePageState extends ConsumerState<RuleStorePage> {
  final RuleRepoClient _client = RuleRepoClient();
  final TextEditingController _searchCtrl = TextEditingController();

  /// 当前正在浏览的仓库索引地址
  String? _activeRepo;
  bool _loading = false;
  String? _error;
  List<RuleRepoEntry> _entries = const [];

  /// 正在安装 / 更新的规则名
  final Set<String> _busy = <String>{};

  String _query = '';

  @override
  void initState() {
    super.initState();
    final repos = ref.read(omniSettingsProvider).ruleRepos;
    if (repos.isNotEmpty) {
      // 首帧之后再拉取，避免在 initState 里触发 setState
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load(repos.first);
      });
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<String> get _repos => ref.read(omniSettingsProvider).ruleRepos;

  List<SourceConfig> get _installed =>
      ref.read(sourcesProvider).valueOrNull ?? const <SourceConfig>[];

  Future<void> _load(String repoUrl) async {
    setState(() {
      _activeRepo = repoUrl;
      _loading = true;
      _error = null;
    });
    try {
      final entries = await _client.fetchIndex(repoUrl);
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _entries = const [];
        _loading = false;
        _error = '仓库加载失败，请检查地址是否可访问且为合法 JSON';
      });
    }
  }

  Future<void> _addRepoDialog() async {
    final ctrl = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加规则仓库'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'https://example.com/rules/index.json',
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              '支持标准规则目录索引地址（目录会自动补全 index.json），'
              '也支持单文件规则合集 JSON 地址。',
              style: TextStyle(fontSize: 12, color: OmniTheme.textSecondary),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (url == null || url.isEmpty || !mounted) return;

    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      _toast('请填写合法的 http(s) 仓库地址');
      return;
    }

    final normalized = RuleRepoClient.normalizeIndexUrl(url);
    if (_repos.contains(normalized)) {
      _toast('该仓库已在订阅列表中');
      await _load(normalized);
      return;
    }
    final next = [..._repos, normalized];
    await ref
        .read(omniSettingsProvider.notifier)
        .update((s) => s.copyWith(ruleRepos: next));
    if (!mounted) return;
    await _load(normalized);
  }

  Future<void> _removeRepo(String repoUrl) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('取消订阅仓库'),
        content: const Text('仅会移除该仓库订阅，本地已安装的规则不会受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final next = _repos.where((url) => url != repoUrl).toList();
    await ref
        .read(omniSettingsProvider.notifier)
        .update((s) => s.copyWith(ruleRepos: next));
    if (!mounted) return;
    setState(() {
      _entries = const [];
      _activeRepo = null;
      _error = null;
    });
    if (next.isNotEmpty) {
      await _load(next.first);
    }
  }

  Future<void> _install(RuleRepoEntry entry, {bool silent = false}) async {
    if (_busy.contains(entry.name)) return;
    final existing = _client.findInstalled(entry.name, _installed);
    setState(() => _busy.add(entry.name));
    try {
      final config = await _client.installEntry(
        entry,
        existing: existing,
        repoUrl: _activeRepo,
      );
      await ref.read(sourcesProvider.notifier).upsert(config);
      if (!mounted) return;
      if (!silent) {
        _toast(existing == null ? '已安装「${entry.name}」' : '已更新「${entry.name}」');
      }
    } catch (e) {
      if (!mounted) return;
      _toast('安装失败：${_friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _busy.remove(entry.name));
    }
  }

  Future<void> _updateAll() async {
    final pending = _entries.where(
      (entry) =>
          _client.computeInstallState(entry, _installed) ==
          RuleInstallState.updateAvailable,
    );
    if (pending.isEmpty) return;
    final targets = pending.toList();
    for (final entry in targets) {
      await _install(entry, silent: true);
    }
    if (!mounted) return;
    _toast('已更新 ${targets.length} 条规则');
  }

  Future<void> _uninstall(RuleRepoEntry entry) async {
    final existing = _client.findInstalled(entry.name, _installed);
    if (existing == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('卸载规则'),
        content: Text('确定要卸载「${entry.name}」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('卸载'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(sourcesProvider.notifier).remove(existing);
    if (!mounted) return;
    _toast('已卸载「${entry.name}」');
  }

  String _friendlyError(Object error) {
    if (error is FormatException) return error.message;
    return '网络请求失败或返回内容无法解析';
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  String _repoLabel(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    final host = uri.host.isEmpty ? url : uri.host;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final tail = segments.isNotEmpty && segments.last != 'index.json'
        ? ' / ${segments.last}'
        : '';
    return '$host$tail';
  }

  @override
  Widget build(BuildContext context) {
    // 仓库订阅数量与已安装列表变化时实时刷新
    ref.watch(omniSettingsProvider);
    final sourcesAsync = ref.watch(sourcesProvider);
    final installed = sourcesAsync.valueOrNull ?? const <SourceConfig>[];

    return GlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(
            children: [
              GlassPageHeader(
                title: '规则仓库',
                subtitle: '订阅仓库 · 一键安装 / 更新 / 卸载',
                actions: [
                  GlassIconButton(
                    icon: CupertinoIcons.add,
                    tooltip: '添加规则仓库',
                    onTap: _addRepoDialog,
                  ),
                  if (_activeRepo != null)
                    GlassIconButton(
                      icon: CupertinoIcons.delete,
                      tooltip: '取消订阅当前仓库',
                      onTap: () => _removeRepo(_activeRepo!),
                    ),
                ],
              ),
              if (_repos.isNotEmpty) _buildRepoChips(),
              if (_activeRepo != null) _buildSearchBar(),
              Expanded(child: _buildBody(installed)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRepoChips() {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: OmniTheme.iosScrollPhysics,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
        itemCount: _repos.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final url = _repos[index];
          final active = url == _activeRepo;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (!active) _load(url);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: active
                    ? OmniTheme.accent.withValues(alpha: 0.24)
                    : Colors.white.withValues(alpha: 0.06),
                border: Border.all(
                  color: active
                      ? OmniTheme.accentCyan.withValues(alpha: 0.55)
                      : Colors.white.withValues(alpha: 0.14),
                  width: 0.8,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.folder,
                    size: 12,
                    color: active
                        ? OmniTheme.accentCyan
                        : OmniTheme.textSecondary,
                  ),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(
                      _repoLabel(url),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: active
                            ? OmniTheme.textPrimary
                            : OmniTheme.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSearchBar() {
    final updatable = _entries.where(
      (entry) =>
          _client.computeInstallState(entry, _installed) ==
          RuleInstallState.updateAvailable,
    ).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _searchCtrl,
              onChanged: (value) => setState(() => _query = value.trim()),
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: '搜索规则名称或作者',
                hintStyle: const TextStyle(
                  fontSize: 13,
                  color: OmniTheme.textTertiary,
                ),
                prefixIcon: const Icon(
                  CupertinoIcons.search,
                  size: 15,
                  color: OmniTheme.textTertiary,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 11),
              ),
            ),
          ),
          if (updatable > 0) ...[
            const SizedBox(width: 10),
            GlassPressable(
              onTap: _updateAll,
              pressedScale: 0.94,
              child: GlassSurface(
                borderRadius: 14,
                blurSigma: 20,
                tintColor: OmniTheme.accentCyan,
                opacity: 0.10,
                borderOpacity: 0.22,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                shadows: const [],
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      CupertinoIcons.arrow_down_circle,
                      size: 13,
                      color: OmniTheme.accentCyan,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '全部更新 ($updatable)',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: OmniTheme.accentCyan,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBody(List<SourceConfig> installed) {
    if (_repos.isEmpty) {
      return _buildEmptyGuide();
    }
    if (_loading) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: GlassSurface(
            borderRadius: 20,
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  CupertinoIcons.exclamationmark_triangle,
                  size: 28,
                  color: OmniTheme.warning,
                ),
                const SizedBox(height: 10),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    color: OmniTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: () {
                    final repo = _activeRepo;
                    if (repo != null) _load(repo);
                  },
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final keyword = _query.toLowerCase();
    final visible = _entries.where((entry) {
      if (keyword.isEmpty) return true;
      return entry.name.toLowerCase().contains(keyword) ||
          (entry.author ?? '').toLowerCase().contains(keyword) ||
          (entry.description ?? '').toLowerCase().contains(keyword);
    }).toList();

    if (visible.isEmpty) {
      return Center(
        child: Text(
          _entries.isEmpty ? '该仓库暂无可用规则' : '没有匹配的规则',
          style: const TextStyle(
            fontSize: 13,
            color: OmniTheme.textSecondary,
          ),
        ),
      );
    }

    return ListView.builder(
      physics: OmniTheme.iosScrollPhysics,
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 28),
      itemCount: visible.length,
      itemBuilder: (context, index) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _buildEntryCard(visible[index], installed),
        );
      },
    );
  }

  Widget _buildEmptyGuide() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: GlassSurface(
          borderRadius: 24,
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [OmniTheme.accent, OmniTheme.accentCyan],
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  CupertinoIcons.square_stack_3d_up_fill,
                  size: 26,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                '还没有订阅任何规则仓库',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              const Text(
                '支持添加标准规则目录索引地址（index.json），'
                '或单文件规则合集 JSON 地址。订阅后可浏览仓库内全部规则，'
                '并一键安装、更新或卸载。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.55,
                  color: OmniTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _addRepoDialog,
                icon: const Icon(CupertinoIcons.add, size: 15),
                label: const Text('添加规则仓库'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEntryCard(RuleRepoEntry entry, List<SourceConfig> installed) {
    final state = _client.computeInstallState(entry, installed);
    final busy = _busy.contains(entry.name);
    final tags = <String>[
      if ((entry.author ?? '').isNotEmpty) entry.author!,
      entry.channels.map((c) => c.label).join(' / '),
      if ((entry.lastUpdate ?? '').isNotEmpty) entry.lastUpdate!,
    ].where((t) => t.isNotEmpty).toList();

    return GlassSurface(
      borderRadius: 18,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                      child: Text(
                        'v${entry.version}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: OmniTheme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (entry.description != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    entry.description!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: OmniTheme.textSecondary,
                    ),
                  ),
                ],
                if (tags.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    tags.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      color: OmniTheme.textTertiary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          _EntryActionButton(
            state: state,
            busy: busy,
            onInstall: () => _install(entry),
            onUninstall: () => _uninstall(entry),
          ),
        ],
      ),
    );
  }
}

/// 列表项右侧的安装 / 更新 / 已安装（点按卸载）按钮
class _EntryActionButton extends StatelessWidget {
  final RuleInstallState state;
  final bool busy;
  final VoidCallback onInstall;
  final VoidCallback onUninstall;

  const _EntryActionButton({
    required this.state,
    required this.busy,
    required this.onInstall,
    required this.onUninstall,
  });

  @override
  Widget build(BuildContext context) {
    if (busy) {
      return const SizedBox(
        width: 62,
        height: 30,
        child: Center(
          child: SizedBox(
            width: 15,
            height: 15,
            child: CircularProgressIndicator(strokeWidth: 1.8),
          ),
        ),
      );
    }

    final (label, color, filled) = switch (state) {
      RuleInstallState.notInstalled => ('安装', OmniTheme.accent, true),
      RuleInstallState.updateAvailable => ('更新', OmniTheme.accentCyan, true),
      RuleInstallState.installed => ('已安装', OmniTheme.textSecondary, false),
    };

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: state == RuleInstallState.installed ? onUninstall : onInstall,
      child: Container(
        constraints: const BoxConstraints(minWidth: 62),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: filled
              ? color.withValues(alpha: 0.22)
              : Colors.white.withValues(alpha: 0.05),
          border: Border.all(
            color: filled
                ? color.withValues(alpha: 0.55)
                : Colors.white.withValues(alpha: 0.14),
            width: 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: filled ? color : OmniTheme.textSecondary,
          ),
        ),
      ),
    );
  }
}
