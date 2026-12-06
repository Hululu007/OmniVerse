import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/omni_theme.dart';
import '../widgets/glass_components.dart';

class NavDestinationItem {
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  const NavDestinationItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });
}

/// 三断点自适应容器：
/// - `< 600dp`（手机）：悬浮式胶囊底栏（内容可在底栏下透过模糊光影）
/// - `600..1199dp`（平板竖屏）：悬浮式紧凑侧栏
/// - `>= 1200dp`（Windows / 平板横屏）：悬浮展开侧栏
class AdaptiveScaffold extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<NavDestinationItem> destinations;
  final List<Widget> pages;

  const AdaptiveScaffold({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
    required this.pages,
  });

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 600;
    final isDesktop = width >= 1200;

    final bodyStack = _LiquidTabView(
      selectedIndex: selectedIndex,
      children: pages,
    );

    if (!isWide) {
      return GlassBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Stack(
            children: [
              Positioned.fill(child: bodyStack),
              Positioned(
                left: 16,
                right: 16,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _FloatingGlassBottomBar(
                      selectedIndex: selectedIndex,
                      destinations: destinations,
                      onSelected: onDestinationSelected,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return GlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 6, 14),
                child: _FloatingGlassSidebar(
                  extended: isDesktop,
                  selectedIndex: selectedIndex,
                  destinations: destinations,
                  onSelected: onDestinationSelected,
                ),
              ),
              Expanded(child: bodyStack),
            ],
          ),
        ),
      ),
    );
  }
}

/// 单页挂载的轻量切换容器：任意时刻只有当前 Tab 参与绘制。
///
/// 关键约束（真机 iOS / Impeller 验证）：
/// 1. 非当前页必须 `Offstage` 隐藏并停掉 `Ticker`：既不绘制、也不参与命中测试，
///    滚动状态仍然保活（Element/State 留在树里）。
/// 2. 绝不能用 `AnimatedOpacity` / `Opacity` 包裹整页。页面内含 `BackdropFilter`
///    背景模糊组件，Impeller 下 `OpacityLayer` 与 `BackdropFilterLayer` 合成时会
///    把下层已绘制画面重新采样进来，形成"透底 + 重影"。
/// 3. 切换动效只对"纯黑遮罩"做透明度动画：旧页瞬间 `Offstage`，新页在纯黑遮罩下
///    淡出浮现，因此不可能出现两个页面同屏残影。
class _LiquidTabView extends StatefulWidget {
  final int selectedIndex;
  final List<Widget> children;

  const _LiquidTabView({
    required this.selectedIndex,
    required this.children,
  });

  @override
  State<_LiquidTabView> createState() => _LiquidTabViewState();
}

class _LiquidTabViewState extends State<_LiquidTabView>
    with SingleTickerProviderStateMixin {
  /// 入场遮罩淡出时长：接近 iOS Tab 切换的干脆节奏
  static const Duration _revealDuration = Duration(milliseconds: 240);

  /// 入场遮罩最大不透明度（<1 保证仍是"从暗处浮现"而不是硬黑场）
  static const double _revealMaxOpacity = 0.88;

  late final AnimationController _reveal;
  late int _visibleIndex;

  @override
  void initState() {
    super.initState();
    _visibleIndex = _clampIndex(widget.selectedIndex);
    _reveal = AnimationController(
      vsync: this,
      duration: _revealDuration,
      value: 1, // 首帧不遮挡，避免启动闪黑
    );
  }

  @override
  void didUpdateWidget(covariant _LiquidTabView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _clampIndex(widget.selectedIndex);
    if (next != _visibleIndex) {
      // 旧页面在同一帧直接 Offstage，新页面被纯黑遮罩覆盖后淡入
      _visibleIndex = next;
      _reveal.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  int _clampIndex(int index) {
    if (widget.children.isEmpty || index < 0) return 0;
    final last = widget.children.length - 1;
    return index > last ? last : index;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < widget.children.length; i++)
          Offstage(
            offstage: i != _visibleIndex,
            child: TickerMode(
              enabled: i == _visibleIndex,
              // 每一页各自铺满不透明 OLED 纯黑底，页面绝不会互相透出
              child: GlassBackdrop(child: widget.children[i]),
            ),
          ),
        // 纯色遮罩（不含 BackdropFilter），只对它做透明度动画
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _reveal,
              builder: (context, _) {
                final remaining =
                    1 - Curves.easeOutCubic.transform(_reveal.value);
                return ColoredBox(
                  color: OmniTheme.bgDeep.withValues(
                    alpha: remaining * _revealMaxOpacity,
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// 手机端：悬浮胶囊底部导航栏
///
/// 交互模型：
/// - 一颗独立的滑动高亮指示器（药丸）在 Stack 内水平移动，绝不使用 `Opacity`
///   包裹含 `BackdropFilter` 的子树；
/// - 点击：药丸以约 260ms 的缓动滑行到目标槽位；
/// - 水平拖动：药丸实时跟手（轻度浮起放大、边界阻尼），跨入新槽位即时触感反馈
///   并切换页面，松手后精准落位对齐。
class _FloatingGlassBottomBar extends StatefulWidget {
  final int selectedIndex;
  final List<NavDestinationItem> destinations;
  final ValueChanged<int> onSelected;

  const _FloatingGlassBottomBar({
    required this.selectedIndex,
    required this.destinations,
    required this.onSelected,
  });

  @override
  State<_FloatingGlassBottomBar> createState() =>
      _FloatingGlassBottomBarState();
}

class _FloatingGlassBottomBarState extends State<_FloatingGlassBottomBar>
    with TickerProviderStateMixin {
  static const Duration _slideDuration = Duration(milliseconds: 280);
  static const Duration _settleDuration = Duration(milliseconds: 260);
  static const Duration _morphResetDuration = Duration(milliseconds: 280);

  /// 越界拖动的阻尼系数
  static const double _edgeResistance = 0.28;

  late final AnimationController _slide;
  late final AnimationController _morphReset;

  /// 动画起点 / 终点（单位：槽位索引，可为小数）
  double _fromSlot = 0;
  double _toSlot = 0;

  /// 拖拽中的连续位置（null 表示未在拖拽）
  double? _dragSlot;
  bool _dragging = false;

  /// 拖拽过程中最近一次已通知的槽位，避免重复触发
  int _dragIndex = 0;

  /// 速度驱动的弹性拉伸强度（0.0 ~ 1.0），用于产生横向拉长、纵向微压扁的果冻形变
  double _dragStretch = 0.0;
  double _stretchStart = 0.0;

  /// 拖拽方向（-1 左 / 0 静止 / 1 右），用于微调形变重心
  double _dragDirection = 0.0;

  @override
  void initState() {
    super.initState();
    _fromSlot = widget.selectedIndex.toDouble();
    _toSlot = _fromSlot;
    _dragIndex = widget.selectedIndex;
    _slide = AnimationController(
      vsync: this,
      duration: _slideDuration,
      value: 1,
    );
    _morphReset = AnimationController(
      vsync: this,
      duration: _morphResetDuration,
      value: 1,
    );
  }

  @override
  void didUpdateWidget(covariant _FloatingGlassBottomBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_dragging) return;
    if (widget.selectedIndex != oldWidget.selectedIndex) {
      _animateToSlot(widget.selectedIndex.toDouble());
    }
  }

  @override
  void dispose() {
    _slide.dispose();
    _morphReset.dispose();
    super.dispose();
  }

  double get _maxSlot =>
      widget.destinations.isEmpty ? 0 : widget.destinations.length - 1.0;

  /// 当前药丸的视觉位置（槽位索引的连续值）
  double get _visualSlot {
    if (_dragging && _dragSlot != null) return _dragSlot!;
    final t = Curves.easeOutBack.transform(_slide.value);
    return _fromSlot + (_toSlot - _fromSlot) * t;
  }

  /// 当前弹性形变强度（拖拽中跟随速度，松手后弹簧回弹，点击滑行时中段自然伸展）
  double get _effectiveStretch {
    if (_dragging) return _dragStretch;
    final decay = 1.0 - Curves.elasticOut.transform(_morphReset.value);
    final releaseStretch = (_stretchStart * decay).clamp(-0.25, 1.0);
    final slideDistance = (_toSlot - _fromSlot).abs();
    final slideStretch = _slide.isAnimating && slideDistance > 0.05
        ? math.sin(_slide.value * math.pi) *
            (0.28 * slideDistance.clamp(0.5, 2.0))
        : 0.0;
    return (releaseStretch + slideStretch).clamp(-0.22, 1.0).toDouble();
  }

  void _animateToSlot(double target, {Duration? duration}) {
    if ((_toSlot - target).abs() < 0.0001) return;
    final current = _visualSlot;
    setState(() {
      _fromSlot = current;
      _toSlot = target;
      _dragDirection = target >= current ? 1.0 : -1.0;
    });
    _slide.duration = duration ?? _slideDuration;
    _slide.forward(from: 0);
  }

  int _slotIndexFor(double slot) {
    if (widget.destinations.isEmpty) return 0;
    final last = widget.destinations.length - 1;
    final index = slot.round();
    if (index < 0) return 0;
    if (index > last) return last;
    return index;
  }

  /// 拖动越界时的轻微阻尼：靠近两侧边缘后水平位移按比例衰减
  double _resist(double slot, double delta) {
    if (slot <= 0 && delta < 0) return delta * _edgeResistance;
    if (slot >= _maxSlot && delta > 0) return delta * _edgeResistance;
    return delta;
  }

  void _handleDragStart(DragStartDetails details) {
    _slide.stop();
    _morphReset.stop();
    setState(() {
      _dragging = true;
      _dragSlot = _visualSlot.clamp(0.0, _maxSlot).toDouble();
      _dragIndex = _slotIndexFor(_dragSlot!);
      _fromSlot = _dragSlot!;
      _toSlot = _dragSlot!;
      _dragStretch = 0.22;
      _stretchStart = 0.22;
      _dragDirection = 0.0;
    });
  }

  void _handleDragUpdate(DragUpdateDetails details, double slotWidth) {
    if (!_dragging || slotWidth <= 0) return;
    final current = _dragSlot ?? _visualSlot;
    final rawDelta = details.delta.dx;
    final delta = _resist(current, rawDelta / slotWidth);
    final next = (current + delta).clamp(0.0, _maxSlot).toDouble();
    final hit = _slotIndexFor(next);
    final shouldNotify = hit != _dragIndex;
    if (shouldNotify) {
      _dragIndex = hit;
      HapticFeedback.selectionClick();
      widget.onSelected(hit);
    }
    // 根据单帧水平位移速度平滑计算弹性拉伸量（快拖拉得更长，慢停自动回缩）
    final speedNorm = (rawDelta.abs() / 16.0).clamp(0.0, 1.0);
    final targetStretch = (0.18 + speedNorm * 0.82).clamp(0.18, 1.0);
    final smoothedStretch = _dragStretch * 0.55 + targetStretch * 0.45;
    setState(() {
      _dragSlot = next;
      _dragStretch = smoothedStretch;
      if (rawDelta.abs() > 0.3) {
        _dragDirection = rawDelta > 0 ? 1.0 : -1.0;
      }
    });
  }

  void _handleDragEnd() {
    if (!_dragging) return;
    final settled = _dragSlot ?? _toSlot;
    setState(() {
      _dragging = false;
      _dragSlot = null;
      _fromSlot = settled;
      _toSlot = _slotIndexFor(settled).toDouble();
      _stretchStart = _dragStretch;
      _dragStretch = 0.0;
    });
    _slide.duration = _settleDuration;
    _slide.forward(from: 0);
    _morphReset.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      borderRadius: 30,
      blurSigma: 28,
      opacity: 0.075,
      borderOpacity: 0.12,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final slotWidth =
              constraints.maxWidth / widget.destinations.length.clamp(1, 99);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: _handleDragStart,
            onHorizontalDragUpdate: (d) => _handleDragUpdate(d, slotWidth),
            onHorizontalDragEnd: (_) => _handleDragEnd(),
            onHorizontalDragCancel: _handleDragEnd,
            child: AnimatedBuilder(
              animation: Listenable.merge([_slide, _morphReset]),
              builder: (context, _) {
                final slot = _visualSlot;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (widget.destinations.isNotEmpty)
                      _buildIndicator(slot, slotWidth),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: List.generate(widget.destinations.length, (i) {
                        return Expanded(child: _buildDestination(i, slot));
                      }),
                    ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }

  /// 独立滑动高亮药丸：拖拽与切换时具备横向拉伸 + 纵向微压扁的弹性形变
  Widget _buildIndicator(double slot, double slotWidth) {
    final stretch = _effectiveStretch;
    // 水平拉长、垂直微压扁，模拟液态果冻体积守恒形变
    final scaleX = 1.0 + 0.24 * stretch;
    final scaleY = 1.0 - 0.11 * stretch;
    final tiltAlignment = Alignment(-0.22 * _dragDirection * stretch.abs(), 0);
    return Positioned(
      left: slot * slotWidth,
      top: 0,
      bottom: 0,
      width: slotWidth,
      child: IgnorePointer(
        child: Transform(
          alignment: tiltAlignment,
          transform: Matrix4.diagonal3Values(scaleX, scaleY, 1.0),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 1.5, vertical: 1),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              color: Colors.white.withValues(alpha: _dragging ? 0.18 : 0.13),
              border: Border.all(
                color: Colors.white.withValues(alpha: _dragging ? 0.22 : 0.12),
                width: 0.7,
              ),
              boxShadow: [
                BoxShadow(
                  color: OmniTheme.accent.withValues(
                    alpha: _dragging ? 0.18 : 0.08,
                  ),
                  blurRadius: 14,
                  spreadRadius: 0.2,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDestination(int index, double slot) {
    final item = widget.destinations[index];
    // 距离药丸越近，亮度与缩放越高，形成跟手柔和的过渡
    final intensity = (1 - (slot - index).abs()).clamp(0.0, 1.0).toDouble();
    final active = intensity > 0.5;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (index == widget.selectedIndex && _slide.value >= 1) return;
        HapticFeedback.selectionClick();
        _animateToSlot(index.toDouble());
        widget.onSelected(index);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Transform.scale(
              scale: 1.0 + 0.12 * intensity,
              child: Icon(
                active ? item.selectedIcon : item.icon,
                size: 21,
                color: Color.lerp(
                  OmniTheme.textSecondary,
                  OmniTheme.accentCyan,
                  intensity,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              item.label,
              maxLines: 1,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: Color.lerp(
                  OmniTheme.textSecondary,
                  OmniTheme.textPrimary,
                  intensity,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 平板 / Windows 桌面端：iPadOS / macOS 风格悬浮磨砂玻璃侧栏
class _FloatingGlassSidebar extends StatelessWidget {
  final bool extended;
  final int selectedIndex;
  final List<NavDestinationItem> destinations;
  final ValueChanged<int> onSelected;

  const _FloatingGlassSidebar({
    required this.extended,
    required this.selectedIndex,
    required this.destinations,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      borderRadius: 26,
      blurSigma: 32,
      opacity: 0.065,
      borderOpacity: 0.20,
      padding: EdgeInsets.symmetric(
        horizontal: extended ? 12 : 8,
        vertical: 16,
      ),
      child: SizedBox(
        width: extended ? 196 : 64,
        child: Column(
          children: [
            // 品牌徽章
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: extended ? 8 : 0,
                vertical: 6,
              ),
              child: Row(
                mainAxisAlignment: extended
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [OmniTheme.accent, OmniTheme.accentCyan],
                      ),
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: [
                        BoxShadow(
                          color: OmniTheme.accent.withValues(alpha: 0.45),
                          blurRadius: 14,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.blur_on_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  if (extended) ...[
                    const SizedBox(width: 11),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'OmniVerse',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                          Text(
                            '万象枢',
                            style: TextStyle(
                              fontSize: 11,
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
            const SizedBox(height: 18),
            Expanded(
              child: ListView.separated(
                itemCount: destinations.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (context, i) {
                  final item = destinations[i];
                  final active = i == selectedIndex;
                  return GlassPressable(
                    onTap: () {
                      if (!active) onSelected(i);
                    },
                    pressedScale: 0.96,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      padding: EdgeInsets.symmetric(
                        horizontal: extended ? 12 : 0,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color: active
                            ? Colors.white.withValues(alpha: 0.16)
                            : Colors.transparent,
                        border: active
                            ? Border.all(
                                color: Colors.white.withValues(alpha: 0.22),
                                width: 0.8,
                              )
                            : null,
                      ),
                      child: extended
                          ? Row(
                              children: [
                                Icon(
                                  active ? item.selectedIcon : item.icon,
                                  size: 20,
                                  color: active
                                      ? OmniTheme.accentCyan
                                      : OmniTheme.textSecondary,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  item.label,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: active
                                        ? OmniTheme.textPrimary
                                        : OmniTheme.textSecondary,
                                  ),
                                ),
                              ],
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  active ? item.selectedIcon : item.icon,
                                  size: 21,
                                  color: active
                                      ? OmniTheme.accentCyan
                                      : OmniTheme.textSecondary,
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  item.label,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: active
                                        ? OmniTheme.textPrimary
                                        : OmniTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
