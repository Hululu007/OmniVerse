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

/// 三断点 iOS 液态毛玻璃自适应容器：
/// - `< 600dp`（手机）：悬浮式胶囊毛玻璃底栏（内容可在底栏下透过模糊光影）
/// - `600..1199dp`（平板竖屏）：悬浮式紧凑毛玻璃侧栏
/// - `>= 1200dp`（Windows / 平板横屏）：iPadOS/macOS 风格悬浮展开毛玻璃侧栏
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

/// 单页挂载的液态切换容器：任意时刻只有当前 Tab 参与绘制。
///
/// 关键约束（真机 iOS / Impeller 验证）：
/// 1. 非当前页必须 `Offstage` 隐藏并停掉 `Ticker`：既不绘制、也不参与命中测试，
///    滚动状态仍然保活（Element/State 留在树里）。
/// 2. 绝不能用 `AnimatedOpacity` / `Opacity` 包裹整页。页面内含 `BackdropFilter`
///    毛玻璃组件，Impeller 下 `OpacityLayer` 与 `BackdropFilterLayer` 合成时会把
///    下层已绘制画面重新采样进来，形成"透底 + 重影"。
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

/// 手机端：iOS 26 风格悬浮胶囊毛玻璃底栏
class _FloatingGlassBottomBar extends StatelessWidget {
  final int selectedIndex;
  final List<NavDestinationItem> destinations;
  final ValueChanged<int> onSelected;

  const _FloatingGlassBottomBar({
    required this.selectedIndex,
    required this.destinations,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      borderRadius: 32,
      blurSigma: 32,
      opacity: 0.075,
      borderOpacity: 0.24,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: List.generate(destinations.length, (i) {
          final item = destinations[i];
          final active = i == selectedIndex;
          return Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (!active) {
                  HapticFeedback.selectionClick();
                  onSelected(i);
                }
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  color: active
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.transparent,
                  border: active
                      ? Border.all(
                          color: Colors.white.withValues(alpha: 0.20),
                          width: 0.7,
                        )
                      : null,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedScale(
                      scale: active ? 1.12 : 1.0,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutBack,
                      child: Icon(
                        active ? item.selectedIcon : item.icon,
                        size: 21,
                        color: active
                            ? OmniTheme.accentCyan
                            : OmniTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      item.label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: active
                            ? OmniTheme.textPrimary
                            : OmniTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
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
