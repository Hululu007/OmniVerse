import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/omni_theme.dart';

/// OLED 纯黑背景画布（让彩色封面海报成为视觉绝对主角，玻璃层直接折射下方封面光影）。
///
/// 同时也是每个 Tab 页面的"独立不透明底色"：页面自身必须铺满该底色，
/// 否则一旦上层出现半透明/毛玻璃合成，就会把下层页面的文字与海报透出来。
class GlassBackdrop extends StatelessWidget {
  final Widget child;

  const GlassBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: OmniTheme.bgDeep,
      child: child,
    );
  }
}

/// iOS 26 风格高通透液态毛玻璃表面（更低底色不透明度 + 强高斯模糊 + 清晰玻璃棱边）
class GlassSurface extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final double blurSigma;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final Color? tintColor;
  final double opacity;
  final double borderOpacity;
  final List<BoxShadow>? shadows;

  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = 22,
    this.blurSigma = 28,
    this.padding,
    this.margin,
    this.tintColor,
    this.opacity = 0.055,
    this.borderOpacity = 0.20,
    this.shadows,
  });

  @override
  Widget build(BuildContext context) {
    final tint = tintColor ?? Colors.white;
    final radius = BorderRadius.circular(borderRadius);

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: shadows ??
            [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  tint.withValues(alpha: (opacity + 0.05).clamp(0.0, 0.30)),
                  tint.withValues(alpha: opacity.clamp(0.0, 0.22)),
                  Colors.white
                      .withValues(alpha: (opacity * 0.45).clamp(0.0, 0.12)),
                ],
              ),
              border: Border.all(
                width: 0.85,
                color: Colors.white.withValues(alpha: borderOpacity),
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// iOS 丝滑弹性按压反馈包装器（轻压微缩 + 触感反馈）
class GlassPressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double pressedScale;

  const GlassPressable({
    super.key,
    required this.child,
    this.onTap,
    this.pressedScale = 0.965,
  });

  @override
  State<GlassPressable> createState() => _GlassPressableState();
}

class _GlassPressableState extends State<GlassPressable> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed == v) return;
    setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null ? null : (_) => _setPressed(true),
      onTapUp: widget.onTap == null
          ? null
          : (_) {
              _setPressed(false);
              HapticFeedback.selectionClick();
              widget.onTap?.call();
            },
      onTapCancel: () => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        // 注意：这里刻意不使用 Opacity / AnimatedOpacity —— 子树内含 BackdropFilter，
        // 叠加透明图层会破坏毛玻璃折射，按压反馈仅通过弹性缩放表达。
        child: widget.child,
      ),
    );
  }
}

/// iOS 风格高通透悬浮圆形玻璃按钮
class GlassIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  final Color? iconColor;
  final double size;

  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.iconColor,
    this.size = 40,
  });

  @override
  Widget build(BuildContext context) {
    final btn = GlassPressable(
      onTap: onTap,
      pressedScale: 0.90,
      child: GlassSurface(
        borderRadius: size / 2,
        blurSigma: 24,
        opacity: 0.07,
        borderOpacity: 0.22,
        shadows: const [],
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(
            icon,
            size: 19,
            color: iconColor ?? OmniTheme.textPrimary,
          ),
        ),
      ),
    );

    if (tooltip == null) return btn;
    return Tooltip(message: tooltip!, child: btn);
  }
}

/// 顶部玻璃大标题头栏
class GlassPageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;

  const GlassPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                    color: OmniTheme.textPrimary,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: OmniTheme.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          ...actions.map(
            (a) => Padding(
              padding: const EdgeInsets.only(left: 10),
              child: a,
            ),
          ),
        ],
      ),
    );
  }
}
