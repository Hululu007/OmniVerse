import '../models/media_channel.dart';

/// 源内聚合搜索命中条目
class SearchHit {
  final String sourceId;
  final MediaChannel channel;
  final String remoteKey;
  final String title;
  final String? posterUrl;
  final String? latestLabel;
  final int? year;

  /// 源侧题材标签（如 MacCMS 的 `type_name` / `vod_class`）
  final List<String> tags;

  const SearchHit({
    required this.sourceId,
    required this.channel,
    required this.remoteKey,
    required this.title,
    this.posterUrl,
    this.latestLabel,
    this.year,
    this.tags = const [],
  });
}

/// 单个剧集 / 漫画话 / 小说章节引用
class EpisodeRef {
  final String sourceId;
  final String remoteKey;
  final String title;
  final int index;
  final String? roadName; // 线路名

  const EpisodeRef({
    required this.sourceId,
    required this.remoteKey,
    required this.title,
    required this.index,
    this.roadName,
  });
}

/// 源内作品详情（包含多线路与剧集/章节列表）
class SourceWorkDetail {
  final SearchHit hit;
  final String? summary;
  final List<String> tags;
  final Map<String, List<EpisodeRef>> roads; // 线路名 -> 剧集/章节列表

  const SourceWorkDetail({
    required this.hit,
    this.summary,
    this.tags = const [],
    this.roads = const {},
  });
}

/// 解析后的可消费资源（决定由哪个消费者接管）
sealed class PlayableResource {
  const PlayableResource();
}

/// 明文或标准 AES-128 流 → 原生播放器（media_kit + 弹幕 + Anime4K + AI 字幕）
class NativeStream extends PlayableResource {
  final Uri url;
  final Map<String, String> headers;
  final List<Uri> subtitles;
  final Uri? separateAudio;

  const NativeStream({
    required this.url,
    this.headers = const {},
    this.subtitles = const [],
    this.separateAudio,
  });
}

/// 检测到商业 DRM → 无缝降级至官方影院模式（全屏官方网页播放器 + 进度回写）
class TheaterPage extends PlayableResource {
  final Uri pageUrl;
  final String siteKey;
  final String? theaterCss;

  const TheaterPage({
    required this.pageUrl,
    required this.siteKey,
    this.theaterCss,
  });
}

/// 漫画单话图片序列 → 漫画阅读器
class ComicPages extends PlayableResource {
  final List<Uri> images;
  final Map<String, String> headers;

  const ComicPages({
    required this.images,
    this.headers = const {},
  });
}

/// 已下载到本地缓存的漫画压缩包（.cbz / .zip）→ 漫画阅读器离线直读
class LocalComicArchive extends PlayableResource {
  final String path;

  const LocalComicArchive({required this.path});
}

/// 小说单章正文 → 小说阅读器
class NovelChapter extends PlayableResource {
  final String title;
  final String content;

  const NovelChapter({
    required this.title,
    required this.content,
  });
}

/// OmniSource 统一源适配器抽象
abstract class SourceAdapter {
  String get id;
  String get name;
  SourceKind get kind;
  Set<MediaChannel> get channels;

  Future<List<SearchHit>> search(String keyword, {int page = 1});
  Future<SourceWorkDetail> detail(SearchHit hit);
  Future<PlayableResource> resolve(EpisodeRef ep);
}
