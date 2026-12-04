import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/models/source_config.dart';
import '../../core/services/m3u8_downloader_service.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import '../player/native_player_page.dart';

/// 离线缓存中心：下载任务进度、暂停/取消/重试、离线播放与磁盘清理
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  final M3u8DownloaderService _service = M3u8DownloaderService.instance;
  final Map<String, Future<int>> _sizeFutures = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onTasksChanged);
    _load();
  }

  Future<void> _load() async {
    await _service.ensureLoaded();
    if (!mounted) return;
    setState(() => _loading = false);
  }

  void _onTasksChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _service.removeListener(_onTasksChanged);
    super.dispose();
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _openLinkDialog() async {
    final urlCtrl = TextEditingController();
    final titleCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('缓存 M3U8 链接'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: urlCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                hintText: '粘贴明文 .m3u8 直链',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: titleCtrl,
              decoration: const InputDecoration(
                hintText: '标题（可选）',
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
            child: const Text('开始缓存'),
          ),
        ],
      ),
    );
    final url = urlCtrl.text.trim();
    final title = titleCtrl.text.trim();
    urlCtrl.dispose();
    titleCtrl.dispose();
    if (confirmed != true || url.isEmpty || !mounted) return;

    try {
      await _service.enqueue(
        streamUrl: url,
        title: title.isEmpty ? 'M3U8 离线视频' : title,
      );
      if (!mounted) return;
      _toast('已加入缓存队列');
    } catch (e) {
      if (!mounted) return;
      _toast(e.toString());
    }
  }

  Future<void> _playOffline(DownloadRecord record) async {
    final path = await _service.localPlaylistPath(record);
    if (!mounted) return;
    if (path == null) {
      _toast('离线清单不存在，请重新缓存');
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NativePlayerPage(
          workId: record.workId,
          title: record.episodeLabel == null
              ? record.title
              : '${record.title} · ${record.episodeLabel}',
          streamUrl: Uri.file(path).toString(),
        ),
      ),
    );
  }

  Future<void> _delete(DownloadRecord record) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除离线缓存'),
        content: Text('确定删除「${record.title}」的本地文件？'),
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
    if (confirmed != true) return;
    await _service.delete(record.id);
  }

  String _statusLabel(DownloadRecord record) {
    return switch (record.status) {
      'queued' => '排队中',
      'downloading' => '下载中',
      'paused' => '已暂停',
      'completed' => '已完成',
      'failed' => '失败',
      'cancelled' => '已取消',
      _ => record.status,
    };
  }

  Color _statusColor(DownloadRecord record) {
    return switch (record.status) {
      'completed' => OmniTheme.success,
      'failed' => OmniTheme.danger,
      'paused' => OmniTheme.warning,
      'cancelled' => OmniTheme.textTertiary,
      _ => OmniTheme.accentCyan,
    };
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final tasks = _service.tasks;
    final isWide = MediaQuery.sizeOf(context).width >= 600;

    return GlassBackdrop(
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            GlassPageHeader(
              title: '离线缓存',
              subtitle: '明文 M3U8 分片缓存 · 自动拒绝受保护加密流',
              actions: [
                GlassPressable(
                  onTap: _openLinkDialog,
                  pressedScale: 0.94,
                  child: GlassSurface(
                    borderRadius: 18,
                    blurSigma: 20,
                    opacity: 0.09,
                    borderOpacity: 0.20,
                    shadows: const [],
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.add,
                          size: 15,
                          color: OmniTheme.accentCyan,
                        ),
                        SizedBox(width: 4),
                        Text(
                          '链接缓存',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CupertinoActivityIndicator(radius: 12),
                    )
                  : tasks.isEmpty
                      ? _buildEmptyState(isWide)
                      : ListView.separated(
                          physics: OmniTheme.iosScrollPhysics,
                          padding: EdgeInsets.fromLTRB(
                            18,
                            4,
                            18,
                            isWide ? 32 : 112,
                          ),
                          itemCount: tasks.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 12),
                          itemBuilder: (context, index) =>
                              _buildTaskCard(tasks[index]),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(bool isWide) {
    return Center(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, 0, 24, isWide ? 24 : 96),
        child: GlassSurface(
          borderRadius: 26,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 34),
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
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              const Text(
                '点击右上角「+」粘贴明文 .m3u8 直链，或在播放器点「缓存本集」一键离线',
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

  Widget _buildTaskCard(DownloadRecord record) {
    final completed = record.status == 'completed';
    final active = record.isActive;
    final failed = record.isFailed;

    return GlassSurface(
      borderRadius: 22,
      blurSigma: 22,
      opacity: 0.10,
      borderOpacity: 0.16,
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: OmniTheme.accentCyan.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  completed
                      ? CupertinoIcons.checkmark_seal_fill
                      : CupertinoIcons.film,
                  size: 19,
                  color: completed
                      ? OmniTheme.success
                      : OmniTheme.accentCyan,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      record.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        if ((record.episodeLabel ?? '').isNotEmpty)
                          record.episodeLabel!,
                        _statusLabel(record),
                        if (completed)
                          '${record.completedUnits} 个分片'
                        else
                          '${record.completedUnits}/${record.totalUnits} 个分片',
                      ].join(' · '),
                      style: TextStyle(
                        fontSize: 12,
                        color: _statusColor(record),
                      ),
                    ),
                  ],
                ),
              ),
              _buildActions(record),
            ],
          ),
          if (!completed) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                minHeight: 6,
                value: record.totalUnits > 0 ? record.progress : null,
                backgroundColor: Colors.white.withValues(alpha: 0.08),
                valueColor: AlwaysStoppedAnimation<Color>(
                  failed ? OmniTheme.danger : OmniTheme.accentCyan,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  '${(record.progress * 100).toStringAsFixed(0)}%',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: OmniTheme.textSecondary,
                  ),
                ),
                const Spacer(),
                if ((record.errorMessage ?? '').isNotEmpty)
                  Flexible(
                    child: Text(
                      record.errorMessage!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: OmniTheme.danger,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (completed) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                FutureBuilder<int>(
                  future: _sizeFutures.putIfAbsent(
                    record.id,
                    () => M3u8DownloaderService.directorySize(record.localPath),
                  ),
                  builder: (context, snapshot) {
                    final size = snapshot.data ?? 0;
                    return Text(
                      '本地占用 ${_formatBytes(size)}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: OmniTheme.textSecondary,
                      ),
                    );
                  },
                ),
                const Spacer(),
                _buildTextAction(
                  icon: CupertinoIcons.play_circle,
                  label: '离线播放',
                  color: OmniTheme.accentCyan,
                  onTap: () => _playOffline(record),
                ),
              ],
            ),
          ],
          if (active) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Spacer(),
                if (record.status == 'paused')
                  _buildTextAction(
                    icon: CupertinoIcons.play_fill,
                    label: '继续',
                    color: OmniTheme.success,
                    onTap: () => _service.resume(record.id),
                  )
                else
                  _buildTextAction(
                    icon: CupertinoIcons.pause_fill,
                    label: '暂停',
                    color: OmniTheme.warning,
                    onTap: () => _service.pause(record.id),
                  ),
                _buildTextAction(
                  icon: CupertinoIcons.xmark_circle,
                  label: '取消',
                  color: OmniTheme.textSecondary,
                  onTap: () => _service.cancel(record.id),
                ),
              ],
            ),
          ],
          if (failed) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Spacer(),
                _buildTextAction(
                  icon: CupertinoIcons.refresh,
                  label: '重试',
                  color: OmniTheme.accentCyan,
                  onTap: () => _service.retry(record.id),
                ),
                _buildTextAction(
                  icon: CupertinoIcons.trash,
                  label: '删除',
                  color: OmniTheme.danger,
                  onTap: () => _delete(record),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActions(DownloadRecord record) {
    if (record.status == 'completed') {
      return IconButton(
        tooltip: '删除缓存',
        onPressed: () => _delete(record),
        icon: const Icon(
          CupertinoIcons.trash,
          size: 18,
          color: OmniTheme.textSecondary,
        ),
      );
    }
    if (record.isFailed) {
      return IconButton(
        tooltip: '删除缓存',
        onPressed: () => _delete(record),
        icon: const Icon(
          CupertinoIcons.trash,
          size: 18,
          color: OmniTheme.textSecondary,
        ),
      );
    }
    return IconButton(
      tooltip: '删除任务',
      onPressed: () => _delete(record),
      icon: const Icon(
        CupertinoIcons.xmark,
        size: 18,
        color: OmniTheme.textSecondary,
      ),
    );
  }

  Widget _buildTextAction({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GlassPressable(
      onTap: onTap,
      pressedScale: 0.94,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
