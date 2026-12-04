import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../core/models/progress.dart';
import '../../core/sources/source_adapter.dart';
import '../../core/storage/omni_database.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';

/// OmniVerse 原生增强播放器（基于 media_kit / libmpv）
/// 支持断点续播、倍速、锐化、选集切换与 Windows 键鼠快捷键
class NativePlayerPage extends StatefulWidget {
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
  State<NativePlayerPage> createState() => _NativePlayerPageState();
}

class _NativePlayerPageState extends State<NativePlayerPage> {
  late final Player _player;
  late final VideoController _videoController;
  final FocusNode _focusNode = FocusNode();

  late int _epIndex;
  double _rate = 1.0;
  bool _sharpness = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;

  @override
  void initState() {
    super.initState();
    _epIndex = widget.initialEpisodeIndex;
    _player = Player();
    _videoController = VideoController(_player);

    _posSub = _player.stream.position.listen((d) {
      if (mounted) setState(() => _position = d);
    });
    _durSub = _player.stream.duration.listen((d) {
      if (mounted) setState(() => _duration = d);
    });

    _openStream(
      widget.streamUrl,
      widget.headers,
      restoreProgress: true,
      separateAudio: widget.separateAudio,
    );
  }

  Future<void> _openStream(
    String url,
    Map<String, String> headers, {
    bool restoreProgress = false,
    Uri? separateAudio,
  }) async {
    await _player.open(
      Media(url, httpHeaders: headers.isEmpty ? null : headers),
    );
    if (separateAudio != null) {
      await _attachSeparateAudio(separateAudio);
    }
    await _player.setRate(_rate);
    await _applySharpness(_sharpness);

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
    setState(() => _sharpness = enable);
    if (_player.platform is NativePlayer) {
      await (_player.platform as NativePlayer).setProperty(
        'sharpen',
        enable ? '1.1' : '0',
      );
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

  @override
  void dispose() {
    _saveProgress();
    _posSub?.cancel();
    _durSub?.cancel();
    _focusNode.dispose();
    _player.dispose();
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
    final epLabel =
        widget.episodes.isNotEmpty && _epIndex < widget.episodes.length
            ? ' · ${widget.episodes[_epIndex].title}'
            : '';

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
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Center(
                  child: Text(
                    '${_rate}x',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: OmniTheme.accentCyan,
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: _sharpness ? '关闭锐化' : '开启画面锐化',
              icon: Icon(
                CupertinoIcons.sparkles,
                color: _sharpness ? OmniTheme.accentCyan : Colors.white70,
              ),
              onPressed: () => _applySharpness(!_sharpness),
            ),
            if (widget.episodes.length > 1)
              IconButton(
                tooltip: '选集',
                icon: const Icon(CupertinoIcons.list_bullet),
                onPressed: _openEpisodeSheet,
              ),
          ],
        ),
        body: Center(
          child: Video(controller: _videoController),
        ),
      ),
    );
  }
}
