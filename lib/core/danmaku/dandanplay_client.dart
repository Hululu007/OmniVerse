import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// 弹幕显示模式
enum DanmakuMode {
  scroll('scroll', '滚动'),
  top('top', '顶部'),
  bottom('bottom', '底部');

  final String key;
  final String label;

  const DanmakuMode(this.key, this.label);

  /// 弹弹Play / B 站弹幕模式位：1-3 滚动，4 底部，5 顶部
  static DanmakuMode fromCode(int code) {
    return switch (code) {
      4 => DanmakuMode.bottom,
      5 => DanmakuMode.top,
      _ => DanmakuMode.scroll,
    };
  }

  static DanmakuMode fromKey(String? raw) {
    for (final mode in DanmakuMode.values) {
      if (mode.key == raw) return mode;
    }
    return DanmakuMode.scroll;
  }

  int get code => switch (this) {
        DanmakuMode.scroll => 1,
        DanmakuMode.bottom => 4,
        DanmakuMode.top => 5,
      };
}

/// 单条弹幕（时间、轨道模式、RGB 颜色、文本）
class DanmakuItem implements Comparable<DanmakuItem> {
  final double timeSec;
  final DanmakuMode mode;

  /// 0xRRGGBB 形式的 RGB 色值
  final int colorValue;
  final String text;

  const DanmakuItem({
    required this.timeSec,
    this.mode = DanmakuMode.scroll,
    this.colorValue = 0xFFFFFF,
    required this.text,
  });

  bool get isStatic => mode != DanmakuMode.scroll;

  /// 归一化的 24 位色值，防止解析出越界色号
  int get safeColorValue => colorValue & 0xFFFFFF;

  @override
  int compareTo(DanmakuItem other) {
    final byTime = timeSec.compareTo(other.timeSec);
    if (byTime != 0) return byTime;
    return text.compareTo(other.text);
  }

  DanmakuItem copyWith({
    double? timeSec,
    DanmakuMode? mode,
    int? colorValue,
    String? text,
  }) {
    return DanmakuItem(
      timeSec: timeSec ?? this.timeSec,
      mode: mode ?? this.mode,
      colorValue: colorValue ?? this.colorValue,
      text: text ?? this.text,
    );
  }

  @override
  String toString() =>
      'DanmakuItem(${timeSec.toStringAsFixed(2)}s, ${mode.key}, '
      '0x${safeColorValue.toRadixString(16).padLeft(6, '0')}, $text)';
}

/// 弹弹Play 分集搜索结果
class DanmakuEpisode {
  final int animeId;
  final String animeTitle;
  final int episodeId;
  final String episodeTitle;

  const DanmakuEpisode({
    required this.animeId,
    required this.animeTitle,
    required this.episodeId,
    required this.episodeTitle,
  });

  @override
  String toString() => '$animeTitle · $episodeTitle (#$episodeId)';
}

/// 弹弹Play 接口异常（网络、签名或返回体异常）
class DanmakuApiException implements Exception {
  final String message;
  final int? statusCode;

  const DanmakuApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

/// 纯 Dart SHA-256 实现（不依赖任何原生密码学插件）
class DartSha256 {
  DartSha256._();

  static const List<int> _k = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
    0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
    0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
    0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
    0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
    0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  static int _rotr(int value, int bits) {
    final v = value & 0xFFFFFFFF;
    return ((v >> bits) | (v << (32 - bits))) & 0xFFFFFFFF;
  }

  /// 返回 32 字节摘要
  static Uint8List digest(List<int> input) {
    final bitLength = input.length * 8;
    final totalLength = ((input.length + 9 + 63) ~/ 64) * 64;
    final buffer = Uint8List(totalLength);
    buffer.setRange(0, input.length, input);
    buffer[input.length] = 0x80;

    final view = ByteData.view(buffer.buffer);
    // 64 位大端写入消息位长度（低 32 位 + 高 32 位，避免超长消息溢出）
    view.setUint32(totalLength - 8, (bitLength ~/ 0x100000000) & 0xFFFFFFFF);
    view.setUint32(totalLength - 4, bitLength & 0xFFFFFFFF);

    var h0 = 0x6a09e667;
    var h1 = 0xbb67ae85;
    var h2 = 0x3c6ef372;
    var h3 = 0xa54ff53a;
    var h4 = 0x510e527f;
    var h5 = 0x9b05688c;
    var h6 = 0x1f83d9ab;
    var h7 = 0x5be0cd19;

    final w = List<int>.filled(64, 0);
    for (var offset = 0; offset < totalLength; offset += 64) {
      for (var i = 0; i < 16; i++) {
        w[i] = view.getUint32(offset + i * 4);
      }
      for (var i = 16; i < 64; i++) {
        final s0 = _rotr(w[i - 15], 7) ^
            _rotr(w[i - 15], 18) ^
            (w[i - 15] >> 3);
        final s1 = _rotr(w[i - 2], 17) ^
            _rotr(w[i - 2], 19) ^
            (w[i - 2] >> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
      }

      var a = h0;
      var b = h1;
      var c = h2;
      var d = h3;
      var e = h4;
      var f = h5;
      var g = h6;
      var h = h7;

      for (var i = 0; i < 64; i++) {
        final sigma1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
        final choose = (e & f) ^ ((~e & 0xFFFFFFFF) & g);
        final temp1 = (h + sigma1 + choose + _k[i] + w[i]) & 0xFFFFFFFF;
        final sigma0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
        final majority = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (sigma0 + majority) & 0xFFFFFFFF;
        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xFFFFFFFF;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xFFFFFFFF;
      }

      h0 = (h0 + a) & 0xFFFFFFFF;
      h1 = (h1 + b) & 0xFFFFFFFF;
      h2 = (h2 + c) & 0xFFFFFFFF;
      h3 = (h3 + d) & 0xFFFFFFFF;
      h4 = (h4 + e) & 0xFFFFFFFF;
      h5 = (h5 + f) & 0xFFFFFFFF;
      h6 = (h6 + g) & 0xFFFFFFFF;
      h7 = (h7 + h) & 0xFFFFFFFF;
    }

    final out = Uint8List(32);
    final outView = ByteData.view(out.buffer);
    final words = [h0, h1, h2, h3, h4, h5, h6, h7];
    for (var i = 0; i < words.length; i++) {
      outView.setUint32(i * 4, words[i]);
    }
    return out;
  }

  static String hex(List<int> input) {
    return digest(input)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static String hexOfString(String input) => hex(utf8.encode(input));
}

/// 弹弹Play 开放 API v2 客户端（纯 Dart 签名 + 弹幕解析）
///
/// 签名规则：`base64(sha256(appId + timestamp + path + appSecret))`
class DandanplayClient {
  final Dio _dio;
  final String appId;
  final String appSecret;
  final String baseUrl;

  /// 最近一次请求的降级提示（未配置凭证、签名降级等），供 UI 展示
  String? lastNotice;

  DandanplayClient({
    String? appId,
    String? appSecret,
    String baseUrl = 'https://api.dandanplay.net',
    Dio? dio,
  })  : appId = (appId ?? '').trim(),
        appSecret = (appSecret ?? '').trim(),
        baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), ''),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 16),
              ),
            );

  bool get hasCredentials => appId.isNotEmpty && appSecret.isNotEmpty;

  /// 原始摘要字节（标准 SHA-256，可直接与 RFC 测试向量比对）
  static Uint8List sha256Bytes(List<int> input) => DartSha256.digest(input);

  static String sha256Hex(String input) => DartSha256.hexOfString(input);

  /// 生成弹弹Play v2 请求签名
  static String buildSignature({
    required String appId,
    required int timestamp,
    required String path,
    required String appSecret,
  }) {
    final raw = '$appId$timestamp$path$appSecret';
    return base64Encode(sha256Bytes(utf8.encode(raw)));
  }

  Map<String, String> _headersFor(
    String path,
    String? overrideAppId,
    String? overrideAppSecret,
  ) {
    final id = (overrideAppId ?? appId).trim();
    final secret = (overrideAppSecret ?? appSecret).trim();
    if (id.isEmpty || secret.isEmpty) {
      lastNotice = '未配置弹弹Play AppId / AppSecret，已降级为匿名请求';
      return const {'Accept': 'application/json'};
    }
    final timestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    lastNotice = null;
    return {
      'Accept': 'application/json',
      'X-AppId': id,
      'X-Timestamp': '$timestamp',
      'X-Signature': buildSignature(
        appId: id,
        timestamp: timestamp,
        path: path,
        appSecret: secret,
      ),
    };
  }

  Future<Map<String, dynamic>> _getJson(
    String path,
    String? overrideAppId,
    String? overrideAppSecret,
  ) async {
    try {
      final resp = await _dio.get<dynamic>(
        '$baseUrl$path',
        options: Options(
          headers: _headersFor(path, overrideAppId, overrideAppSecret),
          responseType: ResponseType.plain,
        ),
      );
      final raw = resp.data;
      if (raw is Map<String, dynamic>) return raw;
      if (raw is String && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) return decoded;
      }
      throw const DanmakuApiException('弹弹Play 返回内容不是有效 JSON');
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 403) {
        throw DanmakuApiException(
          '弹弹Play 签名校验失败，请检查 AppId / AppSecret',
          statusCode: code,
        );
      }
      throw DanmakuApiException(
        '弹弹Play 请求失败：${e.message ?? '网络异常'}',
        statusCode: code,
      );
    } on DanmakuApiException {
      rethrow;
    } catch (e) {
      throw DanmakuApiException('弹弹Play 请求异常：$e');
    }
  }

  /// 搜索番剧与分集，返回可用的 episodeId 列表
  Future<List<DanmakuEpisode>> searchEpisodes(
    String keyword, {
    String? appId,
    String? appSecret,
  }) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return const [];
    final path =
        '/api/v2/search/episodes?anime=${Uri.encodeQueryComponent(trimmed)}';
    final json = await _getJson(path, appId, appSecret);

    final result = <DanmakuEpisode>[];
    final animes = json['animes'];
    if (animes is! List) return const [];

    for (final anime in animes) {
      if (anime is! Map) continue;
      final animeId = _asInt(anime['animeId']);
      final animeTitle = (anime['animeTitle'] ?? '').toString();
      final episodes = anime['episodes'];
      if (episodes is! List) continue;
      for (final ep in episodes) {
        if (ep is! Map) continue;
        final episodeId = _asInt(ep['episodeId']);
        if (episodeId <= 0) continue;
        result.add(
          DanmakuEpisode(
            animeId: animeId,
            animeTitle: animeTitle,
            episodeId: episodeId,
            episodeTitle: (ep['episodeTitle'] ?? '').toString(),
          ),
        );
      }
    }
    return result;
  }

  /// 拉取指定分集弹幕（`withRelated=true` 合并关联剧集弹幕）
  Future<List<DanmakuItem>> fetchComments(
    int episodeId, {
    String? appId,
    String? appSecret,
  }) async {
    if (episodeId <= 0) return const [];
    final path = '/api/v2/comment/$episodeId?withRelated=true';
    final json = await _getJson(path, appId, appSecret);
    return parseCommentJson(json);
  }

  /// 解析弹弹Play 弹幕 JSON（兼容 `{"comments": [...]}` 与单条结构）
  static List<DanmakuItem> parseCommentJson(Map<String, dynamic> json) {
    final rawComments = json['comments'];
    final result = <DanmakuItem>[];

    void addOne(dynamic entry) {
      if (entry is! Map) return;
      final p = (entry['p'] ?? '').toString().trim();
      final text = (entry['m'] ?? entry['text'] ?? '').toString();
      if (p.isEmpty || text.trim().isEmpty) return;
      final parts = p.split(',');
      if (parts.length < 3) return;
      final timeSec = double.tryParse(parts[0].trim());
      final modeCode = int.tryParse(parts[1].trim()) ?? 1;
      final color = _parseColor(parts[2].trim());
      if (timeSec == null || timeSec.isNaN || timeSec < 0) return;
      result.add(
        DanmakuItem(
          timeSec: timeSec,
          mode: DanmakuMode.fromCode(modeCode),
          colorValue: color,
          text: _normalizeText(text),
        ),
      );
    }

    if (rawComments is List) {
      for (final entry in rawComments) {
        addOne(entry);
      }
    } else {
      addOne(json);
    }

    result.sort();
    return result;
  }

  /// 解析 B 站 `.xml` 弹幕文件（支持本地导入）
  static List<DanmakuItem> parseBiliXml(String xml) {
    final regex = RegExp(
      r'<d\s+[^>]*p="([^"]*)"[^>]*>([\s\S]*?)</d>',
      caseSensitive: false,
    );
    final result = <DanmakuItem>[];
    for (final match in regex.allMatches(xml)) {
      final p = (match.group(1) ?? '').trim();
      final text = _unescapeXml(match.group(2) ?? '').trim();
      if (p.isEmpty || text.isEmpty) continue;
      final parts = p.split(',');
      if (parts.length < 4) continue;
      final timeSec = double.tryParse(parts[0].trim());
      final modeCode = int.tryParse(parts[1].trim()) ?? 1;
      final color = _parseColor(parts[3].trim());
      if (timeSec == null || timeSec.isNaN || timeSec < 0) continue;
      result.add(
        DanmakuItem(
          timeSec: timeSec,
          mode: DanmakuMode.fromCode(modeCode),
          colorValue: color,
          text: _normalizeText(text),
        ),
      );
    }
    result.sort();
    return result;
  }

  static int _asInt(dynamic raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString() ?? '') ?? 0;
  }

  static int _parseColor(String raw) {
    if (raw.isEmpty) return 0xFFFFFF;
    var value = raw.trim();
    if (value.startsWith('#')) {
      return (int.tryParse(value.substring(1), radix: 16) ?? 0xFFFFFF) & 0xFFFFFF;
    }
    if (value.toLowerCase().startsWith('0x')) {
      return (int.tryParse(value.substring(2), radix: 16) ?? 0xFFFFFF) & 0xFFFFFF;
    }
    // 纯数字按十进制色号解析；含 a-f 才视为十六进制
    final hasHexAlpha = RegExp(r'[a-fA-F]').hasMatch(value);
    final parsed = hasHexAlpha
        ? int.tryParse(value, radix: 16)
        : int.tryParse(value) ?? int.tryParse(value, radix: 16);
    if (parsed == null || parsed < 0) return 0xFFFFFF;
    return parsed & 0xFFFFFF;
  }

  static String _normalizeText(String raw) {
    return raw.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
  }

  static String _unescapeXml(String raw) {
    return raw
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&');
  }
}
