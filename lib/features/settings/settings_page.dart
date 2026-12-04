import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/app_update_service.dart';
import '../../core/services/cloud_sync_service.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import '../shell/app_lock_screen.dart';

/// 全局设置页：分组卡片 + CupertinoSwitch + 本机 API Key 配置
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  void _toast(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _editTextSetting(
    BuildContext context, {
    required String title,
    required String hint,
    required String initialValue,
    bool obscure = false,
    required Future<void> Function(String value) onSave,
  }) async {
    final ctrl = TextEditingController(text: initialValue);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          obscureText: obscure,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (saved != null) {
      await onSave(saved);
    }
  }

  Future<void> _runCloudSync(
    BuildContext context,
    WidgetRef ref, {
    required bool push,
  }) async {
    final settings = ref.read(omniSettingsProvider);
    if (settings.syncGistToken.trim().isEmpty) {
      _toast(context, '请先填写 GitHub Token（仅需 gist 权限）');
      return;
    }
    if (!push && settings.syncGistId.trim().isEmpty) {
      _toast(context, '请先填写 Gist ID，或先执行一次云端备份');
      return;
    }

    _toast(context, push ? '正在备份到云端…' : '正在从云端恢复合并…');
    final service = CloudSyncService.instance;
    if (push) {
      final payload = await service.exportLocalPayload(settings: settings);
      final result = await service.pushToGist(
        token: settings.syncGistToken,
        gistId: settings.syncGistId,
        payload: payload,
      );
      if (!context.mounted) return;
      if (result.success &&
          settings.syncGistId.trim().isEmpty &&
          (result.resolvedGistId ?? '').isNotEmpty) {
        await ref.read(omniSettingsProvider.notifier).update(
              (s) => s.copyWith(syncGistId: result.resolvedGistId),
            );
      }
      if (!context.mounted) return;
      _toast(context, result.message);
      return;
    }

    final result = await service.pullFromGist(
      token: settings.syncGistToken,
      gistId: settings.syncGistId,
    );
    if (!context.mounted) return;
    if (result.success) {
      // 云端可能带来新的规则仓库 / 超分档位，重新载入本机设置以刷新界面
      final latest = await ref.read(settingsRepositoryProvider).load();
      if (!context.mounted) return;
      await ref.read(omniSettingsProvider.notifier).update((_) => latest);
    }
    if (!context.mounted) return;
    _toast(context, result.message);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(omniSettingsProvider);
    final isWide = MediaQuery.sizeOf(context).width >= 600;

    return GlassBackdrop(
      child: SafeArea(
        bottom: false,
        child: ListView(
          physics: OmniTheme.iosScrollPhysics,
          padding: EdgeInsets.fromLTRB(0, 0, 0, isWide ? 32 : 112),
          children: [
            const GlassPageHeader(
              title: '设置',
              subtitle: '偏好设置 · 凭证仅存本机',
            ),
            _GlassSettingsGroup(
              title: '元数据与弹幕凭证',
              children: [
                _GlassSettingRow(
                  icon: CupertinoIcons.film,
                  iconColor: const Color(0xFF5AC8FA),
                  title: 'TMDB API Read Token',
                  subtitle:
                      settings.tmdbReadToken.isEmpty ? '未配置（点击填写）' : '已配置',
                  onTap: () => _editTextSetting(
                    context,
                    title: '配置 TMDB Read Token',
                    hint: '输入 TMDB v4 Bearer Token',
                    initialValue: settings.tmdbReadToken,
                    obscure: true,
                    onSave: (v) => ref
                        .read(omniSettingsProvider.notifier)
                        .update((s) => s.copyWith(tmdbReadToken: v)),
                  ),
                ),
                _GlassSettingRow(
                  icon: CupertinoIcons.chat_bubble_2,
                  iconColor: const Color(0xFFFF6BA9),
                  title: '弹弹Play AppId',
                  subtitle:
                      settings.dandanAppId.isEmpty ? '未配置（开启弹幕匹配服务）' : '已配置',
                  onTap: () => _editTextSetting(
                    context,
                    title: '配置弹弹Play AppId',
                    hint: '输入弹弹Play AppId',
                    initialValue: settings.dandanAppId,
                    onSave: (v) => ref
                        .read(omniSettingsProvider.notifier)
                        .update((s) => s.copyWith(dandanAppId: v)),
                  ),
                ),
                _GlassSettingRow(
                  icon: CupertinoIcons.lock,
                  iconColor: const Color(0xFFFF9F0A),
                  title: '弹弹Play AppSecret',
                  subtitle:
                      settings.dandanAppSecret.isEmpty ? '未配置（仅存本机）' : '已配置',
                  onTap: () => _editTextSetting(
                    context,
                    title: '配置弹弹Play AppSecret',
                    hint: '输入弹弹Play AppSecret',
                    initialValue: settings.dandanAppSecret,
                    obscure: true,
                    onSave: (v) => ref
                        .read(omniSettingsProvider.notifier)
                        .update((s) => s.copyWith(dandanAppSecret: v)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _GlassSettingsGroup(
              title: '播放与画质增强',
              children: [
                _GlassSettingRow(
                  icon: CupertinoIcons.wand_stars,
                  iconColor: OmniTheme.accentCyan,
                  title: 'Anime4K 实时动漫超分',
                  subtitle: switch (settings.anime4kMode) {
                    'fast' => '效率优先（Mode A Fast）',
                    'hq' => '极致画质（Mode A+A HQ）',
                    _ => '关闭',
                  },
                  trailing: CupertinoSlidingSegmentedControl<String>(
                    groupValue: settings.anime4kMode,
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    thumbColor: OmniTheme.accent.withValues(alpha: 0.85),
                    children: const {
                      'off': Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: Text('关', style: TextStyle(fontSize: 12)),
                      ),
                      'fast': Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: Text('效率', style: TextStyle(fontSize: 12)),
                      ),
                      'hq': Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: Text('画质', style: TextStyle(fontSize: 12)),
                      ),
                    },
                    onValueChanged: (v) {
                      if (v != null) {
                        ref
                            .read(omniSettingsProvider.notifier)
                            .update((s) => s.copyWith(anime4kMode: v));
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _GlassSettingsGroup(
              title: 'AI 双语字幕接口',
              children: [
                _GlassSettingRow(
                  icon: CupertinoIcons.link,
                  iconColor: const Color(0xFF64D2FF),
                  title: '接口地址',
                  subtitle: settings.aiApiBaseUrl.isEmpty
                      ? '未配置（OpenAI 兼容 Chat API）'
                      : settings.aiApiBaseUrl,
                  onTap: () => _editTextSetting(
                    context,
                    title: '配置 AI 字幕接口地址',
                    hint: '例如 https://api.example.com/v1',
                    initialValue: settings.aiApiBaseUrl,
                    onSave: (v) => ref
                        .read(omniSettingsProvider.notifier)
                        .update((s) => s.copyWith(aiApiBaseUrl: v)),
                  ),
                ),
                _GlassSettingRow(
                  icon: CupertinoIcons.lock,
                  iconColor: const Color(0xFFFFD60A),
                  title: 'API Key',
                  subtitle: settings.aiApiKey.isEmpty ? '未配置（仅存本机）' : '已配置',
                  onTap: () => _editTextSetting(
                    context,
                    title: '配置 AI 字幕 API Key',
                    hint: '输入 API Key',
                    initialValue: settings.aiApiKey,
                    obscure: true,
                    onSave: (v) => ref
                        .read(omniSettingsProvider.notifier)
                        .update((s) => s.copyWith(aiApiKey: v)),
                  ),
                ),
                _GlassSettingRow(
                  icon: CupertinoIcons.settings,
                  iconColor: const Color(0xFFBF5AF2),
                  title: '模型',
                  subtitle: settings.aiModel.isEmpty
                      ? 'gpt-4o-mini'
                      : settings.aiModel,
                  onTap: () => _editTextSetting(
                    context,
                    title: '配置翻译模型',
                    hint: '例如 gpt-4o-mini',
                    initialValue: settings.aiModel,
                    onSave: (v) => ref
                        .read(omniSettingsProvider.notifier)
                        .update(
                          (s) => s.copyWith(
                            aiModel: v.isEmpty ? 'gpt-4o-mini' : v,
                          ),
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _GlassSettingsGroup(
              title: '多端云同步',
              children: [
                _GlassSettingRow(
                  icon: CupertinoIcons.cloud_upload,
                  iconColor: OmniTheme.accentCyan,
                  title: 'GitHub Token',
                  subtitle: settings.syncGistToken.isEmpty
                      ? '未配置（仅需 gist 权限）'
                      : '已配置（仅存本机）',
                  onTap: () => _editTextSetting(
                    context,
                    title: '配置 GitHub Token',
                    hint: '输入仅含 gist 权限的 Token',
                    initialValue: settings.syncGistToken,
                    obscure: true,
                    onSave: (v) => ref
                        .read(omniSettingsProvider.notifier)
                        .update((s) => s.copyWith(syncGistToken: v)),
                  ),
                ),
                _GlassSettingRow(
                  icon: CupertinoIcons.number,
                  iconColor: const Color(0xFF64D2FF),
                  title: 'Gist ID',
                  subtitle: settings.syncGistId.isEmpty
                      ? '首次备份后自动生成'
                      : settings.syncGistId,
                  onTap: () => _editTextSetting(
                    context,
                    title: '配置 Gist ID',
                    hint: '留空则新建私有 Gist',
                    initialValue: settings.syncGistId,
                    onSave: (v) => ref
                        .read(omniSettingsProvider.notifier)
                        .update((s) => s.copyWith(syncGistId: v)),
                  ),
                ),
                _GlassSettingRow(
                  icon: CupertinoIcons.arrow_up_doc,
                  iconColor: OmniTheme.accent,
                  title: '立即备份到云端',
                  subtitle: '作品、进度、源与偏好打包为安全载荷',
                  onTap: () => _runCloudSync(context, ref, push: true),
                ),
                _GlassSettingRow(
                  icon: CupertinoIcons.arrow_down_doc,
                  iconColor: OmniTheme.success,
                  title: '从云端恢复合并',
                  subtitle: '按时间戳合并到本机，不覆盖较新的记录',
                  onTap: () => _runCloudSync(context, ref, push: false),
                ),
                const _GlassSettingRow(
                  icon: CupertinoIcons.shield_lefthalf_fill,
                  iconColor: OmniTheme.textSecondary,
                  title: '同步范围',
                  subtitle: 'Token 仅存本机，同步内容自动排除所有 API 凭证与 Cookie',
                ),
              ],
            ),
            const SizedBox(height: 18),
            _GlassSettingsGroup(
              title: '隐私与安全',
              children: [
                _GlassSettingRow(
                  icon: CupertinoIcons.lock_shield,
                  iconColor: OmniTheme.success,
                  title: '应用数字密码锁',
                  subtitle: '切后台自动启用隐私遮罩',
                  trailing: CupertinoSwitch(
                    value: settings.appLockEnabled,
                    activeTrackColor: OmniTheme.accent,
                    onChanged: (enabled) async {
                      if (enabled) {
                        final hash =
                            await AppLockScreen.showSetupPinDialog(context);
                        if (hash != null) {
                          await ref.read(omniSettingsProvider.notifier).update(
                                (s) => s.copyWith(
                                  appLockEnabled: true,
                                  appLockPinHash: hash,
                                ),
                              );
                        }
                      } else {
                        await ref
                            .read(omniSettingsProvider.notifier)
                            .update((s) => s.copyWith(appLockEnabled: false));
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _GlassSettingsGroup(
              title: '关于与更新',
              children: [
                _GlassSettingRow(
                  icon: CupertinoIcons.arrow_up_circle,
                  iconColor: OmniTheme.accent,
                  title: '检查新版本',
                  subtitle:
                      'OmniVerse v$kAppVersion (build $kAppBuildNumber) · dev.omniverse.hub',
                  onTap: () async {
                    final res = await AppUpdateService.checkForUpdate(
                      feedUrl: settings.updateFeedUrl,
                    );
                    if (!context.mounted) return;
                    if (res.hasUpdate && res.release != null) {
                      await AppUpdateService.showUpdateDialog(
                        context,
                        release: res.release!,
                        feedUrl: settings.updateFeedUrl,
                      );
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(res.error ?? '当前已是最新版本 v$kAppVersion'),
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _GlassSettingsGroup extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _GlassSettingsGroup({
    required this.title,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 8),
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: OmniTheme.accentCyan,
              ),
            ),
          ),
          GlassSurface(
            borderRadius: 22,
            blurSigma: 22,
            opacity: 0.11,
            borderOpacity: 0.18,
            child: Column(
              children: List.generate(children.length, (i) {
                return Column(
                  children: [
                    children[i],
                    if (i < children.length - 1)
                      Divider(
                        height: 1,
                        indent: 58,
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                  ],
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}

class _GlassSettingRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _GlassSettingRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.20),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: iconColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: OmniTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null)
            trailing!
          else if (onTap != null)
            const Icon(
              CupertinoIcons.chevron_right,
              size: 16,
              color: OmniTheme.textTertiary,
            ),
        ],
      ),
    );

    if (onTap == null) return row;
    return GlassPressable(onTap: onTap, pressedScale: 0.985, child: row);
  }
}
