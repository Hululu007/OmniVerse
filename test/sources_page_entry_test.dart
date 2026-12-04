import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/providers/app_providers.dart';
import 'package:omniverse/core/storage/settings_repository.dart';
import 'package:omniverse/features/player/native_player_page.dart';
import 'package:omniverse/features/sources/sources_page.dart';

/// 源中心快捷入口组件测试：本地规则导入与本地视频播放入口
Widget _wrapSourcesPage() {
  final repo = SettingsRepository();
  return ProviderScope(
    overrides: [
      omniSettingsProvider.overrideWith(
        (_) => OmniSettingsNotifier(repo, autoLoad: false),
      ),
      sourcesProvider.overrideWith(
        (_) => SourcesNotifier(
          initialState: const AsyncValue.data([]),
          autoLoad: false,
        ),
      ),
    ],
    child: const MaterialApp(home: Scaffold(body: SourcesPage())),
  );
}

Future<void> _pumpSourcesPage(WidgetTester tester) async {
  tester.view.devicePixelRatio = 2.0;
  tester.view.physicalSize = const Size(390 * 2, 2000);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_wrapSourcesPage());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('源中心提供「导入本地规则 (.json)」与「播本地视频」快捷入口', (tester) async {
    await _pumpSourcesPage(tester);

    expect(find.text('源中心'), findsOneWidget);
    expect(find.text('导入本地规则 (.json)'), findsOneWidget);
    expect(find.text('播本地视频'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.folder_badge_plus), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.play_circle), findsOneWidget);

    // 本地视频入口紧邻本地漫画 / 小说入口
    expect(find.text('读本地漫画 (.cbz)'), findsOneWidget);
    expect(find.text('读本地小说 (.txt/.epub)'), findsOneWidget);
  });

  testWidgets('页面副标题涵盖本地视频 / 漫画 / 小说，且无第三方品牌文案', (tester) async {
    await _pumpSourcesPage(tester);

    expect(
      find.text('规则仓库 · 自定义视频源 · 本地视频 / 漫画 / 小说'),
      findsOneWidget,
    );

    final renderedTexts = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .join('\n');
    for (final banned in const [
      'Kazumi',
      'kazumi',
      '苹果 CMS',
      'MacCMS',
      'maccms',
      '毛玻璃',
      'Liquid Glass',
    ]) {
      expect(renderedTexts.contains(banned), isFalse,
          reason: '源中心出现禁用文案：$banned');
    }
  });

  testWidgets('新增入口不会在未选择文件时误跳转播放器', (tester) async {
    await _pumpSourcesPage(tester);

    expect(find.byType(NativePlayerPage), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
