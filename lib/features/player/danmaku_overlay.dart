import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/danmaku/dandanplay_client.dart';

/// 弹幕渲染配置（透明度 / 字号 / 显示区域比例）
class DanmakuConfig {
  final bool enabled;

  /// 0.2 ~ 1.0
  final double opacity;

  /// 12 ~ 26
  final double fontSize;

  /// 显示区域比例：0.25 / 0.5 / 0.75 / 0.8（防挡字幕）
  final double displayArea;

  /// 滚动弹幕完整穿越屏幕的基准时长（秒）
  static const double scrollDurationSec = 8.0;

  /// 顶部 / 底部固定弹幕停留时长（秒）
  static const double staticDurationSec = 4.5;

  const DanmakuConfig({
    this.enabled = true,
    this.opacity = 0.9,
    this.fontSize = 18,
    this.displayArea = 0.75,
  });

  DanmakuConfig copyWith({
    bool? enabled,
    double? opacity,
    double? fontSize,
    double? displayArea,
  }) {
    return DanmakuConfig(
      enabled: enabled ?? this.enabled,
      opacity: opacity ?? this.opacity,
      fontSize: fontSize ?? this.fontSize,
      displayArea: displayArea ?? this.displayArea,
    );
  }
}

/// 高性能弹幕画布层：纯 `CustomPainter` + 二分查找时间窗口 + 预分配轨道。
///
/// 特点：
/// - 不依赖任何第三方弹幕库，只在可视时间窗内绘制；
/// - 暂停时定格，seek 时按播放位置立即对齐；
/// - 外层 `IgnorePointer`，绝不拦截播放器手势。
class DanmakuOverlay extends StatefulWidget {
  final List<DanmakuItem> comments;
  final Duration position;
  final bool playing;
  final double playbackRate;
  final DanmakuConfig config;

  const DanmakuOverlay({
    super.key,
    required this.comments,
    required this.position,
    this.playing = false,
    this.playbackRate = 1.0,
    this.config = const DanmakuConfig(),
  });

  @override
  State<DanmakuOverlay> createState() => _DanmakuOverlayState();
}

class _DanmakuOverlayState extends State<DanmakuOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final ValueNotifier<int> _repaint = ValueNotifier<int>(0);
  late final _PlaybackClock _clock;

  DanmakuPlan? _plan;
  List<DanmakuItem>? _planSource;
  double _planWidth = 0;
  double _planHeight = 0;
  double _planFontSize = 0;
  double _planOpacity = 0;
  double _planArea = 0;

  @override
  void initState() {
    super.initState();
    _clock = _PlaybackClock()
      ..playing = widget.playing
      ..rate = widget.playbackRate
      ..anchor(_secondsOf(widget.position), 0);
    _ticker = createTicker((_) {
      _repaint.value = _repaint.value + 1;
    });
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant DanmakuOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    final now = _clock.now;
    final newPos = _secondsOf(widget.position);

    if (!widget.playing) {
      // 暂停 / 暂停中拖动进度：定格到最新位置
      _clock.anchor(newPos, now);
    } else if (!oldWidget.playing) {
      _clock.anchor(newPos, now);
    } else if ((widget.playbackRate - oldWidget.playbackRate).abs() > 0.001) {
      // 倍速切换：以当前播放位置重新锚定，避免时间轴跳变
      _clock.anchor(newPos, now);
    } else {
      final expected = _clock.positionSec;
      if ((newPos - expected).abs() > 0.25) {
        // seek：立即精确对齐
        _clock.anchor(newPos, now);
      }
    }
    _clock.playing = widget.playing;
    _clock.rate = widget.playbackRate;
    _syncTicker();
  }

  void _syncTicker() {
    final shouldRun = widget.config.enabled &&
        widget.playing &&
        widget.comments.isNotEmpty;
    if (shouldRun) {
      if (!_ticker.isActive) _ticker.start();
    } else if (_ticker.isActive) {
      _ticker.stop();
      _repaint.value = _repaint.value + 1;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  static double _secondsOf(Duration d) => d.inMicroseconds / 1000000.0;

  DanmakuPlan _planFor(double width, double height) {
    final opacity = widget.config.opacity.clamp(0.2, 1.0);
    final fontSize = widget.config.fontSize.clamp(12.0, 26.0);
    final area = widget.config.displayArea.clamp(0.2, 1.0);
    final cached = _plan;
    if (cached != null &&
        identical(_planSource, widget.comments) &&
        (_planWidth - width).abs() < 0.5 &&
        (_planHeight - height).abs() < 0.5 &&
        (_planFontSize - fontSize).abs() < 0.01 &&
        (_planOpacity - opacity).abs() < 0.001 &&
        (_planArea - area).abs() < 0.001) {
      return cached;
    }
    final plan = DanmakuPlan.build(
      comments: widget.comments,
      width: width,
      height: height,
      fontSize: fontSize,
      opacity: opacity,
      displayArea: area,
      textDirection: Directionality.of(context),
    );
    _plan = plan;
    _planSource = widget.comments;
    _planWidth = width;
    _planHeight = height;
    _planFontSize = fontSize;
    _planOpacity = opacity;
    _planArea = area;
    return plan;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.config.enabled || widget.comments.isEmpty) {
      return const IgnorePointer(child: SizedBox.expand());
    }
    return IgnorePointer(
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final height = constraints.maxHeight;
            if (!width.isFinite || !height.isFinite || width <= 0 || height <= 0) {
              return const SizedBox.shrink();
            }
            final plan = _planFor(width, height);
            return CustomPaint(
              size: Size(width, height),
              painter: _DanmakuPainter(
                plan: plan,
                clock: _clock,
                config: widget.config,
                repaint: _repaint,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 播放时钟：以播放器上报位置为锚点，配合真实时钟平滑外推
class _PlaybackClock {
  final Stopwatch _wall = Stopwatch()..start();
  double anchorSec = 0;
  double anchorElapsedSec = 0;
  bool playing = false;
  double rate = 1.0;

  double get now => _wall.elapsedMicroseconds / 1000000.0;

  double get positionSec {
    if (!playing) return anchorSec;
    final delta = (now - anchorElapsedSec) * rate;
    return math.max(0.0, anchorSec + delta);
  }

  void anchor(double positionSec, double elapsedSec) {
    anchorSec = math.max(0.0, positionSec);
    anchorElapsedSec = elapsedSec;
  }
}

/// 单条已排版弹幕（TextPainter 只构建一次，逐帧仅做平移绘制）
class PlannedDanmaku {
  final DanmakuItem item;
  final int track;
  final TextPainter painter;
  final double width;
  final double height;

  const PlannedDanmaku({
    required this.item,
    required this.track,
    required this.painter,
    required this.width,
    required this.height,
  });
}

/// 弹幕轨道排版计划（按时间升序，附带起始时间索引用于二分查找）
class DanmakuPlan {
  final List<PlannedDanmaku> items;
  final List<double> startTimes;
  final int scrollLanes;
  final int staticLanes;
  final double laneHeight;
  final double areaHeight;

  const DanmakuPlan({
    required this.items,
    required this.startTimes,
    required this.scrollLanes,
    required this.staticLanes,
    required this.laneHeight,
    required this.areaHeight,
  });

  static DanmakuPlan build({
    required List<DanmakuItem> comments,
    required double width,
    required double height,
    required double fontSize,
    required double opacity,
    required double displayArea,
    required TextDirection textDirection,
  }) {
    final areaHeight = height * displayArea;
    final laneHeight = (fontSize * 1.45).clamp(18.0, 42.0);
    final laneCount = math.max(1, (areaHeight / laneHeight).floor());
    final staticLanes = math.max(1, laneCount ~/ 3);
    final scrollFreeAt = List<double>.filled(laneCount, -1000.0);
    final topFreeAt = List<double>.filled(staticLanes, -1000.0);
    final bottomFreeAt = List<double>.filled(staticLanes, -1000.0);

    final sorted = List<DanmakuItem>.of(comments)
      ..sort((a, b) => a.timeSec.compareTo(b.timeSec));

    final planned = <PlannedDanmaku>[];
    final startTimes = <double>[];

    for (final item in sorted) {
      final text = item.text.length > 120
          ? '${item.text.substring(0, 120)}…'
          : item.text;
      if (text.trim().isEmpty) continue;

      final color = Color(0xFF000000 | item.safeColorValue)
          .withValues(alpha: opacity);
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            height: 1.15,
            color: color,
            shadows: const [
              Shadow(
                color: Color(0xE6000000),
                blurRadius: 3,
                offset: Offset(0, 1),
              ),
            ],
          ),
        ),
        textDirection: textDirection,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(width * 0.85, 80));
      final textWidth = painter.width;
      final textHeight = painter.height;

      final int track;
      if (item.mode == DanmakuMode.scroll) {
        track = _pickLane(scrollFreeAt, item.timeSec);
        final speed = (width + textWidth) / DanmakuConfig.scrollDurationSec;
        // 弹幕完全进入画面 + 安全间距后才允许同轨下一条
        scrollFreeAt[track] =
            item.timeSec + (textWidth + fontSize * 1.2) / speed;
      } else if (item.mode == DanmakuMode.top) {
        track = _pickLane(topFreeAt, item.timeSec);
        topFreeAt[track] = item.timeSec + DanmakuConfig.staticDurationSec;
      } else {
        track = _pickLane(bottomFreeAt, item.timeSec);
        bottomFreeAt[track] = item.timeSec + DanmakuConfig.staticDurationSec;
      }

      planned.add(
        PlannedDanmaku(
          item: item,
          track: track,
          painter: painter,
          width: textWidth,
          height: textHeight,
        ),
      );
      startTimes.add(item.timeSec);
    }

    return DanmakuPlan(
      items: planned,
      startTimes: startTimes,
      scrollLanes: laneCount,
      staticLanes: staticLanes,
      laneHeight: laneHeight,
      areaHeight: areaHeight,
    );
  }

  static int _pickLane(List<double> freeAt, double timeSec) {
    var best = 0;
    for (var i = 0; i < freeAt.length; i++) {
      if (freeAt[i] <= timeSec) return i;
      if (freeAt[i] < freeAt[best]) best = i;
    }
    return best;
  }

  /// 二分查找第一个 `time >= target` 的下标
  static int lowerBound(List<double> sorted, double target) {
    var low = 0;
    var high = sorted.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (sorted[mid] < target) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }
}

class _DanmakuPainter extends CustomPainter {
  final DanmakuPlan plan;
  final _PlaybackClock clock;
  final DanmakuConfig config;

  _DanmakuPainter({
    required this.plan,
    required this.clock,
    required this.config,
    required Listenable repaint,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (!config.enabled || plan.items.isEmpty) return;
    final nowSec = clock.positionSec;
    final windowStart = nowSec - DanmakuConfig.scrollDurationSec - 0.2;
    var index = DanmakuPlan.lowerBound(plan.startTimes, windowStart);

    canvas.save();
    canvas.clipRect(
      Rect.fromLTWH(0, 0, size.width, math.min(plan.areaHeight, size.height)),
    );

    for (; index < plan.items.length; index++) {
      final entry = plan.items[index];
      final start = entry.item.timeSec;
      if (start > nowSec) break;
      final age = nowSec - start;

      switch (entry.item.mode) {
        case DanmakuMode.scroll:
          final progress = age / DanmakuConfig.scrollDurationSec;
          if (progress < 0 || progress > 1) continue;
          final x = size.width - progress * (size.width + entry.width);
          final y = entry.track * plan.laneHeight + (plan.laneHeight - entry.height) / 2;
          entry.painter.paint(canvas, Offset(x, y));
        case DanmakuMode.top:
          if (age > DanmakuConfig.staticDurationSec) continue;
          final x = (size.width - entry.width) / 2;
          final y = entry.track * plan.laneHeight + (plan.laneHeight - entry.height) / 2;
          entry.painter.paint(canvas, Offset(x, y));
        case DanmakuMode.bottom:
          if (age > DanmakuConfig.staticDurationSec) continue;
          final x = (size.width - entry.width) / 2;
          final bottomTop = plan.areaHeight -
              (entry.track + 1) * plan.laneHeight +
              (plan.laneHeight - entry.height) / 2;
          entry.painter.paint(
            canvas,
            Offset(x, math.max(0, bottomTop)),
          );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DanmakuPainter oldDelegate) {
    return oldDelegate.plan != plan ||
        oldDelegate.clock != clock ||
        oldDelegate.config != config;
  }
}
