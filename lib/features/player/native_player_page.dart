import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/danmaku/dandanplay_client.dart';
import '../../core/models/media_channel.dart';
import '../../core/models/progress.dart';
import '../../core/player/anime4k_shader_manager.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/live_ai_subtitle_service.dart';
import '../../core/services/m3u8_downloader_service.dart';
import '../../core/sources/source_adapter.dart';
import '../../core/sources/source_registry.dart';
import '../../core/storage/omni_database.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';
import 'danmaku_overlay.dart';

/// 播放器右侧滑出抽屉模式（全屏与竖屏统一可用）
enum _PlayerDrawerTab { none, settings, danmaku, episodes, sources }

/// 单个源的线路候选结果（供播放器内无缝换源/切线路）
class _PlayerSourceCandidate {
  final SourceAdapter adapter;
  final Map<String, List<EpisodeRef>> roads;

  const _PlayerSourceCandidate({
    required this.adapter,
    required this.roads,
  });
}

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

  /// 当前播放源名称（用于控制栏展示）
  final String? sourceName;

  /// 当前作品所属频道（用于播放器内一键换源时筛选同频道源）
  final MediaChannel? channel;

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
    this.sourceName,
    this.channel,
  });

  @override
  ConsumerState<NativePlayerPage> createState() => _NativePlayerPageState();
}

class _NativePlayerPageState extends ConsumerState<NativePlayerPage> {
  late final Player _player;
  late final VideoController _videoController;
  final FocusNode _focusNode = FocusNode();

  late List<EpisodeRef> _episodes;
  Future<PlayableResource> Function(EpisodeRef ep)? _resolveEpisode;
  String? _activeSourceName;
  late int _epIndex;
  double _rate = 1.0;
  bool _sharpness = false;
  bool _playing = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String _currentUrl = '';
  Map<String, String> _currentHeaders = const {};

  // ---- 沉浸式控制层与全屏 ----
  bool _isFullscreen = false;
  bool _controlsVisible = true;
  Timer? _hideControlsTimer;
  double? _draggingSeekMs;
  _PlayerDrawerTab _drawerTab = _PlayerDrawerTab.none;

  // ---- 播放内换源候选 ----
  bool _loadingSources = false;
  final List<_PlayerSourceCandidate> _sourceCandidates = [];
  bool _switchingSource = false;

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<bool>? _playingSub;

  // ---- 弹幕（默认开启，开箱即用） ----
  List<DanmakuItem> _danmaku = const [];
  DanmakuConfig _danmakuConfig = const DanmakuConfig(enabled: true);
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
    _episodes = List<EpisodeRef>.from(widget.episodes);
    _resolveEpisode = widget.onResolveEpisode;
    _activeSourceName = widget.sourceName;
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

    _scheduleHideControls();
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

  Future<void> _switchEpisode(int idx, {Duration? seekTo}) async {
    if (idx < 0 || idx >= _episodes.length) return;
    await _saveProgress();
    final ep = _episodes[idx];
    setState(() => _epIndex = idx);

    final resolver = _resolveEpisode;
    if (resolver != null) {
      final res = await resolver(ep);
      if (res is NativeStream) {
        await _openStream(
          res.url.toString(),
          res.headers,
          separateAudio: res.separateAudio,
        );
        if (seekTo != null && seekTo.inSeconds > 2) {
          await _player.seek(seekTo);
        }
        return;
      }
    }
    await _openStream(ep.remoteKey, _currentHeaders);
    if (seekTo != null && seekTo.inSeconds > 2) {
      await _player.seek(seekTo);
    }
  }

  String? get _episodeLabel =>
      _episodes.isNotEmpty && _epIndex < _episodes.length
          ? _episodes[_epIndex].title
          : null;

  // ---------------- 全屏与沉浸式控制栏 ----------------

  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    if (_drawerTab != _PlayerDrawerTab.none) return;
    _hideControlsTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _playing && _drawerTab == _PlayerDrawerTab.none) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _toggleControls() {
    if (_drawerTab != _PlayerDrawerTab.none) {
      setState(() => _drawerTab = _PlayerDrawerTab.none);
      _scheduleHideControls();
      return;
    }
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) {
      _scheduleHideControls();
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _openDrawer(_PlayerDrawerTab tab) {
    _hideControlsTimer?.cancel();
    setState(() {
      _drawerTab = _drawerTab == tab ? _PlayerDrawerTab.none : tab;
      _controlsVisible = true;
    });
    if (_drawerTab == _PlayerDrawerTab.sources &&
        _sourceCandidates.isEmpty &&
        !_loadingSources) {
      _loadSourceCandidates();
    }
    if (_drawerTab == _PlayerDrawerTab.none) {
      _scheduleHideControls();
    }
  }

  Future<void> _setFullscreen(bool fullscreen) async {
    if (_isFullscreen == fullscreen) return;
    setState(() => _isFullscreen = fullscreen);
    if (fullscreen) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
    _scheduleHideControls();
  }

  Future<void> _loadSourceCandidates() async {
    final configs = ref.read(sourcesProvider).valueOrNull ?? const [];
    if (configs.isEmpty || widget.title.trim().isEmpty) return;
    setState(() {
      _loadingSources = true;
      _sourceCandidates.clear();
    });
    try {
      final enabled = configs.where((c) {
        if (!c.enabled) return false;
        if (widget.channel != null && !c.channels.contains(widget.channel)) {
          return false;
        }
        return true;
      }).toList();

      await Future.wait(
        enabled.map((cfg) async {
          final adapter = SourceRegistry.buildAdapter(cfg);
          if (adapter == null) return;
          try {
            final hits = await adapter
                .search(widget.title)
                .timeout(const Duration(seconds: 8));
            if (hits.isEmpty || !mounted) return;
            final detail = await adapter
                .detail(hits.first)
                .timeout(const Duration(seconds: 8));
            if (detail.roads.isEmpty || !mounted) return;
            setState(() {
              _sourceCandidates.add(
                _PlayerSourceCandidate(adapter: adapter, roads: detail.roads),
              );
            });
          } catch (_) {}
        }),
      );
    } finally {
      if (mounted) setState(() => _loadingSources = false);
    }
  }

  Future<void> _applySwitchedRoad(
    SourceAdapter adapter,
    String roadName,
    List<EpisodeRef> episodes,
  ) async {
    if (episodes.isEmpty || _switchingSource) return;
    final resumePos = _position;
    final targetIdx = _epIndex.clamp(0, episodes.length - 1);
    setState(() => _switchingSource = true);
    try {
      final res = await adapter.resolve(episodes[targetIdx]);
      if (!mounted) return;
      if (res is NativeStream) {
        setState(() {
          _episodes = episodes;
          _resolveEpisode = adapter.resolve;
          _epIndex = targetIdx;
          _activeSourceName = '${adapter.name} · $roadName';
          _drawerTab = _PlayerDrawerTab.none;
        });
        await _openStream(
          res.url.toString(),
          res.headers,
          separateAudio: res.separateAudio,
        );
        if (resumePos.inSeconds > 2) {
          await _player.seek(resumePos);
        }
        if (mounted) _toast('已切换至 ${adapter.name} · $roadName');
      } else {
        _toast('${adapter.name} 该线路为网页播放页，请在详情页打开');
      }
    } catch (_) {
      if (mounted) _toast('切换线路失败，请换另一条试试');
    } finally {
      if (mounted) setState(() => _switchingSource = false);
    }
  }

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
    if (widget.title.trim().isEmpty) return;

    try {
      final client = _client();
      final comments = await client.fetchPublicDanmakuByTitle(
        title: widget.title,
        episodeIndex: _epIndex,
      );
      if (!mounted) return;
      if (comments.isNotEmpty) {
        setState(() {
          _danmaku = comments;
          _danmakuConfig = _danmakuConfig.copyWith(enabled: true);
          _danmakuStatus = '已自动匹配弹幕（${comments.length} 条）';
        });
      } else {
        setState(() {
          _danmakuStatus = client.lastNotice ?? '未自动匹配到弹幕，可手动搜索或导入本地 XML';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _danmakuStatus = '自动匹配失败：$e');
    }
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
    _hideControlsTimer?.cancel();
    if (_isFullscreen) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
    }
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
    } else if (event.logicalKey == LogicalKeyboardKey.escape && _isFullscreen) {
      _setFullscreen(false);
    }
  }

  Future<void> _setRate(double rate) async {
    setState(() => _rate = rate);
    await _player.setRate(rate);
    _scheduleHideControls();
  }

  Future<void> _setAnime4kMode(Anime4kMode mode) async {
    setState(() => _anime4kMode = mode);
    await Anime4kShaderManager.instance.applyToPlayer(_player.platform, mode);
    if (mounted) _toast('超分模式：${mode.label}');
  }

  @override
  Widget build(BuildContext context) {
    final epLabel = _episodeLabel == null ? '' : ' · ${_episodeLabel!}';
    final currentCue = LiveAiSubtitleService.findCueAt(
      _subtitleCues,
      _position,
    );
    final totalMs = _duration.inMilliseconds.clamp(1, 1 << 30).toDouble();
    final currentMs = (_draggingSeekMs ?? _position.inMilliseconds.toDouble())
        .clamp(0.0, totalMs);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final drawerWidth = math.min(310.0, screenWidth * 0.82);

    return PopScope(
      canPop: !_isFullscreen && _drawerTab == _PlayerDrawerTab.none,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_drawerTab != _PlayerDrawerTab.none) {
          setState(() => _drawerTab = _PlayerDrawerTab.none);
        } else if (_isFullscreen) {
          _setFullscreen(false);
        }
      },
      child: KeyboardListener(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: _handleKey,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // 1. 底层原生视频画面（关闭自带极简控制条，由同树沉浸层全权接管）
              Positioned.fill(
                child: Video(
                  controller: _videoController,
                  controls: NoVideoControls,
                ),
              ),

              // 2. 弹幕层（同树叠加，横屏全屏绝不丢失）
              Positioned.fill(
                child: IgnorePointer(
                  child: DanmakuOverlay(
                    comments: _danmaku,
                    position: _position,
                    playing: _playing,
                    playbackRate: _rate,
                    config: _danmakuConfig,
                  ),
                ),
              ),

              // 3. 外挂 / AI 双语字幕层
              if (currentCue != null)
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.only(
                      bottom: _controlsVisible ? 68 : 16,
                    ),
                    child: _buildSubtitleBar(currentCue),
                  ),
                ),

              // 4. 全画面手势区：单击显隐控制栏，双击播放/暂停
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _toggleControls,
                  onDoubleTap: () {
                    _player.playOrPause();
                    _scheduleHideControls();
                  },
                ),
              ),

              // 5. 顶部渐变控制浮层（全屏 / 竖屏一致可用）
              AnimatedPositioned(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                top: _controlsVisible ? 0 : -110,
                left: 0,
                right: 0,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.82),
                        Colors.transparent,
                      ],
                    ),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: _isFullscreen ? '退出全屏' : '返回',
                            icon: const Icon(
                              CupertinoIcons.chevron_back,
                              color: Colors.white,
                            ),
                            onPressed: () {
                              if (_isFullscreen) {
                                _setFullscreen(false);
                              } else {
                                Navigator.maybePop(context);
                              }
                            },
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '${widget.title}$epLabel',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                if ((_activeSourceName ?? '').isNotEmpty)
                                  Text(
                                    _activeSourceName!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: OmniTheme.textSecondary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          _OverlayPillButton(
                            icon: CupertinoIcons.arrow_2_squarepath,
                            label: '换源',
                            active: _drawerTab == _PlayerDrawerTab.sources,
                            onTap: () => _openDrawer(_PlayerDrawerTab.sources),
                          ),
                          if (_episodes.length > 1) ...[
                            const SizedBox(width: 6),
                            _OverlayPillButton(
                              icon: CupertinoIcons.list_bullet,
                              label: '选集',
                              active: _drawerTab == _PlayerDrawerTab.episodes,
                              onTap: () =>
                                  _openDrawer(_PlayerDrawerTab.episodes),
                            ),
                          ],
                          const SizedBox(width: 6),
                          _OverlayPillButton(
                            icon: CupertinoIcons.slider_horizontal_3,
                            label: '设置',
                            active: _drawerTab == _PlayerDrawerTab.settings,
                            onTap: () => _openDrawer(_PlayerDrawerTab.settings),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // 6. 底部渐变控制浮层（进度条 + 倍速 + 超分 + 弹幕 + 全屏）
              AnimatedPositioned(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                bottom: _controlsVisible ? 0 : -140,
                left: 0,
                right: 0,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.86),
                        Colors.transparent,
                      ],
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Text(
                                _formatDuration(
                                  Duration(milliseconds: currentMs.round()),
                                ),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.white70,
                                ),
                              ),
                              Expanded(
                                child: SliderTheme(
                                  data: SliderTheme.of(context).copyWith(
                                    trackHeight: 3,
                                    thumbShape: const RoundSliderThumbShape(
                                      enabledThumbRadius: 6,
                                    ),
                                    overlayShape: const RoundSliderOverlayShape(
                                      overlayRadius: 14,
                                    ),
                                    activeTrackColor: OmniTheme.accent,
                                    inactiveTrackColor:
                                        Colors.white.withValues(alpha: 0.22),
                                    thumbColor: Colors.white,
                                  ),
                                  child: Slider(
                                    value: currentMs,
                                    min: 0,
                                    max: totalMs,
                                    onChangeStart: (_) {
                                      _hideControlsTimer?.cancel();
                                    },
                                    onChanged: (v) {
                                      setState(() => _draggingSeekMs = v);
                                    },
                                    onChangeEnd: (v) async {
                                      setState(() => _draggingSeekMs = null);
                                      await _player.seek(
                                        Duration(milliseconds: v.round()),
                                      );
                                      _scheduleHideControls();
                                    },
                                  ),
                                ),
                              ),
                              Text(
                                _formatDuration(_duration),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                          Row(
                            children: [
                              IconButton(
                                tooltip: _playing ? '暂停' : '播放',
                                icon: Icon(
                                  _playing
                                      ? CupertinoIcons.pause_fill
                                      : CupertinoIcons.play_fill,
                                  color: Colors.white,
                                  size: 20,
                                ),
                                onPressed: () {
                                  _player.playOrPause();
                                  _scheduleHideControls();
                                },
                              ),
                              const Spacer(),
                              // 弹幕快捷开关 + 长按/点击进弹幕设置
                              _OverlayPillButton(
                                icon: CupertinoIcons.chat_bubble_text,
                                label: _danmakuConfig.enabled ? '弹幕开' : '弹幕关',
                                active: _danmakuConfig.enabled,
                                onTap: () =>
                                    _openDrawer(_PlayerDrawerTab.danmaku),
                              ),
                              const SizedBox(width: 6),
                              // 倍速快捷按钮
                              _OverlayPillButton(
                                label: '${_rate}x',
                                active: _rate != 1.0,
                                onTap: () =>
                                    _openDrawer(_PlayerDrawerTab.settings),
                              ),
                              const SizedBox(width: 6),
                              // 超分快捷切换
                              _OverlayPillButton(
                                icon: CupertinoIcons.wand_stars,
                                label: _anime4kMode.isEnabled
                                    ? _anime4kMode.label
                                    : '超分',
                                active: _anime4kMode.isEnabled,
                                onTap: _cycleAnime4k,
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                tooltip: _isFullscreen ? '退出全屏' : '全屏播放',
                                icon: Icon(
                                  _isFullscreen
                                      ? CupertinoIcons
                                          .arrow_down_right_arrow_up_left
                                      : CupertinoIcons
                                          .arrow_up_left_arrow_down_right,
                                  color: Colors.white,
                                  size: 18,
                                ),
                                onPressed: () =>
                                    _setFullscreen(!_isFullscreen),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // 7. 右侧半透明滑出抽屉（全屏不打断播放即可调全部设置 / 弹幕 / 换源 / 选集）
              AnimatedPositioned(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                top: 0,
                bottom: 0,
                right: _drawerTab == _PlayerDrawerTab.none ? -drawerWidth - 20 : 0,
                width: drawerWidth,
                child: _buildSideDrawer(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSideDrawer() {
    if (_drawerTab == _PlayerDrawerTab.none) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xEB0B0E14),
        border: Border(
          left: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: SafeArea(
        left: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 抽屉顶部标签切换
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _drawerTabChip('设置', _PlayerDrawerTab.settings),
                          const SizedBox(width: 6),
                          _drawerTabChip('弹幕', _PlayerDrawerTab.danmaku),
                          const SizedBox(width: 6),
                          _drawerTabChip('换源', _PlayerDrawerTab.sources),
                          if (_episodes.length > 1) ...[
                            const SizedBox(width: 6),
                            _drawerTabChip('选集', _PlayerDrawerTab.episodes),
                          ],
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      CupertinoIcons.xmark,
                      size: 17,
                      color: OmniTheme.textSecondary,
                    ),
                    onPressed: () {
                      setState(() => _drawerTab = _PlayerDrawerTab.none);
                      _scheduleHideControls();
                    },
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: Colors.white.withValues(alpha: 0.07)),
            Expanded(
              child: switch (_drawerTab) {
                _PlayerDrawerTab.settings => _buildSettingsDrawerBody(),
                _PlayerDrawerTab.danmaku => _buildDanmakuDrawerBody(),
                _PlayerDrawerTab.episodes => _buildEpisodesDrawerBody(),
                _PlayerDrawerTab.sources => _buildSourcesDrawerBody(),
                _PlayerDrawerTab.none => const SizedBox.shrink(),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _drawerTabChip(String label, _PlayerDrawerTab tab) {
    final active = _drawerTab == tab;
    return GestureDetector(
      onTap: () => _openDrawer(tab),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? OmniTheme.accent.withValues(alpha: 0.18)
              : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active
                ? OmniTheme.accent.withValues(alpha: 0.45)
                : Colors.white.withValues(alpha: 0.07),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? OmniTheme.accent : OmniTheme.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildSettingsDrawerBody() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        const Text(
          '播放倍速',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: OmniTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [0.5, 0.75, 1.0, 1.25, 1.5, 2.0].map((r) {
            return ChoiceChip(
              label: Text('${r}x'),
              selected: (_rate - r).abs() < 0.01,
              onSelected: (_) => _setRate(r),
            );
          }).toList(),
        ),
        const SizedBox(height: 18),
        const Text(
          'Anime4K 实时超分',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: OmniTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: Anime4kMode.values.map((m) {
            return ChoiceChip(
              label: Text(m.label),
              selected: _anime4kMode == m,
              onSelected: (_) => _setAnime4kMode(m),
            );
          }).toList(),
        ),
        const SizedBox(height: 18),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('画面锐化', style: TextStyle(fontSize: 13.5)),
          value: _sharpness,
          onChanged: _applySharpness,
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _openSubtitleSheet,
          icon: const Icon(CupertinoIcons.textformat, size: 16),
          label: Text(
            _subtitleFileName == null ? '挂载字幕 / AI 双语' : '字幕：$_subtitleFileName',
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _cacheCurrentEpisode,
          icon: const Icon(CupertinoIcons.arrow_down_to_line, size: 16),
          label: const Text('离线缓存本集 (M3U8)'),
        ),
      ],
    );
  }

  Widget _buildDanmakuDrawerBody() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('显示弹幕', style: TextStyle(fontSize: 14)),
          subtitle: Text(
            _danmakuStatus ?? '已加载 ${_danmaku.length} 条',
            style: const TextStyle(fontSize: 11.5, color: OmniTheme.textSecondary),
          ),
          value: _danmakuConfig.enabled,
          onChanged: (v) {
            setState(() {
              _danmakuConfig = _danmakuConfig.copyWith(enabled: v);
            });
          },
        ),
        const SizedBox(height: 8),
        Text(
          '透明度 ${(100 * _danmakuConfig.opacity).round()}%',
          style: const TextStyle(fontSize: 12, color: OmniTheme.textSecondary),
        ),
        Slider(
          value: _danmakuConfig.opacity,
          min: 0.2,
          max: 1.0,
          onChanged: (v) {
            setState(() {
              _danmakuConfig = _danmakuConfig.copyWith(opacity: v);
            });
          },
        ),
        Text(
          '字号 ${_danmakuConfig.fontSize.round()}px',
          style: const TextStyle(fontSize: 12, color: OmniTheme.textSecondary),
        ),
        Slider(
          value: _danmakuConfig.fontSize,
          min: 12,
          max: 28,
          onChanged: (v) {
            setState(() {
              _danmakuConfig = _danmakuConfig.copyWith(fontSize: v);
            });
          },
        ),
        Text(
          '显示区域 ${(100 * _danmakuConfig.displayArea).round()}%',
          style: const TextStyle(fontSize: 12, color: OmniTheme.textSecondary),
        ),
        Slider(
          value: _danmakuConfig.displayArea,
          min: 0.25,
          max: 1.0,
          onChanged: (v) {
            setState(() {
              _danmakuConfig = _danmakuConfig.copyWith(displayArea: v);
            });
          },
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _openDanmakuPanel,
          icon: const Icon(CupertinoIcons.search, size: 15),
          label: const Text('手动匹配 / 导入 XML 弹幕'),
        ),
      ],
    );
  }

  Widget _buildEpisodesDrawerBody() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: List.generate(_episodes.length, (i) {
          return ChoiceChip(
            label: Text(_episodes[i].title),
            selected: i == _epIndex,
            onSelected: (_) {
              setState(() => _drawerTab = _PlayerDrawerTab.none);
              _switchEpisode(i);
            },
          );
        }),
      ),
    );
  }

  Widget _buildSourcesDrawerBody() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _loadingSources
                    ? '正在并发搜索可用源…'
                    : '已找到 ${_sourceCandidates.length} 个可用源',
                style: const TextStyle(
                  fontSize: 12,
                  color: OmniTheme.textSecondary,
                ),
              ),
            ),
            TextButton(
              onPressed: _loadingSources ? null : _loadSourceCandidates,
              child: const Text('刷新'),
            ),
          ],
        ),
        if (_switchingSource) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(minHeight: 2),
        ],
        const SizedBox(height: 8),
        if (!_loadingSources && _sourceCandidates.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text(
              '暂未匹配到其他可用源，可点「刷新」重试或在源中心启用更多规则。',
              style: TextStyle(fontSize: 12.5, color: OmniTheme.textSecondary),
            ),
          ),
        for (final candidate in _sourceCandidates) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.08),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    candidate.adapter.name,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: candidate.roads.entries.map((entry) {
                      return ActionChip(
                        label: Text(
                          '${entry.key} (${entry.value.length})',
                          style: const TextStyle(fontSize: 12),
                        ),
                        onPressed: _switchingSource
                            ? null
                            : () => _applySwitchedRoad(
                                  candidate.adapter,
                                  entry.key,
                                  entry.value,
                                ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _OverlayPillButton extends StatelessWidget {
  final IconData? icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _OverlayPillButton({
    this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? OmniTheme.accent.withValues(alpha: 0.22)
              : Colors.white.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active
                ? OmniTheme.accent.withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.12),
            width: 0.7,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 13.5,
                color: active ? OmniTheme.accent : Colors.white,
              ),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: active ? OmniTheme.accent : Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
