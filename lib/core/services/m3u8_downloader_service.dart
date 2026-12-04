import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/media_channel.dart';
import '../models/source_config.dart';
import '../sources/sniffer/drm_detector.dart';
import '../storage/omni_database.dart';

/// 受保护加密流拒绝缓存异常
class DrmProtectedException implements Exception {
  final String message;

  const DrmProtectedException([this.message = '检测到受保护加密流，不支持离线缓存']);

  @override
  String toString() => message;
}

/// M3U8 缓存任务异常
class M3u8DownloadException implements Exception {
  final String message;

  const M3u8DownloadException(this.message);

  @override
  String toString() => message;
}

class HlsVariant {
  final Uri uri;
  final int bandwidth;
  final String? resolution;

  const HlsVariant({
    required this.uri,
    required this.bandwidth,
    this.resolution,
  });
}

class HlsSegment {
  final int index;
  final Uri uri;
  final double durationSec;
  final Uri? keyUri;
  final String? keyIv;
  final String extension;

  const HlsSegment({
    required this.index,
    required this.uri,
    required this.durationSec,
    this.keyUri,
    this.keyIv,
    required this.extension,
  });

  bool get isEncrypted => keyUri != null;
}

class ParsedHlsPlaylist {
  final Uri baseUri;
  final List<HlsSegment> segments;
  final List<HlsVariant> variants;
  final int mediaSequence;
  final Uri? initSegment;

  const ParsedHlsPlaylist({
    required this.baseUri,
    required this.segments,
    required this.variants,
    this.mediaSequence = 0,
    this.initSegment,
  });

  bool get isMaster => segments.isEmpty && variants.isNotEmpty;

  double get totalDurationSec =>
      segments.fold(0.0, (sum, seg) => sum + seg.durationSec);
}

/// HLS (M3U8) 离线缓存引擎：
/// - 主清单自动挑选最高码率子清单；
/// - 下载前强制 DRM 检测，商业加密流直接拒绝；
/// - 标准 AES-128 密钥本地化，重写 local.m3u8 支持离线播放；
/// - 4 并发分片下载，支持暂停 / 取消 / 重试 / 删除。
class M3u8DownloaderService extends ChangeNotifier {
  M3u8DownloaderService._();

  static final M3u8DownloaderService instance = M3u8DownloaderService._();

  static const String _sourceFileName = 'source.json';

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 40),
    ),
  );

  final Map<String, ParsedHlsPlaylist> _plans = {};
  final Map<String, Map<String, String>> _headersByTask = {};
  final Set<String> _running = {};
  final Set<String> _pauseRequests = {};
  final Set<String> _cancelRequests = {};
  final Set<String> _restartRequests = {};
  final Set<String> _removed = {};

  List<DownloadRecord> _tasks = [];
  bool _loaded = false;

  List<DownloadRecord> get tasks => List.unmodifiable(_tasks);

  bool isRunning(String id) => _running.contains(id);

  /// 从 SQLite 载入历史任务；上次异常退出遗留的“下载中”任务转为暂停
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final rows = await OmniDatabase.instance.listDownloads();
      final restored = <DownloadRecord>[];
      for (final row in rows) {
        // 漫画 / 小说离线缓存由阅读器与缓存中心直接管理，不进入 M3U8 任务队列
        if (row.channel != MediaChannel.video &&
            row.channel != MediaChannel.anime) {
          continue;
        }
        if (row.status == 'downloading') {
          final paused = row.copyWith(status: 'paused');
          restored.add(paused);
          try {
            await OmniDatabase.instance.upsertDownload(paused);
          } catch (_) {}
        } else {
          restored.add(row);
        }
      }
      _tasks = restored;
    } catch (_) {
      _tasks = [];
    }
    notifyListeners();
  }

  DownloadRecord? _find(String id) {
    for (final task in _tasks) {
      if (task.id == id) return task;
    }
    return null;
  }

  Future<void> _persist(DownloadRecord record) async {
    if (_removed.contains(record.id)) return;
    final exists = _tasks.any((t) => t.id == record.id);
    if (exists) {
      _tasks = [
        for (final task in _tasks) task.id == record.id ? record : task,
      ];
    } else {
      _tasks = [record, ..._tasks];
    }
    await OmniDatabase.instance.upsertDownload(record);
    notifyListeners();
  }

  // ---- 清单解析（纯静态，可独立单测）----

  /// 解析主 / 子播放列表：相对路径分片、AES-128 密钥、fMP4 init 段
  static ParsedHlsPlaylist parseMediaPlaylist(String content, Uri baseUri) {
    final lines = content.split(RegExp(r'\r?\n'));
    final variants = <HlsVariant>[];
    final segments = <HlsSegment>[];
    var mediaSequence = 0;
    Uri? initSegment;
    Uri? currentKeyUri;
    String? currentIv;
    var pendingDuration = 0.0;

    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      if (raw.isEmpty) continue;

      if (raw.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
        mediaSequence = int.tryParse(
              raw.substring('#EXT-X-MEDIA-SEQUENCE:'.length).trim(),
            ) ??
            0;
        continue;
      }
      if (raw.startsWith('#EXT-X-MAP:')) {
        final attrs = _parseAttributes(raw);
        final uri = attrs['URI'];
        if (uri != null && uri.isNotEmpty) {
          initSegment = baseUri.resolve(uri);
        }
        continue;
      }
      if (raw.startsWith('#EXT-X-STREAM-INF:')) {
        final attrs = _parseAttributes(raw);
        final bandwidth = int.tryParse(attrs['BANDWIDTH'] ?? '') ?? 0;
        final resolution = attrs['RESOLUTION'];
        for (var j = i + 1; j < lines.length; j++) {
          final candidate = lines[j].trim();
          if (candidate.isEmpty) continue;
          if (candidate.startsWith('#')) break;
          variants.add(
            HlsVariant(
              uri: baseUri.resolve(candidate),
              bandwidth: bandwidth,
              resolution: resolution,
            ),
          );
          i = j;
          break;
        }
        continue;
      }
      if (raw.startsWith('#EXT-X-SESSION-KEY:')) continue;
      if (raw.startsWith('#EXT-X-KEY:')) {
        final attrs = _parseAttributes(raw);
        final method = (attrs['METHOD'] ?? '').toUpperCase();
        if (method.isEmpty || method == 'NONE') {
          currentKeyUri = null;
          currentIv = null;
        } else {
          final uri = attrs['URI'];
          if (uri == null || uri.isEmpty) {
            currentKeyUri = null;
          } else {
            currentKeyUri = baseUri.resolve(uri);
          }
          currentIv = attrs['IV'];
        }
        continue;
      }
      if (raw.startsWith('#EXTINF:')) {
        final durationPart = raw.substring('#EXTINF:'.length).split(',').first;
        pendingDuration = double.tryParse(durationPart.trim()) ?? 0.0;
        continue;
      }
      if (raw.startsWith('#')) continue;

      segments.add(
        HlsSegment(
          index: segments.length,
          uri: baseUri.resolve(raw),
          durationSec: pendingDuration > 0 ? pendingDuration : 4.0,
          keyUri: currentKeyUri,
          keyIv: currentIv,
          extension: _extensionOf(raw),
        ),
      );
      pendingDuration = 0.0;
    }

    return ParsedHlsPlaylist(
      baseUri: baseUri,
      segments: segments,
      variants: variants,
      mediaSequence: mediaSequence,
      initSegment: initSegment,
    );
  }

  /// 挑选最高码率子清单
  static HlsVariant? selectBestVariant(List<HlsVariant> variants) {
    if (variants.isEmpty) return null;
    final sorted = List<HlsVariant>.of(variants)
      ..sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
    return sorted.first;
  }

  /// 强制 DRM 检测：命中商业 DRM 直接拒绝缓存
  static DrmDetectionResult ensureCacheable(String manifestContent) {
    final result = DrmDetector.inspectHlsManifest(manifestContent);
    if (result.isDrm) {
      throw const DrmProtectedException();
    }
    // 逐条复核所有密钥声明，避免清单同时含 AES-128 与 SAMPLE-AES 时被提前放行
    for (final rawLine in manifestContent.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (!line.startsWith('#EXT-X-KEY') &&
          !line.startsWith('#EXT-X-SESSION-KEY')) {
        continue;
      }
      if (DrmDetector.inspectHlsManifest(line).isDrm) {
        throw const DrmProtectedException();
      }
    }
    return result;
  }

  /// 检测 + 解析一步完成
  static ParsedHlsPlaylist prepareMediaPlaylist(
    String content,
    Uri baseUri,
  ) {
    ensureCacheable(content);
    return parseMediaPlaylist(content, baseUri);
  }

  static Map<String, String> _parseAttributes(String line) {
    final map = <String, String>{};
    final regex = RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)');
    for (final match in regex.allMatches(line)) {
      final key = match.group(1);
      var value = match.group(2) ?? '';
      if (key == null) continue;
      if (value.startsWith('"') && value.endsWith('"') && value.length >= 2) {
        value = value.substring(1, value.length - 1);
      }
      map[key] = value;
    }
    return map;
  }

  static String _extensionOf(String uriPath) {
    final clean = uriPath.split('?').first.split('#').first;
    final ext = p.extension(clean);
    if (ext.isEmpty || ext.length > 6) return '.ts';
    return ext;
  }

  static String _localSegmentName(int index, String extension) {
    return 'seg_${index.toString().padLeft(5, '0')}$extension';
  }

  static String _defaultIv(int mediaSequence, int index) {
    final value = (mediaSequence + index) & 0xFFFFFFFF;
    return '0x${value.toRadixString(16).padLeft(32, '0')}';
  }

  /// 重写可离线播放的本地清单（分片与密钥全部指向本地文件）
  static String buildLocalPlaylist(
    ParsedHlsPlaylist playlist, {
    required Map<Uri, String> keyFiles,
    required List<String> localNames,
  }) {
    final buffer = StringBuffer('#EXTM3U\n');
    if (playlist.initSegment != null) {
      buffer.writeln('#EXT-X-VERSION:7');
    } else {
      buffer.writeln('#EXT-X-VERSION:3');
    }
    final maxDuration = playlist.segments.isEmpty
        ? 6.0
        : playlist.segments
            .map((s) => s.durationSec)
            .reduce((a, b) => a > b ? a : b)
            .ceilToDouble();
    buffer.writeln('#EXT-X-TARGETDURATION:${maxDuration.toInt()}');
    buffer.writeln('#EXT-X-MEDIA-SEQUENCE:0');
    buffer.writeln('#EXT-X-PLAYLIST-TYPE:VOD');
    if (playlist.initSegment != null) {
      buffer.writeln('#EXT-X-MAP:URI="init.mp4"');
    }

    for (var i = 0; i < playlist.segments.length; i++) {
      final segment = playlist.segments[i];
      final name = i < localNames.length
          ? localNames[i]
          : _localSegmentName(segment.index, segment.extension);
      if (segment.isEncrypted) {
        final keyFile = keyFiles[segment.keyUri];
        if (keyFile != null) {
          final iv = segment.keyIv ??
              _defaultIv(playlist.mediaSequence, segment.index);
          buffer.writeln(
            '#EXT-X-KEY:METHOD=AES-128,URI="$keyFile",IV=$iv',
          );
        }
      }
      buffer.writeln('#EXTINF:${segment.durationSec.toStringAsFixed(3)},');
      buffer.writeln(name);
    }
    buffer.writeln('#EXT-X-ENDLIST');
    return buffer.toString();
  }

  // ---- 任务生命周期 ----

  /// 创建离线缓存任务；DRM 加密流会直接抛出 [DrmProtectedException]
  Future<DownloadRecord> enqueue({
    required String streamUrl,
    required String title,
    String? workId,
    String? episodeLabel,
    MediaChannel channel = MediaChannel.video,
    Map<String, String> headers = const {},
  }) async {
    final url = streamUrl.trim();
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      throw const M3u8DownloadException('仅支持 http/https 的 M3U8 直链');
    }

    final manifest = await _fetchText(uri, headers);
    ensureCacheable(manifest);

    var playlistUri = uri;
    var playlistContent = manifest;
    final firstPass = parseMediaPlaylist(playlistContent, playlistUri);
    if (firstPass.variants.isNotEmpty) {
      final best = selectBestVariant(firstPass.variants);
      if (best == null) {
        throw const M3u8DownloadException('主播放列表中未找到可用子清单');
      }
      playlistContent = await _fetchText(best.uri, headers);
      ensureCacheable(playlistContent);
      playlistUri = best.uri;
    }

    final playlist = parseMediaPlaylist(playlistContent, playlistUri);
    if (playlist.segments.isEmpty) {
      throw const M3u8DownloadException('未在 M3U8 清单中解析到有效分片');
    }

    final id = 'm3u8_${DateTime.now().millisecondsSinceEpoch}';
    final supportDir = await getApplicationSupportDirectory();
    final taskDir = Directory(p.join(supportDir.path, 'downloads', id));
    if (!await taskDir.exists()) {
      await taskDir.create(recursive: true);
    }

    await _writeSource(
      taskDir,
      streamUrl: url,
      headers: headers,
      workId: workId,
      title: title,
      episodeLabel: episodeLabel,
      channel: channel,
    );

    final record = DownloadRecord(
      id: id,
      workId: workId ?? id,
      channel: channel,
      title: title,
      episodeLabel: episodeLabel,
      status: 'queued',
      totalUnits: playlist.segments.length,
      completedUnits: 0,
      localPath: taskDir.path,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );

    _plans[id] = playlist;
    _headersByTask[id] = Map<String, String>.from(headers);
    _removed.remove(id);
    await _persist(record);
    unawaited(_runTask(id));
    return record;
  }

  Future<void> pause(String id) async {
    _pauseRequests.add(id);
    final record = _find(id);
    if (record != null && record.status != 'paused') {
      await _persist(record.copyWith(status: 'paused', clearError: true));
    }
  }

  Future<void> resume(String id) async {
    final record = _find(id);
    if (record == null) return;
    _pauseRequests.remove(id);
    _cancelRequests.remove(id);
    _removed.remove(id);
    await _persist(record.copyWith(status: 'queued', clearError: true));
    _startTask(id);
  }

  Future<void> retry(String id) async {
    final record = _find(id);
    if (record == null) return;
    _pauseRequests.remove(id);
    _cancelRequests.remove(id);
    await _persist(
      record.copyWith(
        status: 'queued',
        completedUnits: 0,
        clearError: true,
      ),
    );
    _startTask(id);
  }

  /// 若任务仍在收尾则登记重启，避免 pause / cancel 后立即 resume 丢失请求
  void _startTask(String id) {
    if (_running.contains(id)) {
      _restartRequests.add(id);
      return;
    }
    unawaited(_runTask(id));
  }

  Future<void> cancel(String id) async {
    _cancelRequests.add(id);
    _pauseRequests.remove(id);
    final record = _find(id);
    if (record != null) {
      await _persist(record.copyWith(status: 'cancelled'));
    }
  }

  /// 删除任务并清理本地分片
  Future<void> delete(String id) async {
    _cancelRequests.add(id);
    _removed.add(id);
    _plans.remove(id);
    _headersByTask.remove(id);
    final record = _find(id);
    if (record != null && record.localPath.isNotEmpty) {
      try {
        final dir = Directory(record.localPath);
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      } catch (_) {}
    }
    _tasks = _tasks.where((t) => t.id != id).toList();
    try {
      await OmniDatabase.instance.deleteDownload(id);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> clearCompleted() async {
    final completed = _tasks.where((t) => t.status == 'completed').toList();
    for (final task in completed) {
      await delete(task.id);
    }
  }

  Future<String?> localPlaylistPath(DownloadRecord record) async {
    final path = p.join(record.localPath, 'local.m3u8');
    if (await File(path).exists()) return path;
    return null;
  }

  static Future<int> directorySize(String path) async {
    try {
      final dir = Directory(path);
      if (!await dir.exists()) return 0;
      var total = 0;
      await for (final entity in dir.list(recursive: true)) {
        if (entity is File) {
          total += await entity.length();
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  Future<void> _runTask(String id) async {
    if (_running.contains(id)) return;
    final initial = _find(id);
    if (initial == null) return;
    _running.add(id);
    notifyListeners();

    try {
      final headers = _headersByTask[id] ?? const <String, String>{};
      final plan = _plans[id] ?? await _restorePlan(initial);
      if (plan == null) {
        throw const M3u8DownloadException('离线清单已失效，请重新添加缓存任务');
      }
      _plans[id] = plan;

      final dir = Directory(initial.localPath);
      if (!await dir.exists()) await dir.create(recursive: true);

      var record = initial.copyWith(status: 'downloading', clearError: true);
      await _persist(record);

      final keyFiles = await _downloadKeys(plan, dir, headers);
      final localNames = <String>[
        for (final segment in plan.segments)
          _localSegmentName(segment.index, segment.extension),
      ];

      if (plan.initSegment != null) {
        final initFile = File(p.join(dir.path, 'init.mp4'));
        if (!await initFile.exists() || await initFile.length() == 0) {
          await _downloadFile(plan.initSegment!, initFile, headers);
        }
      }

      var completedUnits = 0;
      for (var i = 0; i < localNames.length; i++) {
        final target = File(p.join(dir.path, localNames[i]));
        if (await target.exists() && await target.length() > 0) {
          completedUnits++;
        }
      }
      if (completedUnits > 0) {
        record = record.copyWith(completedUnits: completedUnits);
        await _persist(record);
      }

      const concurrency = 4;
      for (var start = 0; start < plan.segments.length; start += concurrency) {
        if (_cancelRequests.contains(id)) {
          await _persist(record.copyWith(status: 'cancelled'));
          return;
        }
        if (_pauseRequests.contains(id)) {
          await _persist(record.copyWith(status: 'paused'));
          return;
        }

        final end = math.min(start + concurrency, plan.segments.length);
        final batch = <Future<void>>[];
        var addedInBatch = 0;
        for (var i = start; i < end; i++) {
          final target = File(p.join(dir.path, localNames[i]));
          batch.add(() async {
            if (await target.exists() && await target.length() > 0) return;
            await _downloadFile(plan.segments[i].uri, target, headers);
            addedInBatch++;
          }());
        }
        await Future.wait(batch);

        completedUnits = math.min(
          completedUnits + addedInBatch,
          plan.segments.length,
        );
        record = record.copyWith(
          status: 'downloading',
          completedUnits: completedUnits,
          clearError: true,
        );
        await _persist(record);
      }

      final localPlaylist = File(p.join(dir.path, 'local.m3u8'));
      await localPlaylist.writeAsString(
        buildLocalPlaylist(plan, keyFiles: keyFiles, localNames: localNames),
        flush: true,
      );

      await _persist(
        record.copyWith(
          status: 'completed',
          completedUnits: plan.segments.length,
          clearError: true,
        ),
      );
    } catch (e) {
      final current = _find(id);
      if (current != null) {
        final status = _cancelRequests.contains(id)
            ? 'cancelled'
            : (_pauseRequests.contains(id) ? 'paused' : 'failed');
        await _persist(
          current.copyWith(status: status, errorMessage: _friendlyError(e)),
        );
      }
    } finally {
      _running.remove(id);
      _pauseRequests.remove(id);
      _cancelRequests.remove(id);
      notifyListeners();
      if (_restartRequests.remove(id)) {
        final current = _find(id);
        if (current != null &&
            current.status != 'completed' &&
            current.status != 'cancelled' &&
            !_removed.contains(id)) {
          unawaited(_runTask(id));
        }
      }
    }
  }

  Future<ParsedHlsPlaylist?> _restorePlan(DownloadRecord record) async {
    try {
      final sourceFile = File(p.join(record.localPath, _sourceFileName));
      if (!await sourceFile.exists()) return null;
      final raw = jsonDecode(await sourceFile.readAsString());
      if (raw is! Map<String, dynamic>) return null;
      final url = (raw['streamUrl'] ?? '').toString();
      final headers = <String, String>{};
      final rawHeaders = raw['headers'];
      if (rawHeaders is Map) {
        rawHeaders.forEach((key, value) {
          headers[key.toString()] = value.toString();
        });
      }
      final uri = Uri.tryParse(url);
      if (uri == null) return null;
      _headersByTask[record.id] = headers;

      var playlistUri = uri;
      var content = await _fetchText(uri, headers);
      ensureCacheable(content);
      final parsed = parseMediaPlaylist(content, playlistUri);
      if (parsed.variants.isNotEmpty) {
        final best = selectBestVariant(parsed.variants);
        if (best == null) return null;
        playlistUri = best.uri;
        content = await _fetchText(best.uri, headers);
        ensureCacheable(content);
      }
      return parseMediaPlaylist(content, playlistUri);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeSource(
    Directory dir, {
    required String streamUrl,
    required Map<String, String> headers,
    String? workId,
    required String title,
    String? episodeLabel,
    required MediaChannel channel,
  }) async {
    final file = File(p.join(dir.path, _sourceFileName));
    await file.writeAsString(
      jsonEncode({
        'streamUrl': streamUrl,
        'headers': headers,
        'workId': workId,
        'title': title,
        'episodeLabel': episodeLabel,
        'channel': channel.key,
        'createdAtMs': DateTime.now().millisecondsSinceEpoch,
      }),
      flush: true,
    );
  }

  Future<Map<Uri, String>> _downloadKeys(
    ParsedHlsPlaylist playlist,
    Directory dir,
    Map<String, String> headers,
  ) async {
    final keyUris = <Uri>{};
    for (final segment in playlist.segments) {
      if (segment.keyUri != null) keyUris.add(segment.keyUri!);
    }
    final result = <Uri, String>{};
    var index = 0;
    for (final keyUri in keyUris) {
      final name = 'key_$index.bin';
      final file = File(p.join(dir.path, name));
      if (!await file.exists() || await file.length() == 0) {
        await _downloadFile(keyUri, file, headers);
      }
      result[keyUri] = name;
      index++;
    }
    return result;
  }

  Future<String> _fetchText(Uri uri, Map<String, String> headers) async {
    try {
      final resp = await _dio.get<String>(
        uri.toString(),
        options: Options(headers: headers, responseType: ResponseType.plain),
      );
      final body = resp.data ?? '';
      if (body.trim().isEmpty) {
        throw const M3u8DownloadException('M3U8 清单内容为空');
      }
      return body;
    } on DioException catch (e) {
      throw M3u8DownloadException(
        '获取 M3U8 清单失败（HTTP ${e.response?.statusCode ?? '?'}）：${e.message ?? '网络异常'}',
      );
    }
  }

  Future<void> _downloadFile(
    Uri uri,
    File target,
    Map<String, String> headers,
  ) async {
    if (!await target.parent.exists()) {
      await target.parent.create(recursive: true);
    }
    // 先写临时文件再原子重命名，避免中断留下的半截分片被误判为已完成
    final temp = File('${target.path}.part');
    try {
      await _dio.download(
        uri.toString(),
        temp.path,
        options: Options(headers: headers),
      );
      if (!await temp.exists() || await temp.length() == 0) {
        throw M3u8DownloadException('分片下载为空：${uri.pathSegments.last}');
      }
      if (await target.exists()) {
        await target.delete();
      }
      await temp.rename(target.path);
    } catch (e) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  static String _friendlyError(Object error) {
    if (error is DrmProtectedException || error is M3u8DownloadException) {
      return error.toString();
    }
    if (error is DioException) {
      return '网络请求失败：${error.message ?? error.type.name}';
    }
    if (error is FileSystemException) {
      return '磁盘写入失败：${error.message}';
    }
    return '缓存失败：$error';
  }
}
