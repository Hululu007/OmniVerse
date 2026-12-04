import '../models/media_channel.dart';
import '../models/source_config.dart';
import 'book_rule/book_rule_adapter.dart';
import 'kazumi/kazumi_adapter.dart';
import 'maccms/maccms_adapter.dart';
import 'private/emby_adapter.dart';
import 'private/webdav_adapter.dart';
import 'source_adapter.dart';

/// 源注册与多源并发聚合搜索器
class SourceRegistry {
  static SourceAdapter? buildAdapter(SourceConfig cfg) {
    if (!cfg.enabled) return null;
    try {
      return switch (cfg.kind) {
        SourceKind.maccms => MacCmsAdapter.fromConfigJson(
            id: cfg.id,
            name: cfg.name,
            configJson: cfg.configJson,
            channels: cfg.channels,
          ),
        SourceKind.kazumi => KazumiAdapter.fromConfigJson(
            id: cfg.id,
            configJson: cfg.configJson,
          ),
        SourceKind.bookRule => BookRuleAdapter.fromConfigJson(
            id: cfg.id,
            name: cfg.name,
            configJson: cfg.configJson,
            channels: cfg.channels,
          ),
        SourceKind.emby => EmbyAdapter.fromConfigJson(
            id: cfg.id,
            name: cfg.name,
            configJson: cfg.configJson,
            channels: cfg.channels,
          ),
        SourceKind.webdav => WebDavAdapter.fromConfigJson(
            id: cfg.id,
            name: cfg.name,
            configJson: cfg.configJson,
            channels: cfg.channels,
          ),
        _ => null,
      };
    } catch (_) {
      return null;
    }
  }

  /// 对全部启用且匹配频道的源发起并发搜索（单个源超时/失败不影响其他源）
  static Future<List<SearchHit>> aggregateSearch({
    required List<SourceConfig> configs,
    required String keyword,
    MediaChannel? channel,
  }) async {
    final adapters = configs
        .map(buildAdapter)
        .whereType<SourceAdapter>()
        .where((a) => channel == null || a.channels.contains(channel))
        .toList();
    if (adapters.isEmpty) return const [];

    final futures = adapters.map((adapter) async {
      try {
        return await adapter
            .search(keyword)
            .timeout(const Duration(seconds: 8));
      } catch (_) {
        return const <SearchHit>[];
      }
    });

    final batches = await Future.wait(futures);
    return batches.expand((e) => e).toList();
  }
}
