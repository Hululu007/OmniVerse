import 'dart:collection';
import 'dart:convert';

import 'package:dio/dio.dart';

/// 单条字幕（毫秒级起止时间 + 原文 + 可选 AI 中文译文）
class SubtitleCue {
  final int startMs;
  final int endMs;
  final String text;
  final String translatedText;

  const SubtitleCue({
    required this.startMs,
    required this.endMs,
    required this.text,
    this.translatedText = '',
  });

  double get startSec => startMs / 1000.0;
  double get endSec => endMs / 1000.0;

  bool get hasTranslation => translatedText.trim().isNotEmpty;

  Duration get start => Duration(milliseconds: startMs);
  Duration get end => Duration(milliseconds: endMs);

  SubtitleCue copyWith({
    int? startMs,
    int? endMs,
    String? text,
    String? translatedText,
  }) {
    return SubtitleCue(
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      text: text ?? this.text,
      translatedText: translatedText ?? this.translatedText,
    );
  }

  Map<String, dynamic> toJson() => {
        'startMs': startMs,
        'endMs': endMs,
        'text': text,
        'translatedText': translatedText,
      };

  factory SubtitleCue.fromJson(Map<String, dynamic> json) => SubtitleCue(
        startMs: (json['startMs'] as num?)?.toInt() ?? 0,
        endMs: (json['endMs'] as num?)?.toInt() ?? 0,
        text: (json['text'] ?? '').toString(),
        translatedText: (json['translatedText'] ?? '').toString(),
      );

  @override
  String toString() =>
      'SubtitleCue($startMs-$endMs, $text => $translatedText)';
}

/// AI 双语字幕接口配置
class AiSubtitleConfig {
  final String baseUrl;
  final String apiKey;
  final String model;

  const AiSubtitleConfig({
    this.baseUrl = '',
    this.apiKey = '',
    this.model = 'gpt-4o-mini',
  });

  bool get isConfigured =>
      baseUrl.trim().isNotEmpty &&
      apiKey.trim().isNotEmpty &&
      model.trim().isNotEmpty;

  String get endpoint {
    final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) return '';
    return base.endsWith('/chat/completions')
        ? base
        : '$base/chat/completions';
  }
}

class AiSubtitleException implements Exception {
  final String message;

  const AiSubtitleException(this.message);

  @override
  String toString() => message;
}

/// AI 实时双语字幕服务：
/// 1. 纯 Dart 解析 `.srt` / `.vtt`；
/// 2. 按播放位置查找字幕句；
/// 3. 按窗口批量调用 OpenAI 兼容 Chat API 翻译，内存 LRU 缓存避免重复计费。
class LiveAiSubtitleService {
  LiveAiSubtitleService({Dio? dio, int cacheCapacity = 400})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
              ),
            ),
        _cacheCapacity = cacheCapacity;

  final Dio _dio;
  final int _cacheCapacity;

  /// LinkedHashMap 天然维持插入顺序，用于实现 LRU
  final LinkedHashMap<String, String> _translationCache = LinkedHashMap();

  int get cacheSize => _translationCache.length;

  void clearCache() => _translationCache.clear();

  Future<void> dispose() async {
    _dio.close(force: true);
  }

  /// 解析 `.srt` / `.vtt`（同时兼容 `,` 与 `.` 毫秒分隔符）
  static List<SubtitleCue> parseSubtitleContent(String raw) {
    if (raw.trim().isEmpty) return const [];
    final normalized = raw
        .replaceFirst('\uFEFF', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');

    final cues = <SubtitleCue>[];
    final blocks = normalized.split(RegExp(r'\n{2,}'));
    final timeLineRegex = RegExp(
      r'((?:\d{1,3}:)?\d{1,2}:\d{2}[.,]\d{1,3})\s*-->\s*((?:\d{1,3}:)?\d{1,2}:\d{2}[.,]\d{1,3})',
    );

    for (final block in blocks) {
      final lines = block.split('\n');
      var timeLineIndex = -1;
      RegExpMatch? match;
      for (var i = 0; i < lines.length; i++) {
        final m = timeLineRegex.firstMatch(lines[i]);
        if (m != null) {
          timeLineIndex = i;
          match = m;
          break;
        }
      }
      if (match == null || timeLineIndex < 0) continue;

      final startMs = _parseTimecode(match.group(1) ?? '');
      final endMs = _parseTimecode(match.group(2) ?? '');
      if (startMs == null) continue;

      final textLines = <String>[];
      for (var i = timeLineIndex + 1; i < lines.length; i++) {
        final cleaned = _stripMarkup(lines[i]);
        if (cleaned.isNotEmpty) textLines.add(cleaned);
      }
      if (textLines.isEmpty) continue;

      cues.add(
        SubtitleCue(
          startMs: startMs,
          endMs: (endMs == null || endMs <= startMs) ? startMs + 2000 : endMs,
          text: textLines.join('\n'),
        ),
      );
    }

    cues.sort((a, b) => a.startMs.compareTo(b.startMs));
    return cues;
  }

  /// 查找某个播放位置对应的字幕句（二分查找，O(log n)）
  static SubtitleCue? findCueAt(List<SubtitleCue> cues, Duration position) {
    if (cues.isEmpty) return null;
    final ms = position.inMilliseconds;
    var low = 0;
    var high = cues.length - 1;
    var candidate = -1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (cues[mid].startMs <= ms) {
        candidate = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    if (candidate < 0) return null;
    // 允许少量重叠，向前回溯最多 3 句寻找覆盖当前位置的字幕
    for (var i = candidate; i >= 0 && i > candidate - 3; i--) {
      final cue = cues[i];
      if (ms >= cue.startMs && ms <= cue.endMs) return cue;
    }
    return null;
  }

  /// 批量翻译窗口内字幕，返回带译文的字幕列表
  Future<List<SubtitleCue>> translateWindow({
    required List<SubtitleCue> cues,
    required int startIndex,
    required AiSubtitleConfig config,
    int windowSize = 6,
  }) async {
    if (cues.isEmpty) return cues;
    if (!config.isConfigured) {
      throw const AiSubtitleException('请先在「设置 → AI 双语字幕」配置接口地址与 API Key');
    }
    final from = startIndex.clamp(0, cues.length);
    final to = (from + windowSize).clamp(from, cues.length);
    if (from >= to) return cues;

    final window = cues.sublist(from, to);
    final missingIndices = <int>[];
    final missingTexts = <String>[];
    for (var i = 0; i < window.length; i++) {
      if (window[i].hasTranslation) continue;
      final cached = _cacheGet(config.model, window[i].text);
      if (cached != null) continue;
      missingIndices.add(i);
      missingTexts.add(window[i].text);
    }

    if (missingTexts.isNotEmpty) {
      final translations = await _requestTranslations(
        texts: missingTexts,
        config: config,
      );
      for (var i = 0; i < missingIndices.length; i++) {
        final translated = i < translations.length ? translations[i] : '';
        if (translated.trim().isEmpty) continue;
        _cachePut(config.model, missingTexts[i], translated);
      }
    }

    final result = List<SubtitleCue>.of(cues);
    for (var i = 0; i < window.length; i++) {
      final cue = window[i];
      if (cue.hasTranslation) continue;
      final translated = _cacheGet(config.model, cue.text);
      if (translated != null && translated.trim().isNotEmpty) {
        result[from + i] = cue.copyWith(translatedText: translated);
      }
    }
    return result;
  }

  String? _cacheGet(String model, String text) {
    final key = '$model::${text.trim()}';
    final value = _translationCache.remove(key);
    if (value == null) return null;
    // 命中后重新插入，维持 LRU 顺序
    _translationCache[key] = value;
    return value;
  }

  void _cachePut(String model, String text, String translated) {
    final key = '$model::${text.trim()}';
    _translationCache.remove(key);
    _translationCache[key] = translated;
    while (_translationCache.length > _cacheCapacity) {
      _translationCache.remove(_translationCache.keys.first);
    }
  }

  Future<List<String>> _requestTranslations({
    required List<String> texts,
    required AiSubtitleConfig config,
  }) async {
    const systemPrompt =
        '你是专业的影视字幕翻译。请把用户给出的每条字幕逐条翻译成简体中文，'
        '保持原有顺序与条目数量，保留人名与专有名词，不要合并或拆分条目。'
        '只输出 JSON 对象：{"translations": ["译文1", "译文2"]}，不要输出任何解释。';
    final userContent = jsonEncode({'lines': texts});

    try {
      final resp = await _dio.post<dynamic>(
        config.endpoint,
        data: {
          'model': config.model.trim(),
          'temperature': 0.2,
          'messages': [
            {'role': 'system', 'content': systemPrompt},
            {'role': 'user', 'content': userContent},
          ],
        },
        options: Options(
          headers: {
            'Authorization': 'Bearer ${config.apiKey.trim()}',
            'Content-Type': 'application/json',
          },
        ),
      );
      final data = resp.data;
      final content = _extractMessageContent(data);
      if (content.isEmpty) {
        throw const AiSubtitleException('AI 字幕接口返回内容为空');
      }
      final decoded = _decodeTranslations(content);
      return List<String>.generate(
        texts.length,
        (i) => i < decoded.length ? decoded[i] : '',
      );
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 403) {
        throw const AiSubtitleException('AI 字幕接口鉴权失败，请检查 API Key');
      }
      throw AiSubtitleException(
        'AI 字幕翻译失败（HTTP ${code ?? '?'}）：${e.message ?? '网络异常'}',
      );
    } on AiSubtitleException {
      rethrow;
    } catch (e) {
      throw AiSubtitleException('AI 字幕翻译异常：$e');
    }
  }

  static String _extractMessageContent(dynamic data) {
    if (data is String) return data;
    if (data is! Map) return '';
    final choices = data['choices'];
    if (choices is List && choices.isNotEmpty) {
      final first = choices.first;
      if (first is Map) {
        final message = first['message'];
        if (message is Map && message['content'] != null) {
          return message['content'].toString();
        }
        final text = first['text'];
        if (text != null) return text.toString();
      }
    }
    final content = data['content'];
    return content?.toString() ?? '';
  }

  static List<String> _decodeTranslations(String content) {
    var raw = content.trim();
    if (raw.startsWith('```')) {
      raw = raw.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      raw = raw.replaceFirst(RegExp(r'\s*```$'), '');
    }
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final decoded = jsonDecode(raw.substring(start, end + 1));
        if (decoded is Map && decoded['translations'] is List) {
          return (decoded['translations'] as List)
              .map((e) => e?.toString() ?? '')
              .toList();
        }
      } catch (_) {}
    }
    final listStart = raw.indexOf('[');
    final listEnd = raw.lastIndexOf(']');
    if (listStart >= 0 && listEnd > listStart) {
      try {
        final decoded = jsonDecode(raw.substring(listStart, listEnd + 1));
        if (decoded is List) {
          return decoded.map((e) => e?.toString() ?? '').toList();
        }
      } catch (_) {}
    }
    // 最后兜底：按行拆分（部分兼容接口会直接返回逐行译文）
    return raw
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  static int? _parseTimecode(String raw) {
    final match = RegExp(
      r'^(?:(\d{1,3}):)?(\d{1,2}):(\d{2})[.,](\d{1,3})$',
    ).firstMatch(raw.trim());
    if (match == null) return null;
    final hours = int.tryParse(match.group(1) ?? '0') ?? 0;
    final minutes = int.tryParse(match.group(2) ?? '0') ?? 0;
    final seconds = int.tryParse(match.group(3) ?? '0') ?? 0;
    final rawMillis = match.group(4) ?? '0';
    final millis = int.tryParse(rawMillis.padRight(3, '0').substring(0, 3)) ?? 0;
    return ((hours * 60 + minutes) * 60 + seconds) * 1000 + millis;
  }

  static String _stripMarkup(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return '';
    text = text.replaceAll(RegExp(r'<[^>]*>'), '');
    text = text.replaceAll(RegExp(r'\{[^}]*\}'), '');
    text = text
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&');
    text = text.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
    return text == '-' ? '' : text;
  }
}
