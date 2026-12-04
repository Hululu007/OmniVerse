import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/models/media_channel.dart';
import '../../core/models/source_config.dart';
import '../../core/sources/source_adapter.dart';
import '../../core/sources/source_registry.dart';
import '../../core/theme/omni_theme.dart';

/// 换源抽屉选择结果
class SourceSwitchSelection {
  final SourceConfig config;
  final SearchHit hit;

  const SourceSwitchSelection(this.config, this.hit);
}

/// 书漫通用换源抽屉：聚合搜索已启用源并按作品名展示
class SourceSwitchSheet extends StatefulWidget {
  final String keyword;
  final MediaChannel channel;
  final List<SourceConfig> configs;

  const SourceSwitchSheet({
    super.key,
    required this.keyword,
    required this.channel,
    required this.configs,
  });

  @override
  State<SourceSwitchSheet> createState() => _SourceSwitchSheetState();
}

class _SourceSwitchSheetState extends State<SourceSwitchSheet> {
  late final Future<List<SearchHit>> _future;

  @override
  void initState() {
    super.initState();
    _future = SourceRegistry.aggregateSearch(
      configs: widget.configs,
      keyword: widget.keyword,
      channel: widget.channel,
    );
  }

  @override
  Widget build(BuildContext context) {
    final configById = {
      for (final config in widget.configs) config.id: config,
    };
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.62,
        child: Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.swap_horiz_rounded,
                    size: 19,
                    color: OmniTheme.accentCyan,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    widget.channel == MediaChannel.novel
                        ? '切换到其他小说源'
                        : '切换到其他书漫源',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<List<SearchHit>>(
                future: _future,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(
                      child: CupertinoActivityIndicator(radius: 12),
                    );
                  }
                  final hits = snapshot.data ?? const <SearchHit>[];
                  if (hits.isEmpty) {
                    return const Center(
                      child: Text(
                        '其他源暂未搜索到该作品',
                        style: TextStyle(color: OmniTheme.textSecondary),
                      ),
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
                    itemCount: hits.length,
                    separatorBuilder: (_, __) =>
                        Divider(color: Colors.white.withValues(alpha: 0.06)),
                    itemBuilder: (_, index) {
                      final hit = hits[index];
                      final config = configById[hit.sourceId];
                      if (config == null) return const SizedBox.shrink();
                      return ListTile(
                        dense: true,
                        leading: Icon(
                          widget.channel == MediaChannel.novel
                              ? Icons.auto_stories_outlined
                              : Icons.collections_bookmark_outlined,
                          size: 19,
                          color: OmniTheme.accentCyan,
                        ),
                        title: Text(
                          hit.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          config.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: OmniTheme.textSecondary,
                          ),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: OmniTheme.textTertiary,
                        ),
                        onTap: () => Navigator.pop(
                          context,
                          SourceSwitchSelection(config, hit),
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
