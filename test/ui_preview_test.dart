import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/app.dart';
import 'package:omniverse/core/providers/app_providers.dart';
import 'package:omniverse/core/storage/settings_repository.dart';
import 'package:omniverse/core/theme/omni_theme.dart';
import 'package:omniverse/core/widgets/poster_artwork.dart';

/// 手机 / 平板 / 桌面三尺寸真实 UI 预览截图测试
Future<void> _loadRealFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) {
    final iconFont = File(
      '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (iconFont.existsSync()) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(iconFont.readAsBytesSync())));
      await loader.load();
    }
  }

  // 1.1 加载 CupertinoIcons 字体，确保 iOS 风格图标在 Golden 截图中高清渲染
  try {
    final cupertinoBytes = await rootBundle
        .load('packages/cupertino_icons/assets/CupertinoIcons.ttf');
    final cupertinoLoader =
        FontLoader('packages/cupertino_icons/CupertinoIcons')
          ..addFont(Future.value(cupertinoBytes));
    await cupertinoLoader.load();
  } catch (_) {}

  const candidateFontPaths = [
    '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
    '/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc',
    '/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc',
    '/usr/share/fonts/truetype/wqy/wqy-zenhei.ttc',
    r'C:\Windows\Fonts\msyh.ttc',
  ];
  for (final p in candidateFontPaths) {
    final f = File(p);
    if (f.existsSync()) {
      final bytes = ByteData.sublistView(f.readAsBytesSync());
      // 同时注册为默认 Roboto 与主题声明的中文回退家族，
      // 否则自定义 fontFamily 命不中中文字形，Golden 会出现豆腐块。
      for (final family in {'Roboto', ...OmniTheme.fontFallback}) {
        final loader = FontLoader(family)..addFont(Future.value(bytes));
        await loader.load();
      }
      break;
    }
  }

  // 1.2 加载仓库内品牌字体，保证 Golden 使用的字体与应用运行时完全一致
  try {
    final brandBytes = await rootBundle.load(
      'assets/fonts/AnthropicSerifWebText-Full.ttf',
    );
    final brandLoader = FontLoader(OmniTheme.fontFamily)
      ..addFont(Future.value(brandBytes));
    await brandLoader.load();
  } catch (_) {}
}

Widget _wrapApp() {
  final repo = SettingsRepository();
  return ProviderScope(
    overrides: [
      omniSettingsProvider.overrideWith(
        (_) => OmniSettingsNotifier(repo, autoLoad: false),
      ),
      libraryWorksProvider.overrideWith(
        (_) => LibraryWorksNotifier(
          initialState: const AsyncValue.data([]),
          autoLoad: false,
        ),
      ),
      sourcesProvider.overrideWith(
        (_) => SourcesNotifier(
          initialState: const AsyncValue.data([]),
          autoLoad: false,
        ),
      ),
    ],
    child: const OmniVerseApp(checkUpdateOnLaunch: false),
  );
}

void main() {
  setUpAll(() async {
    PosterArtwork.disableNetworkImagesForTest = true;
    await _loadRealFonts();
  });

  testWidgets('render responsive UI previews (phone, tablet, desktop)',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 1. 手机竖屏（390x844）
    tester.view.devicePixelRatio = 2.0;
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    await tester.pumpWidget(_wrapApp());
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/preview_1_phone_discover.png'),
    );

    // 2. 平板（1024x1366）
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1024, 1366);
    await tester.pumpWidget(_wrapApp());
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/preview_2_tablet_discover.png'),
    );

    // 3. Windows 桌面宽屏（1600x900）
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1600, 900);
    await tester.pumpWidget(_wrapApp());
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/preview_3_desktop_discover.png'),
    );
  });
}
