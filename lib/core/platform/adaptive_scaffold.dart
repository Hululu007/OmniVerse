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

    final bodyStack = _SmoothKeepAliveStack(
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

/// 兼顾“滚动状态保活”与“丝滑淡入微缩衔接”的页面栈
class _SmoothKeepAliveStack extends StatelessWidget {
  final int selectedIndex;
  final List<Widget> children;

  const _SmoothKeepAliveStack({
    required this.selectedIndex,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: List.generate(children.length, (idx) {
        final active = idx == selectedIndex;
        return IgnorePointer(
          ignoring: !active,
          child: TickerMode(
            enabled: active,
            child: AnimatedOpacity(
              opacity: active ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: AnimatedScale(
                scale: active ? 1.0 : 0.985,
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutQuart,
                child: children[idx],
              ),
            ),
          ),
        );
      }),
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
                        fontWeight:
                            active ? FontWeight.w700 : FontWeight.w500,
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
