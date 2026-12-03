import 'dart:convert';
import 'media_channel.dart';

/// 跨频道统一作品实体（影视 / 动漫 / 漫画 / 小说）
class Work {
  final String id;
  final MediaChannel channel;
  final String title;
  final String? originalTitle;
  final String? posterUrl;
  final String? backdropUrl;
  final String? summary;
  final int? year;
  final String? tmdbId;
  final String? bangumiId;
  final List<String> tags;
  final double publicRating;
  final double personalRating;
  final WorkStatus status;
  final bool isMetadataLocked;
  final int updatedAtMs;

  const Work({
    required this.id,
    required this.channel,
    required this.title,
    this.originalTitle,
    this.posterUrl,
    this.backdropUrl,
    this.summary,
    this.year,
    this.tmdbId,
    this.bangumiId,
    this.tags = const [],
    this.publicRating = 0.0,
    this.personalRating = 0.0,
    this.status = WorkStatus.none,
    this.isMetadataLocked = false,
    required this.updatedAtMs,
  });

  Work copyWith({
    String? id,
    MediaChannel? channel,
    String? title,
    String? originalTitle,
    String? posterUrl,
    String? backdropUrl,
    String? summary,
    int? year,
    String? tmdbId,
    String? bangumiId,
    List<String>? tags,
    double? publicRating,
    double? personalRating,
    WorkStatus? status,
    bool? isMetadataLocked,
    int? updatedAtMs,
  }) {
    return Work(
      id: id ?? this.id,
      channel: channel ?? this.channel,
      title: title ?? this.title,
      originalTitle: originalTitle ?? this.originalTitle,
      posterUrl: posterUrl ?? this.posterUrl,
      backdropUrl: backdropUrl ?? this.backdropUrl,
      summary: summary ?? this.summary,
      year: year ?? this.year,
      tmdbId: tmdbId ?? this.tmdbId,
      bangumiId: bangumiId ?? this.bangumiId,
      tags: tags ?? this.tags,
      publicRating: publicRating ?? this.publicRating,
      personalRating: personalRating ?? this.personalRating,
      status: status ?? this.status,
      isMetadataLocked: isMetadataLocked ?? this.isMetadataLocked,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, Object?> toDbMap() {
    return {
      'id': id,
      'channel': channel.key,
      'title': title,
      'originalTitle': originalTitle,
      'posterUrl': posterUrl,
      'backdropUrl': backdropUrl,
      'summary': summary,
      'year': year,
      'tmdbId': tmdbId,
      'bangumiId': bangumiId,
      'tags': jsonEncode(tags),
      'publicRating': publicRating,
      'personalRating': personalRating,
      'status': status.key,
      'isMetadataLocked': isMetadataLocked ? 1 : 0,
      'updatedAtMs': updatedAtMs,
    };
  }

  factory Work.fromDbMap(Map<String, Object?> map) {
    final rawTags = map['tags'] as String?;
    List<String> parsedTags = const [];
    if (rawTags != null && rawTags.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawTags);
        if (decoded is List) {
          parsedTags = decoded.map((e) => e.toString()).toList();
        }
      } catch (_) {}
    }
    return Work(
      id: map['id'] as String,
      channel: MediaChannel.fromKey(map['channel'] as String?),
      title: map['title'] as String? ?? '',
      originalTitle: map['originalTitle'] as String?,
      posterUrl: map['posterUrl'] as String?,
      backdropUrl: map['backdropUrl'] as String?,
      summary: map['summary'] as String?,
      year: (map['year'] as num?)?.toInt(),
      tmdbId: map['tmdbId'] as String?,
      bangumiId: map['bangumiId'] as String?,
      tags: parsedTags,
      publicRating: (map['publicRating'] as num?)?.toDouble() ?? 0.0,
      personalRating: (map['personalRating'] as num?)?.toDouble() ?? 0.0,
      status: WorkStatus.fromKey(map['status'] as String?),
      isMetadataLocked: ((map['isMetadataLocked'] as num?)?.toInt() ?? 0) == 1,
      updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 作品与特定内容源的绑定关系（支持一部作品多源换源）
class WorkSourceBinding {
  final String id;
  final String workId;
  final String sourceId;
  final String remoteKey;
  final bool isPreferred;
  final String? latestEpisodeLabel;
  final int updatedAtMs;

  const WorkSourceBinding({
    required this.id,
    required this.workId,
    required this.sourceId,
    required this.remoteKey,
    this.isPreferred = false,
    this.latestEpisodeLabel,
    required this.updatedAtMs,
  });

  Map<String, Object?> toDbMap() {
    return {
      'id': id,
      'workId': workId,
      'sourceId': sourceId,
      'remoteKey': remoteKey,
      'isPreferred': isPreferred ? 1 : 0,
      'latestEpisodeLabel': latestEpisodeLabel,
      'updatedAtMs': updatedAtMs,
    };
  }

  factory WorkSourceBinding.fromDbMap(Map<String, Object?> map) {
    return WorkSourceBinding(
      id: map['id'] as String,
      workId: map['workId'] as String,
      sourceId: map['sourceId'] as String,
      remoteKey: map['remoteKey'] as String,
      isPreferred: ((map['isPreferred'] as num?)?.toInt() ?? 0) == 1,
      latestEpisodeLabel: map['latestEpisodeLabel'] as String?,
      updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 同 IP 跨媒介关联（动画 ↔ 漫画 ↔ 轻小说）
class CrossLink {
  final String fromWorkId;
  final String toWorkId;
  final String relation;

  const CrossLink({
    required this.fromWorkId,
    required this.toWorkId,
    required this.relation,
  });

  Map<String, Object?> toDbMap() {
    return {
      'fromWorkId': fromWorkId,
      'toWorkId': toWorkId,
      'relation': relation,
    };
  }

  factory CrossLink.fromDbMap(Map<String, Object?> map) {
    return CrossLink(
      fromWorkId: map['fromWorkId'] as String,
      toWorkId: map['toWorkId'] as String,
      relation: map['relation'] as String? ?? '同系列',
    );
  }
}
