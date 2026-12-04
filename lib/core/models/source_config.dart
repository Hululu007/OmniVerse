import 'dart:convert';
import 'media_channel.dart';

/// 内容源 / 规则配置实体
class SourceConfig {
  final String id;
  final SourceKind kind;
  final String name;
  final Set<MediaChannel> channels;
  final String configJson;
  final bool enabled;
  final int sortOrder;
  final String? repoUrl;
  final String? version;
  final int updatedAtMs;

  const SourceConfig({
    required this.id,
    required this.kind,
    required this.name,
    required this.channels,
    required this.configJson,
    this.enabled = true,
    this.sortOrder = 0,
    this.repoUrl,
    this.version,
    required this.updatedAtMs,
  });

  SourceConfig copyWith({
    String? name,
    Set<MediaChannel>? channels,
    String? configJson,
    bool? enabled,
    int? sortOrder,
    String? repoUrl,
    String? version,
    int? updatedAtMs,
  }) {
    return SourceConfig(
      id: id,
      kind: kind,
      name: name ?? this.name,
      channels: channels ?? this.channels,
      configJson: configJson ?? this.configJson,
      enabled: enabled ?? this.enabled,
      sortOrder: sortOrder ?? this.sortOrder,
      repoUrl: repoUrl ?? this.repoUrl,
      version: version ?? this.version,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, Object?> toDbMap() {
    return {
      'id': id,
      'kind': kind.key,
      'name': name,
      'channels': jsonEncode(channels.map((e) => e.key).toList()),
      'configJson': configJson,
      'enabled': enabled ? 1 : 0,
      'sortOrder': sortOrder,
      'repoUrl': repoUrl,
      'version': version,
      'updatedAtMs': updatedAtMs,
    };
  }

  factory SourceConfig.fromDbMap(Map<String, Object?> map) {
    final rawChannels = map['channels'] as String?;
    final parsed = <MediaChannel>{};
    if (rawChannels != null && rawChannels.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawChannels);
        if (decoded is List) {
          for (final item in decoded) {
            parsed.add(MediaChannel.fromKey(item.toString()));
          }
        }
      } catch (_) {}
    }
    if (parsed.isEmpty) {
      parsed.add(MediaChannel.video);
    }
    return SourceConfig(
      id: map['id'] as String,
      kind: SourceKind.fromKey(map['kind'] as String?),
      name: map['name'] as String? ?? '',
      channels: parsed,
      configJson: map['configJson'] as String? ?? '{}',
      enabled: ((map['enabled'] as num?)?.toInt() ?? 1) == 1,
      sortOrder: (map['sortOrder'] as num?)?.toInt() ?? 0,
      repoUrl: map['repoUrl'] as String?,
      version: map['version'] as String?,
      updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 通用离线下载任务（覆盖视频 M3U8、漫画章节、小说离线包）
class DownloadRecord {
  final String id;
  final String workId;
  final MediaChannel channel;
  final String title;
  final String? episodeLabel;
  final String status; // queued | downloading | completed | failed
  final int totalUnits;
  final int completedUnits;
  final String localPath;
  final String? errorMessage;
  final int createdAtMs;

  const DownloadRecord({
    required this.id,
    required this.workId,
    required this.channel,
    required this.title,
    this.episodeLabel,
    required this.status,
    this.totalUnits = 0,
    this.completedUnits = 0,
    required this.localPath,
    this.errorMessage,
    required this.createdAtMs,
  });

  double get progress =>
      totalUnits > 0 ? (completedUnits / totalUnits).clamp(0.0, 1.0) : 0.0;

  bool get isFinished => status == 'completed';

  bool get isActive =>
      status == 'queued' || status == 'downloading' || status == 'paused';

  bool get isFailed => status == 'failed' || status == 'cancelled';

  DownloadRecord copyWith({
    String? title,
    String? episodeLabel,
    String? status,
    int? totalUnits,
    int? completedUnits,
    String? localPath,
    String? errorMessage,
    bool clearError = false,
  }) {
    return DownloadRecord(
      id: id,
      workId: workId,
      channel: channel,
      title: title ?? this.title,
      episodeLabel: episodeLabel ?? this.episodeLabel,
      status: status ?? this.status,
      totalUnits: totalUnits ?? this.totalUnits,
      completedUnits: completedUnits ?? this.completedUnits,
      localPath: localPath ?? this.localPath,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      createdAtMs: createdAtMs,
    );
  }

  Map<String, Object?> toDbMap() {
    return {
      'id': id,
      'workId': workId,
      'channel': channel.key,
      'title': title,
      'episodeLabel': episodeLabel,
      'status': status,
      'totalUnits': totalUnits,
      'completedUnits': completedUnits,
      'localPath': localPath,
      'errorMessage': errorMessage,
      'createdAtMs': createdAtMs,
    };
  }

  factory DownloadRecord.fromDbMap(Map<String, Object?> map) {
    return DownloadRecord(
      id: map['id'] as String,
      workId: map['workId'] as String,
      channel: MediaChannel.fromKey(map['channel'] as String?),
      title: map['title'] as String? ?? '',
      episodeLabel: map['episodeLabel'] as String?,
      status: map['status'] as String? ?? 'queued',
      totalUnits: (map['totalUnits'] as num?)?.toInt() ?? 0,
      completedUnits: (map['completedUnits'] as num?)?.toInt() ?? 0,
      localPath: map['localPath'] as String? ?? '',
      errorMessage: map['errorMessage'] as String?,
      createdAtMs: (map['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}
