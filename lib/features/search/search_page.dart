import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/metadata/bangumi_client.dart';
import '../../core/metadata/tmdb_client.dart';
import '../../core/models/media_channel.dart';
import '../../core/models/work.dart';
import '../../core/providers/app_providers.dart';
import '../../core/sources/source_registry.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import '../../core/widgets/poster_artwork.dart';
import '../detail/work_detail_page.dart';

/// 全局聚合搜索页：一次输入并发检索 Bangumi + TMDB + 已启用规则源
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final TextEditingController _ctrl = TextEditingController();
  MediaChannel? _channel;
  bool _loading = false;
  List<Work> _results = const [];
  String? _statusHint;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _doSearch() async {
    final kw = _ctrl.text.trim();
    if (kw.isEmpty) return;
    setState(() {
      _loading = true;
      _statusHint = null;
    });

    final settings = ref.read(omniSettingsProvider);
    final configs = ref.read(sourcesProvider).valueOrNull ?? const [];

    try {
      final results = await Future.wait<List<Work>>([
        BangumiClient.searchSubjects(kw, channel: _channel)
            .catchError((_) => const <Work>[]),
        if (settings.tmdbReadToken.isNotEmpty &&
            (_channel == null || _channel == MediaChannel.video))
          TmdbClient.searchMulti(
            readToken: settings.tmdbReadToken,
            keyword: kw,
          ).catchError((_) => const <Work>[])
        else
          Future.value(const <Work>[]),
        SourceRegistry.aggregateSearch(
          configs: configs,
          keyword: kw,
          channel: _channel,
        ).then(
          (hits) => hits
              .map(
                (h) => Work(
                  id: 'src_${h.sourceId}_${h.remoteKey}',
                  channel: h.channel,
                  title: h.title,
                  posterUrl: h.posterUrl,
                  year: h.year,
                  tags: [h.channel.label, '自定义源'],
                  updatedAtMs: DateTime.now().millisecondsSinceEpoch,
                ),
              )
              .toList(),
        ),
      ]);

      final merged = <Work>[];
      final seen = <String>{};
      for (final batch in results) {
        for (final w in batch) {
          if (seen.add(w.id)) merged.add(w);
        }
      }
      if (mounted) {
        setState(() {
          _results = merged;
          _loading = false;
          if (merged.isEmpty) _statusHint = '未找到与“$kw”匹配的作品';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _statusHint = '搜索失败：$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: TextField(
            controller: _ctrl,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _doSearch(),
            decoration: const InputDecoration(
              hintText: '搜影视 / 动漫 / 漫画 / 轻小说...',
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
            ),
          ),
          actions: [
            IconButton(
              icon: const Icon(CupertinoIcons.search),
              onPressed: _doSearch,
            ),
          ],
        ),
        body: Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('全频道'),
                    selected: _channel == null,
                    onSelected: (_) {
                      setState(() => _channel = null);
                      if (_ctrl.text.trim().isNotEmpty) _doSearch();
                    },
                  ),
                  const SizedBox(width: 8),
                  ...MediaChannel.values.map(
                    (c) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(c.label),
                        selected: _channel == c,
                        onSelected: (_) {
                          setState(() => _channel = c);
                          if (_ctrl.text.trim().isNotEmpty) _doSearch();
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CupertinoActivityIndicator())
                  : _results.isEmpty
                      ? Center(
                          child: Text(
                            _statusHint ?? '输入作品名称，实时检索 Bangumi / TMDB 与已启用源',
                            style: const TextStyle(
                              fontSize: 13,
                              color: OmniTheme.textSecondary,
                            ),
                          ),
                        )
                      : ListView.separated(
                          physics: OmniTheme.iosScrollPhysics,
                          padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
                          itemCount: _results.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 10),
                          itemBuilder: (_, idx) {
                            final w = _results[idx];
                            final color = OmniTheme.channelColor(w.channel);
                            return GlassPressable(
                              onTap: () => Navigator.push(
                                context,
                                CupertinoPageRoute<void>(
                                  builder: (_) => WorkDetailPage(
                                    initialWork: w,
                                  ),
                                ),
                              ),
                              child: GlassSurface(
                                borderRadius: 18,
                                padding: const EdgeInsets.all(10),
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: SizedBox(
                                        width: 56,
                                        height: 80,
                                        child: PosterArtwork(
                                          imageUrl: w.posterUrl ?? '',
                                          title: w.title,
                                          fallbackColors: [
                                            color.withValues(alpha: 0.6),
                                            const Color(0xFF0A0D16),
                                          ],
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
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
                                          const SizedBox(height: 4),
                                          Text(
                                            '${w.channel.label}'
                                            '${w.year != null ? ' · ${w.year}' : ''}'
                                            '${w.publicRating > 0 ? ' · ★ ${w.publicRating.toStringAsFixed(1)}' : ''}',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: color,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          if ((w.summary ?? '').isNotEmpty) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              w.summary!,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                color: OmniTheme.textSecondary,
                                              ),
                                            ),
                                          ],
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
