import 'package:flutter/material.dart';

/// 四大核心内容频道
enum MediaChannel {
  video('video', '影视', Icons.movie_creation_outlined),
  anime('anime', '动漫', Icons.live_tv_rounded),
  comic('comic', '漫画', Icons.collections_bookmark_outlined),
  novel('novel', '小说', Icons.auto_stories_outlined);

  final String key;
  final String label;
  final IconData icon;

  const MediaChannel(this.key, this.label, this.icon);

  static MediaChannel fromKey(String? raw) {
    for (final c in MediaChannel.values) {
      if (c.key == raw) return c;
    }
    return MediaChannel.video;
  }
}

/// 追更 / 观看 / 阅读状态
enum WorkStatus {
  none('none', '未标记'),
  want('want', '想看'),
  doing('doing', '在追'),
  done('done', '已完结'),
  dropped('dropped', '搁置');

  final String key;
  final String label;

  const WorkStatus(this.key, this.label);

  static WorkStatus fromKey(String? raw) {
    for (final s in WorkStatus.values) {
      if (s.key == raw) return s;
    }
    return WorkStatus.none;
  }
}

/// OmniSource 内容源类型
///
/// 注意：枚举名与序列化 [key] 属于数据库与社区规则 JSON 的兼容契约，
/// 必须保持不变；面向用户的展示统一走 [label] 的中性文案。
enum SourceKind {
  maccms('maccms', '标准视频源'),
  kazumi('kazumi', '网页解析规则'),
  bookRule('bookRule', '书漫规则'),
  official('official', '官方站点'),
  emby('emby', 'Emby / Jellyfin'),
  webdav('webdav', 'WebDAV / Alist'),
  local('local', '本地导入');

  final String key;
  final String label;

  const SourceKind(this.key, this.label);

  static SourceKind fromKey(String? raw) {
    for (final k in SourceKind.values) {
      if (k.key == raw) return k;
    }
    return SourceKind.maccms;
  }
}
