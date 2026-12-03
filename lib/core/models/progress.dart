/// 统一观看 / 阅读进度模型（视频按秒、漫画按页、小说按章+滚动偏移）
class MediaProgress {
  final String workId;
  final int episodeIndex;
  final String? episodeLabel;
  final int positionSec;
  final int durationSec;
  final int pageIndex;
  final double scrollOffset;
  final int updatedAtMs;

  const MediaProgress({
    required this.workId,
    this.episodeIndex = 0,
    this.episodeLabel,
    this.positionSec = 0,
    this.durationSec = 0,
    this.pageIndex = 0,
    this.scrollOffset = 0.0,
    required this.updatedAtMs,
  });

  double get videoRatio {
    if (durationSec <= 0) return 0.0;
    return (positionSec / durationSec).clamp(0.0, 1.0);
  }

  MediaProgress copyWith({
    int? episodeIndex,
    String? episodeLabel,
    int? positionSec,
    int? durationSec,
    int? pageIndex,
    double? scrollOffset,
    int? updatedAtMs,
  }) {
    return MediaProgress(
      workId: workId,
      episodeIndex: episodeIndex ?? this.episodeIndex,
      episodeLabel: episodeLabel ?? this.episodeLabel,
      positionSec: positionSec ?? this.positionSec,
      durationSec: durationSec ?? this.durationSec,
      pageIndex: pageIndex ?? this.pageIndex,
      scrollOffset: scrollOffset ?? this.scrollOffset,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, Object?> toDbMap() {
    return {
      'workId': workId,
      'episodeIndex': episodeIndex,
      'episodeLabel': episodeLabel,
      'positionSec': positionSec,
      'durationSec': durationSec,
      'pageIndex': pageIndex,
      'scrollOffset': scrollOffset,
      'updatedAtMs': updatedAtMs,
    };
  }

  factory MediaProgress.fromDbMap(Map<String, Object?> map) {
    return MediaProgress(
      workId: map['workId'] as String,
      episodeIndex: (map['episodeIndex'] as num?)?.toInt() ?? 0,
      episodeLabel: map['episodeLabel'] as String?,
      positionSec: (map['positionSec'] as num?)?.toInt() ?? 0,
      durationSec: (map['durationSec'] as num?)?.toInt() ?? 0,
      pageIndex: (map['pageIndex'] as num?)?.toInt() ?? 0,
      scrollOffset: (map['scrollOffset'] as num?)?.toDouble() ?? 0.0,
      updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}
