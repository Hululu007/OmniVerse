import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../models/media_channel.dart';

/// OmniVerse iOS 液态毛玻璃（纯黑 OLED 极简通透主题）
class OmniTheme {
  /// OLED 纯黑底层画布：每个 Tab 页面都以此铺满自身，保证页面不透明、
  /// 不会因为背景透明而把下层页面的文字/卡片/海报透出来。
  static const Color bgDeep = Color(0xFF000000);
  static const Color background = bgDeep;
  static const Color surface = Color(0xFF0D0F14);
  static const Color surfaceElevated = Color(0xFF161922);

  // iOS 风格高通透强调色
  static const Color accent = Color(0xFF5E8BFF);
  static const Color accentCyan = Color(0xFF5CE1E6);
  static const Color accentPink = Color(0xFFFF6BA9);
  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFFA8B3C5);
  static const Color textTertiary = Color(0xFF6B768A);
  static const Color success = Color(0xFF34D399);
  static const Color warning = Color(0xFFFBBF24);
  static const Color danger = Color(0xFFFF5C72);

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
      scaffoldBackgroundColor: background,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.white.withValues(alpha: 0.05),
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
          color: textPrimary,
          fontSize: 28,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.6,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xCC11131A),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xCC141720),
        contentTextStyle: const TextStyle(color: textPrimary, fontSize: 13),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.06),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: accentCyan, width: 1.4),
        ),
      ),
    );
  }
}
