import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/danmaku/dandanplay_client.dart';
import '../../core/models/progress.dart';
import '../../core/player/anime4k_shader_manager.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/live_ai_subtitle_service.dart';
import '../../core/services/m3u8_downloader_service.dart';
import '../../core/sources/source_adapter.dart';
import '../../core/storage/omni_database.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import 'danmaku_overlay.dart';

/// OmniVerse 原生增强播放器（基于 media_kit / libmpv）
/// 支持断点续播、倍速、锐化、Anime4K 超分、实时弹幕、AI 双语字幕、
/// M3U8 离线缓存与 Windows 键鼠快捷键
class NativePlayerPage extends ConsumerStatefulWidget {
  final String workId;
  final String title;
  final String streamUrl;
  final Map<String, String> headers;
  final List<EpisodeRef> episodes;
  final int initialEpisodeIndex;
  final Future<PlayableResource> Function(EpisodeRef ep)? onResolveEpisode;

  /// 可选的独立音轨（DASH 音视频分离源的音频地址），由 libmpv 以
  /// `audio-files` 属性外挂合流；失败时静默忽略，不影响主视频播放。
  final Uri? separateAudio;

  const NativePlayerPage({
    super.key,
    required this.workId,
    required this.title,
    required this.streamUrl,
    this.headers = const {},
    this.episodes = const [],
    this.initialEpisodeIndex = 0,
    this.onResolveEpisode,
    this.separateAudio,
  });

  @override
  ConsumerState<NativePlayerPage> createState() => _NativePlayerPageState();
}

class _NativePlayerPageState extends ConsumerState<NativePlayerPage> {
  late final Player _player;
  late final VideoController _videoController;
  final FocusNode _focusNode = FocusNode();

  late int _epIndex;
  double _rate = 1.0;
  bool _sharpness = false;
  bool _playing = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String _currentUrl = '';
  Map<String, String> _currentHeaders = const {};

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<bool>? _playingSub;

  // ---- 弹幕 ----
  List<DanmakuItem> _danmaku = const [];
  DanmakuConfig _danmakuConfig = const DanmakuConfig(enabled: false);
  List<DanmakuEpisode> _danmakuSearchResults = const [];
  bool _danmakuLoading = false;
  String? _danmakuStatus;
  DandanplayClient? _danmakuClient;

  // ---- Anime4K ----
  Anime4kMode _anime4kMode = Anime4kMode.off;

  // ---- 字幕 ----
  List<SubtitleCue> _subtitleCues = const [];
  String? _subtitleFileName;
  bool _aiSubtitleEnabled = false;
  bool _translating = false;
  int _lastTranslateIndex = -1;
  int _lastTranslateAtMs = 0;
  String? _subtitleStatus;
  LiveAiSubtitleService? _subtitleService;

  @override
  void initState() {
    super.initState();
    _epIndex = widget.initialEpisodeIndex;
    final settings = ref.read(omniSettingsProvider);
    _anime4kMode = Anime4kMode.fromKey(settings.anime4kMode);
    _currentUrl = widget.streamUrl;
    _currentHeaders = widget.headers;

    _player = Player();
    _videoController = VideoController(_player);

    _posSub = _player.stream.position.listen(_onPosition);
    _durSub = _player.stream.duration.listen((d) {
      if (mounted) setState(() => _duration = d);
    });
    _playingSub = _player.stream.playing.listen((playing) {
      if (mounted) setState(() => _playing = playing);
    });

    _openStream(
      widget.streamUrl,
      widget.headers,
      restoreProgress: true,
      separateAudio: widget.separateAudio,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoMatchDanmaku();
    });
  }

  void _onPosition(Duration position) {
    if (!mounted) return;
    setState(() => _position = position);
    _maybeTranslateSubtitles();
  }

  Future<void> _openStream(
    String url,
    Map<String, String> headers, {
    bool restoreProgress = false,
    Uri? separateAudio,
  }) async {
    _currentUrl = url;
    _currentHeaders = headers;
    await _player.open(
      Media(url, httpHeaders: headers.isEmpty ? null : headers),
    );
    if (separateAudio != null) {
      await _attachSeparateAudio(separateAudio);
    }
    await _player.setRate(_rate);
    await _applySharpness(_sharpness);
    await Anime4kShaderManager.instance.applyToPlayer(
      _player.platform,
      _anime4kMode,
    );

    if (restoreProgress) {
      final saved = await OmniDatabase.instance.getProgress(widget.workId);
      if (saved != null &&
          saved.episodeIndex == _epIndex &&
          saved.positionSec > 5) {
        await _player.seek(Duration(seconds: saved.positionSec));
      }
    }
  }

  /// 外挂独立音轨：不同平台后端属性支持不一致，统一以动态调用兜底，
  /// 失败时只记录日志，绝不打断主视频播放。
  Future<void> _attachSeparateAudio(Uri audioUrl) async {
    try {
      final platform = _player.platform;
      await (platform as dynamic).setProperty(
        'audio-files',
        audioUrl.toString(),
      );
    } catch (_) {
      // 当前平台后端不支持 audio-files 属性，静默降级
    }
  }

  Future<void> _applySharpness(bool enable) async {
    if (mounted) setState(() => _sharpness = enable);
    try {
      if (_player.platform is NativePlayer) {
        await (_player.platform as NativePlayer).setProperty(
          'sharpen',
          enable ? '1.1' : '0',
        );
      }
    } catch (_) {
      // 非 libmpv 后端不支持 sharpen 属性
    }
  }

  Future<void> _saveProgress() async {
    if (_position.inSeconds <= 3) return;
    final label =
        widget.episodes.isNotEmpty && _epIndex < widget.episodes.length
            ? widget.episodes[_epIndex].title
            : null;
    await OmniDatabase.instance.upsertProgress(
      MediaProgress(
        workId: widget.workId,
        episodeIndex: _epIndex,
        episodeLabel: label,
        positionSec: _position.inSeconds,
        durationSec: _duration.inSeconds,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<void> _switchEpisode(int idx) async {
    if (idx < 0 || idx >= widget.episodes.length) return;
    await _saveProgress();
    final ep = widget.episodes[idx];
    setState(() => _epIndex = idx);

    if (widget.onResolveEpisode != null) {
      final res = await widget.onResolveEpisode!(ep);
      if (res is NativeStream) {
        await _openStream(
          res.url.toString(),
          res.headers,
          separateAudio: res.separateAudio,
        );
        return;
      }
    }
    await _openStream(ep.remoteKey, widget.headers);
  }

  String? get _episodeLabel =>
      widget.episodes.isNotEmpty && _epIndex < widget.episodes.length
          ? widget.episodes[_epIndex].title
          : null;

  String _formatDuration(Duration d) {
    final total = d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  // ---------------- 弹幕 ----------------

  DandanplayClient _client() {
    final settings = ref.read(omniSettingsProvider);
    return _danmakuClient ??= DandanplayClient(
      appId: settings.dandanAppId,
      appSecret: settings.dandanAppSecret,
    );
  }

  Future<void> _autoMatchDanmaku() async {
    final settings = ref.read(omniSettingsProvider);
    if (settings.dandanAppId.trim().isEmpty ||
        settings.dandanAppSecret.trim().isEmpty) {
      if (mounted) {
        setState(() {
          _danmakuStatus = '未配置弹弹Play凭证，可手动搜索或导入本地 XML';
        });
      }
      return;
    }
    if (widget.title.trim().isEmpty) return;

    try {
      final client = _client();
      final episodes = await client.searchEpisodes(widget.title);
      if (!mounted) return;
      if (episodes.isEmpty) {
        setState(() => _danmakuStatus = '未匹配到弹弹Play剧集');
        return;
      }
      final episode = _pickEpisode(episodes);
      if (episode == null) return;
      final comments = await client.fetchComments(episode.episodeId);
      if (!mounted) return;
      setState(() {
        _danmaku = comments;
        _danmakuConfig = _danmakuConfig.copyWith(enabled: true);
        _danmakuStatus =
            '已匹配 ${episode.animeTitle} · ${episode.episodeTitle}（${comments.length} 条）';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _danmakuStatus = '自动匹配失败：$e');
    }
  }

  DanmakuEpisode? _pickEpisode(List<DanmakuEpisode> episodes) {
    final label = _episodeLabel ?? '';
    final digits = RegExp(r'\d+').allMatches(label).map((m) => m.group(0)!).toList();
    if (digits.isNotEmpty) {
      for (final episode in episodes) {
        if (digits.any(episode.episodeTitle.contains)) return episode;
      }
    }
    return episodes.first;
  }

  Future<void> _loadEpisodeComments(DanmakuEpisode episode) async {
    setState(() {
      _danmakuLoading = true;
      _danmakuStatus = '正在拉取 ${episode.episodeTitle} 弹幕…';
    });
    try {
      final client = _client();
      final comments = await client.fetchComments(episode.episodeId);
      if (!mounted) return;
      setState(() {
        _danmaku = comments;
        _danmakuConfig = _danmakuConfig.copyWith(enabled: true);
        _danmakuLoading = false;
        _danmakuStatus = client.lastNotice ??
            '已加载 ${episode.animeTitle} · ${episode.episodeTitle}（${comments.length} 条）';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _danmakuLoading = false;
        _danmakuStatus = '弹幕加载失败：$e';
      });
    }
  }

  Future<void> _searchDanmaku(String keyword) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return;
    setState(() {
      _danmakuLoading = true;
      _danmakuStatus = '正在搜索「$trimmed」…';
    });
    try {
      final client = _client();
      final episodes = await client.searchEpisodes(trimmed);
      if (!mounted) return;
      setState(() {
        _danmakuSearchResults = episodes;
        _danmakuLoading = false;
        _danmakuStatus = episodes.isEmpty
            ? '未找到匹配剧集'
            : client.lastNotice ?? '找到 ${episodes.length} 个分集，点击即可加载';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _danmakuLoading = false;
        _danmakuStatus = '搜索失败：$e';
      });
    }
  }

  Future<String?> _pickFileText(List<String> extensions) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: extensions,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.first;
    final bytes = file.bytes;
    if (bytes != null) {
      return utf8.decode(bytes, allowMalformed: true);
    }
    final path = file.path;
    if (path == null) return null;
    return File(path).readAsString();
  }

  Future<void> _importDanmakuXml() async {
    try {
      final raw = await _pickFileText(['xml']);
      if (raw == null) return;
      final items = DandanplayClient.parseBiliXml(raw);
      if (!mounted) return;
      setState(() {
        _danmaku = items;
        _danmakuConfig = _danmakuConfig.copyWith(enabled: items.isNotEmpty);
        _danmakuStatus = items.isEmpty
            ? 'XML 中未解析到有效弹幕'
            : '已导入本地 XML 弹幕 ${items.length} 条';
      });
      if (!mounted) return;
      _toast(items.isEmpty ? '未解析到弹幕' : '已导入 ${items.length} 条弹幕');
    } catch (e) {
      if (mounted) _toast('导入弹幕失败：$e');
    }
  }

  Future<void> _openDanmakuPanel() async {
    final searchCtrl = TextEditingController(text: widget.title);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            void sync(VoidCallback change) {
              change();
              if (mounted) setState(() {});
              setSheetState(() {});
            }

            final maxHeight = MediaQuery.sizeOf(context).height * 0.78;
            return Padding(
              padding: EdgeInsets.only(
                left: 14,
                right: 14,
                bottom: MediaQuery.viewInsetsOf(context).bottom + 14,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                child: GlassSurface(
                  borderRadius: 26,
                  blurSigma: 30,
                  opacity: 0.14,
                  borderOpacity: 0.22,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Text(
                              '弹幕设置',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const Spacer(),
                            CupertinoSwitch(
                              value: _danmakuConfig.enabled,
                              activeTrackColor: OmniTheme.accentCyan,
                              onChanged: (v) => sync(
                                () => _danmakuConfig =
                                    _danmakuConfig.copyWith(enabled: v),
                              ),
                            ),
                          ],
                        ),
                        if ((_danmakuStatus ?? '').isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            _danmakuStatus!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: OmniTheme.textSecondary,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: searchCtrl,
                                textInputAction: TextInputAction.search,
                                decoration: const InputDecoration(
                                  hintText: '搜索番剧 / 分集名称',
                                  isDense: true,
                                ),
                                onSubmitted: (value) async {
                                  await _searchDanmaku(value);
                                  setSheetState(() {});
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            FilledButton(
                              onPressed: _danmakuLoading
                                  ? null
                                  : () async {
                                      final future =
                                          _searchDanmaku(searchCtrl.text);
                                      setSheetState(() {});
                                      await future;
                                      if (!context.mounted) return;
                                      setSheetState(() {});
                                    },
                              child: const Text('搜索'),
                            ),
                          ],
                        ),
                        if (_danmakuLoading)
                          const Padding(
                            padding: EdgeInsets.only(top: 10),
                            child: LinearProgressIndicator(minHeight: 2),
                          ),
                        if (_danmakuSearchResults.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final ep in _danmakuSearchResults.take(12))
                                ActionChip(
                                  label: Text(
                                    '${ep.animeTitle} · ${ep.episodeTitle}',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                  onPressed: () async {
                                    final future = _loadEpisodeComments(ep);
                                    setSheetState(() {});
                                    await future;
                                    if (!context.mounted) return;
                                    setSheetState(() {});
                                  },
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () async {
                                final future = _autoMatchDanmaku();
                                setSheetState(() {});
                                await future;
                                if (!context.mounted) return;
                                setSheetState(() {});
                              },
                              icon: const Icon(
                                CupertinoIcons.arrow_clockwise,
                                size: 16,
                              ),
                              label: const Text('自动匹配本集'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                await _importDanmakuXml();
                                setSheetState(() {});
                              },
                              icon: const Icon(
                                CupertinoIcons.folder,
                                size: 16,
                              ),
                              label: const Text('导入本地 XML'),
                            ),
                            Text(
                              '共 ${_danmaku.length} 条',
                              style: const TextStyle(
                                fontSize: 12,
                                color: OmniTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        _sliderRow(
                          label: '透明度',
                          value: _danmakuConfig.opacity,
                          min: 0.2,
                          max: 1.0,
                          divisions: 8,
                          display:
                              '${(_danmakuConfig.opacity * 100).round()}%',
                          onChanged: (v) => sync(
                            () => _danmakuConfig =
                                _danmakuConfig.copyWith(opacity: v),
                          ),
                        ),
                        _sliderRow(
                          label: '字号',
                          value: _danmakuConfig.fontSize,
                          min: 12,
                          max: 26,
                          divisions: 14,
                          display: _danmakuConfig.fontSize.round().toString(),
                          onChanged: (v) => sync(
                            () => _danmakuConfig =
                                _danmakuConfig.copyWith(fontSize: v),
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          '显示区域',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: OmniTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final area in const [0.25, 0.5, 0.75, 0.8])
                              ChoiceChip(
                                label: Text(
                                  area == 0.8
                                      ? '80% 防挡字幕'
                                      : '${(area * 100).round()}%',
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                                selected:
                                    (_danmakuConfig.displayArea - area).abs() <
                                        0.001,
                                onSelected: (_) => sync(
                                  () => _danmakuConfig = _danmakuConfig
                                      .copyWith(displayArea: area),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    searchCtrl.dispose();
  }

  Widget _sliderRow({
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String display,
    required ValueChanged<double> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(
          width: 48,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 12.5,
              color: OmniTheme.textSecondary,
            ),
          ),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            divisions: divisions,
            activeColor: OmniTheme.accentCyan,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            display,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    );
  }

  // ---------------- Anime4K ----------------

  Future<void> _cycleAnime4k() async {
    final next = _anime4kMode.next;
    setState(() => _anime4kMode = next);
    final applied = await Anime4kShaderManager.instance.applyToPlayer(
      _player.platform,
      next,
    );
    await ref.read(omniSettingsProvider.notifier).update(
          (s) => s.copyWith(anime4kMode: next.key),
        );
    if (!mounted) return;
    if (!applied && next.isEnabled) {
      _toast('当前平台不支持 GLSL 着色器，已回退原始画质');
    } else {
      _toast('超分已切换：${next.label}');
    }
  }

  // ---------------- 字幕 ----------------

  Future<void> _importSubtitle() async {
    try {
      final raw = await _pickFileText(['srt', 'vtt']);
      if (raw == null) return;
      final cues = LiveAiSubtitleService.parseSubtitleContent(raw);
      if (!mounted) return;
      setState(() {
        _subtitleCues = cues;
        _subtitleFileName = '本地字幕';
        _subtitleStatus = cues.isEmpty
            ? '未解析到字幕句'
            : '已载入 ${cues.length} 句字幕';
      });
      if (!mounted) return;
      _toast(cues.isEmpty ? '字幕解析为空' : '已载入 ${cues.length} 句字幕');
      if (cues.isNotEmpty && _aiSubtitleEnabled) {
        _maybeTranslateSubtitles(force: true);
      }
    } catch (e) {
      if (mounted) _toast('导入字幕失败：$e');
    }
  }

  int _cueIndexAt(List<SubtitleCue> cues, Duration position) {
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
    for (var i = candidate; i >= 0 && i > candidate - 3; i--) {
      if (ms >= cues[i].startMs && ms <= cues[i].endMs) return i;
    }
    return -1;
  }

  void _maybeTranslateSubtitles({bool force = false}) {
    if (!_aiSubtitleEnabled || _subtitleCues.isEmpty || _translating) return;
    final index = _cueIndexAt(_subtitleCues, _position);
    if (index < 0) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force &&
        index == _lastTranslateIndex &&
        now - _lastTranslateAtMs < 4000) {
      return;
    }
    _lastTranslateIndex = index;
    _lastTranslateAtMs = now;
    _translateFrom(index);
  }

  Future<void> _translateFrom(int index) async {
    if (_translating) return;
    final settings = ref.read(omniSettingsProvider);
    final config = AiSubtitleConfig(
      baseUrl: settings.aiApiBaseUrl,
      apiKey: settings.aiApiKey,
      model: settings.aiModel,
    );
    if (!config.isConfigured) {
      setState(() => _subtitleStatus = '请先在设置中配置 AI 双语字幕接口');
      return;
    }

    setState(() {
      _translating = true;
      _subtitleStatus = '正在翻译当前字幕窗口…';
    });
    try {
      final service = _subtitleService ??= LiveAiSubtitleService();
      final updated = await service.translateWindow(
        cues: _subtitleCues,
        startIndex: index,
        config: config,
        windowSize: 8,
      );
      if (!mounted) return;
      setState(() {
        _subtitleCues = updated;
        _subtitleStatus = 'AI 双语字幕运行中（已缓存 ${service.cacheSize} 句）';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _subtitleStatus = e.toString());
    } finally {
      _translating = false;
    }
  }

  Future<void> _openSubtitleSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final cue = LiveAiSubtitleService.findCueAt(
              _subtitleCues,
              _position,
            );
            return Padding(
              padding: const EdgeInsets.all(14),
              child: GlassSurface(
                borderRadius: 26,
                blurSigma: 30,
                opacity: 0.14,
                borderOpacity: 0.22,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '字幕与 AI 双语',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _subtitleFileName == null
                                ? '未载入外挂字幕'
                                : '${_subtitleFileName!} · ${_subtitleCues.length} 句',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: OmniTheme.textSecondary,
                            ),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            await _importSubtitle();
                            setSheetState(() {});
                          },
                          icon: const Icon(CupertinoIcons.folder, size: 16),
                          label: const Text('导入'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'AI 实时双语翻译',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        CupertinoSwitch(
                          value: _aiSubtitleEnabled,
                          activeTrackColor: OmniTheme.accentCyan,
                          onChanged: (v) async {
                            if (v && _subtitleCues.isEmpty) {
                              _toast('请先导入 .srt / .vtt 字幕文件');
                              return;
                            }
                            setState(() => _aiSubtitleEnabled = v);
                            setSheetState(() {});
                            if (v) _maybeTranslateSubtitles(force: true);
                          },
                        ),
                      ],
                    ),
                    if ((_subtitleStatus ?? '').isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        _subtitleStatus!,
                        style: TextStyle(
                          fontSize: 12,
                          color: _subtitleStatus!.contains('失败') ||
                                  _subtitleStatus!.contains('请先')
                              ? OmniTheme.warning
                              : OmniTheme.textSecondary,
                        ),
                      ),
                    ],
                    if (cue != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.12),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (cue.hasTranslation)
                              Text(
                                cue.translatedText,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: OmniTheme.textPrimary,
                                ),
                              ),
                            if (cue.hasTranslation) const SizedBox(height: 4),
                            Text(
                              cue.text,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: OmniTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSubtitleBar(SubtitleCue cue) {
    final showTranslation = _aiSubtitleEnabled && cue.hasTranslation;
    return IgnorePointer(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.58),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showTranslation)
                  Text(
                    cue.translatedText,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      height: 1.3,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      shadows: [
                        Shadow(
                          color: Colors.black,
                          blurRadius: 4,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                if (showTranslation) const SizedBox(height: 2),
                Text(
                  cue.text,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: showTranslation ? 13 : 16,
                    height: 1.3,
                    fontWeight:
                        showTranslation ? FontWeight.w500 : FontWeight.w600,
                    color: showTranslation
                        ? Colors.white70
                        : Colors.white,
                    shadows: const [
                      Shadow(
                        color: Colors.black,
                        blurRadius: 4,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------------- 离线缓存 ----------------

  Future<void> _cacheCurrentEpisode() async {
    final url = _currentUrl;
    if (!url.toLowerCase().contains('.m3u8')) {
      _toast('当前播放地址不是 M3U8 流，暂不支持离线缓存');
      return;
    }
    try {
      await M3u8DownloaderService.instance.enqueue(
        streamUrl: url,
        title: widget.title,
        workId: widget.workId,
        episodeLabel: _episodeLabel,
        headers: _currentHeaders,
      );
      if (mounted) _toast('已加入离线缓存队列');
    } catch (e) {
      if (mounted) _toast(e.toString());
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  void dispose() {
    _saveProgress();
    _posSub?.cancel();
    _durSub?.cancel();
    _playingSub?.cancel();
    _focusNode.dispose();
    _player.dispose();
    final subtitleService = _subtitleService;
    if (subtitleService != null) {
      unawaited(subtitleService.dispose());
    }
    super.dispose();
  }

  void _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    if (event.logicalKey == LogicalKeyboardKey.space) {
      _player.playOrPause();
    } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _player.seek(_position + const Duration(seconds: 10));
    } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      final target = _position - const Duration(seconds: 10);
      _player.seek(target.isNegative ? Duration.zero : target);
    }
  }

  void _openEpisodeSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(14),
        child: GlassSurface(
          borderRadius: 24,
          blurSigma: 30,
          opacity: 0.12,
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '选集播放',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: List.generate(widget.episodes.length, (i) {
                      final active = i == _epIndex;
                      return ChoiceChip(
                        label: Text(widget.episodes[i].title),
                        selected: active,
                        onSelected: (_) {
                          Navigator.pop(ctx);
                          _switchEpisode(i);
                        },
                      );
                    }),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final epLabel = _episodeLabel == null ? '' : ' · ${_episodeLabel!}';
    final currentCue = LiveAiSubtitleService.findCueAt(
      _subtitleCues,
      _position,
    );

    return KeyboardListener(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black.withValues(alpha: 0.72),
          title: Text(
            '${widget.title}$epLabel',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          actions: [
            PopupMenuButton<double>(
              tooltip: '倍速',
              initialValue: _rate,
              onSelected: (v) async {
                setState(() => _rate = v);
                await _player.setRate(v);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 0.75, child: Text('0.75x')),
                PopupMenuItem(value: 1.0, child: Text('1.0x 正常')),
                PopupMenuItem(value: 1.25, child: Text('1.25x')),
                PopupMenuItem(value: 1.5, child: Text('1.5x')),
                PopupMenuItem(value: 2.0, child: Text('2.0x')),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Center(
                  child: Text(
                    '${_rate}x',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: OmniTheme.accentCyan,
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: '弹幕设置',
              icon: Icon(
                CupertinoIcons.chat_bubble_text,
                color: _danmakuConfig.enabled
                    ? OmniTheme.accentCyan
                    : Colors.white70,
              ),
              onPressed: _openDanmakuPanel,
            ),
            IconButton(
              tooltip: '超分：${_anime4kMode.label}',
              icon: Icon(
                CupertinoIcons.wand_stars,
                color: _anime4kMode.isEnabled
                    ? OmniTheme.accentPink
                    : Colors.white70,
              ),
              onPressed: _cycleAnime4k,
            ),
            IconButton(
              tooltip: '字幕与 AI 双语',
              icon: Icon(
                CupertinoIcons.textformat,
                color: _subtitleCues.isNotEmpty
                    ? OmniTheme.accentCyan
                    : Colors.white70,
              ),
              onPressed: _openSubtitleSheet,
            ),
            IconButton(
              tooltip: '缓存本集',
              icon: const Icon(CupertinoIcons.arrow_down_to_line),
              onPressed: _cacheCurrentEpisode,
            ),
            PopupMenuButton<String>(
              tooltip: '更多',
              icon: const Icon(CupertinoIcons.ellipsis_circle),
              onSelected: (value) {
                if (value == 'sharpness') {
                  _applySharpness(!_sharpness);
                } else if (value == 'episodes') {
                  _openEpisodeSheet();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'sharpness',
                  child: Text(_sharpness ? '关闭锐化' : '开启画面锐化'),
                ),
                if (widget.episodes.length > 1)
                  const PopupMenuItem(
                    value: 'episodes',
                    child: Text('选集'),
                  ),
              ],
            ),
          ],
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            Video(controller: _videoController),
            DanmakuOverlay(
              comments: _danmaku,
              position: _position,
              playing: _playing,
              playbackRate: _rate,
              config: _danmakuConfig,
            ),
            if (currentCue != null) _buildSubtitleBar(currentCue),
            Positioned(
              left: 10,
              bottom: 8,
              child: Text(
                '${_formatDuration(_position)} / ${_formatDuration(_duration)}',
                style: const TextStyle(
                  fontSize: 11,
                  color: OmniTheme.textTertiary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
