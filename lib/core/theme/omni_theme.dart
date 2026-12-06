import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../models/media_channel.dart';

/// OmniVerse 纯黑 OLED 极简通透主题
class OmniTheme {
  /// OLED 纯黑底层画布：每个 Tab 页面都以此铺满自身，保证页面不透明、
  /// 不会因为背景透明而把下层页面的文字/卡片/海报透出来。
  static const Color bgDeep = Color(0xFF000000);
  static const Color background = bgDeep;
  static const Color surface = Color(0xFF0D0F14);
  static const Color surfaceElevated = Color(0xFF161922);

  static const String fontFamily = 'AnthropicSerif';
  static const List<String> fontFallback = [
    'PingFang SC',
    'Hiragino Sans GB',
    'Microsoft YaHei',
    'sans-serif',
  ];

  // 克制单主强调色与中性文本层级（遵循 DESIGN.md）
  static const Color accent = Color(0xFF5AC8FA);
  static const Color accentCyan = Color(0xFF5AC8FA);
  static const Color accentPink = Color(0xFFFF6BA9);
  static const Color textPrimary = Color(0xFFF5F7FA);
  static const Color textSecondary = Color(0xFF9CA3AF);
  static const Color textTertiary = Color(0xFF6B7280);
  static const Color borderSubtle = Color(0x14FFFFFF);
  static const Color success = Color(0xFF34D399);
  static const Color warning = Color(0xFFFBBF24);
  static const Color danger = Color(0xFFF87171);

  /// 四大频道专属标识色
  static Color channelColor(MediaChannel channel) {
    return switch (channel) {
      MediaChannel.video => const Color(0xFF5AC8FA), // 影视
      MediaChannel.anime => const Color(0xFFFF6BA9), // 动漫
      MediaChannel.comic => const Color(0xFFFFCC5C), // 漫画
      MediaChannel.novel => const Color(0xFF4ADE80), // 小说
    };
  }

  /// 全局 iOS 风格弹性滚动物理特性
  static const ScrollPhysics iosScrollPhysics = BouncingScrollPhysics(
    parent: AlwaysScrollableScrollPhysics(),
  );

  static ThemeData darkTheme() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
      scaffoldBackgroundColor: background,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.white.withValues(alpha: 0.04),
      colorScheme: const ColorScheme.dark(
        primary: accent,
        secondary: accentCyan,
        surface: surface,
        error: danger,
      ),
      cupertinoOverrideTheme: const CupertinoThemeData(
        brightness: Brightness.dark,
        primaryColor: accent,
        barBackgroundColor: Color(0x66000000),
        textTheme: CupertinoTextThemeData(
          textStyle: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
            color: textPrimary,
          ),
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
          TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
        },
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          color: textPrimary,
          fontSize: 26,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xE810131A),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xE8141822),
        contentTextStyle: const TextStyle(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          color: textPrimary,
          fontSize: 13,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.05),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: accent, width: 1.2),
        ),
      ),
    );
  }
}
