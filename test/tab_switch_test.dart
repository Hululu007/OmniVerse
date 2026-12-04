import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/app.dart';
import 'package:omniverse/core/providers/app_providers.dart';
import 'package:omniverse/core/storage/settings_repository.dart';
import 'package:omniverse/core/widgets/poster_artwork.dart';

/// Tab 页面重叠透底回归测试：
/// 任意时刻只允许当前 Tab 页面参与绘制，其余页面必须 Offstage 隐藏，
/// 切换过程中也不能出现两页同屏交叉残留。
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

/// 各 Tab 页面独有的可见文案（避免与底栏 label 混淆）
const _discoverText = '万象发现';
const _libraryText = '跨设备同步你的追番、观影、书架与漫架';
const _sourcesText = '规则仓库 · 自定义视频源 · 本地视频 / 漫画 / 小说';
const _downloadsText = '离线缓存';
const _settingsText = '偏好设置 · 凭证仅存本机';

Future<void> _pumpPhoneApp(WidgetTester tester) async {
  tester.view.devicePixelRatio = 2.0;
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_wrapApp());
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    PosterArtwork.disableNetworkImagesForTest = true;
  });

  testWidgets('初始只渲染「发现」页，其余 Tab 页面不参与绘制', (tester) async {
    await _pumpPhoneApp(tester);

    expect(find.text(_discoverText), findsOneWidget);
    expect(find.text(_libraryText), findsNothing);
    expect(find.text(_sourcesText), findsNothing);
    expect(find.text(_downloadsText), findsNothing);
    expect(find.text(_settingsText), findsNothing);
  });

  testWidgets('切换 Tab 的瞬间旧页立即消失，不会两页同屏叠影', (tester) async {
    await _pumpPhoneApp(tester);

    await tester.tap(find.byIcon(CupertinoIcons.cube_box));
    // 只推进首帧：此时入场遮罩仍在，旧页面必须已经彻底 Offstage
    await tester.pump();

    expect(find.text(_discoverText), findsNothing);
    expect(find.text(_sourcesText), findsOneWidget);

    // 动画结束后依旧是单页可见
    await tester.pumpAndSettle();
    expect(find.text(_discoverText), findsNothing);
    expect(find.text(_sourcesText), findsOneWidget);
  });

  testWidgets('连续切换多个 Tab 后始终只有一个页面可见', (tester) async {
    await _pumpPhoneApp(tester);

    // 发现 -> 缓存
    await tester.tap(find.byIcon(CupertinoIcons.arrow_down_circle));
    await tester.pumpAndSettle();
    expect(find.text(_downloadsText), findsOneWidget);
    expect(find.text(_discoverText), findsNothing);
    expect(find.text(_sourcesText), findsNothing);

    // 缓存 -> 设置
    await tester.tap(find.byIcon(CupertinoIcons.slider_horizontal_3));
    await tester.pumpAndSettle();
    expect(find.text(_settingsText), findsOneWidget);
    expect(find.text(_downloadsText), findsNothing);
    expect(find.text(_discoverText), findsNothing);

    // 设置 -> 追更库
    await tester.tap(find.byIcon(CupertinoIcons.bookmark));
    await tester.pumpAndSettle();
    expect(find.text(_libraryText), findsOneWidget);
    expect(find.text(_settingsText), findsNothing);
    expect(find.text(_discoverText), findsNothing);

    // 回到发现页：页面保活且其它页面全部隐藏
    await tester.tap(find.byIcon(CupertinoIcons.compass));
    await tester.pumpAndSettle();
    expect(find.text(_discoverText), findsOneWidget);
    expect(find.text(_libraryText), findsNothing);
    expect(find.text(_settingsText), findsNothing);
    expect(find.text(_downloadsText), findsNothing);
  });

  testWidgets('平板断点下同样只渲染当前 Tab 页面', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1024, 1366);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_wrapApp());
    await tester.pumpAndSettle();

    expect(find.text(_discoverText), findsOneWidget);
    expect(find.text(_downloadsText), findsNothing);

    await tester.tap(find.byIcon(CupertinoIcons.arrow_down_circle));
    await tester.pumpAndSettle();

    expect(find.text(_downloadsText), findsOneWidget);
    expect(find.text(_discoverText), findsNothing);
  });

  testWidgets('源中心 UI 完全去第三方品牌化', (tester) async {
    await _pumpPhoneApp(tester);

    await tester.tap(find.byIcon(CupertinoIcons.cube_box));
    await tester.pumpAndSettle();

    // 快捷入口使用中性文案
    expect(find.text('+ 视频接口源'), findsOneWidget);
    expect(find.text('+ 网页解析规则'), findsOneWidget);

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
      'uzVideo',
      'M3 规划',
      'M4 弹幕池',
    ]) {
      expect(
        renderedTexts.contains(banned),
        isFalse,
        reason: '源中心不得出现第三方项目名或阶段标签：$banned',
      );
    }
  });

  testWidgets('底部导航栏水平拖动可跟手切换 Tab 并精准落位', (tester) async {
    await _pumpPhoneApp(tester);
    expect(find.text(_discoverText), findsOneWidget);

    // 从「发现」标签按住向右拖动，逐个跨入相邻槽位
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('发现')),
    );
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(const Offset(25, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }

    // 拖过第二个槽位时页面已经实时跟随切换，无需松手
    expect(find.text(_libraryText), findsOneWidget);
    expect(find.text(_discoverText), findsNothing);

    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(const Offset(25, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    // 松手后落位到「缓存」，且依旧只有一个页面可见
    expect(find.text(_downloadsText), findsOneWidget);
    expect(find.text(_discoverText), findsNothing);
    expect(find.text(_libraryText), findsNothing);
    expect(find.text(_sourcesText), findsNothing);
  });

  testWidgets('五个主页面不出现风格自述与第三方平台文案', (tester) async {
    await _pumpPhoneApp(tester);

    const bannedWords = [
      '毛玻璃',
      '液态',
      'Liquid Glass',
      '玻璃风格',
      '哔哩哔哩',
      '腾讯视频',
      '爱奇艺',
      'Kazumi',
      '苹果 CMS',
    ];
    const icons = [
      CupertinoIcons.compass,
      CupertinoIcons.bookmark,
      CupertinoIcons.cube_box,
      CupertinoIcons.arrow_down_circle,
      CupertinoIcons.slider_horizontal_3,
    ];

    for (var i = 0; i < icons.length; i++) {
      if (i > 0) {
        await tester.tap(find.byIcon(icons[i]));
        await tester.pumpAndSettle();
      }
      final renderedTexts = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .join('\n');
      for (final banned in bannedWords) {
        expect(
          renderedTexts.contains(banned),
          isFalse,
          reason: '第 ${i + 1} 个主页面出现禁用文案：$banned',
        );
      }
    }
  });

  testWidgets('私有媒体库快捷入口可打开 Emby / WebDAV 表单', (tester) async {
    await _pumpPhoneApp(tester);
    await tester.tap(find.byIcon(CupertinoIcons.cube_box));
    await tester.pumpAndSettle();

    expect(find.text('+ Emby / Jellyfin'), findsOneWidget);
    expect(find.text('+ WebDAV / Alist'), findsOneWidget);

    await tester.tap(find.text('+ Emby / Jellyfin'));
    await tester.pumpAndSettle();
    expect(find.text('添加 Emby / Jellyfin'), findsOneWidget);
    expect(find.text('API Key / AccessToken'), findsOneWidget);

    // 切换到账号密码一键登录
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('+ WebDAV / Alist'));
    await tester.pumpAndSettle();
    expect(find.text('添加 WebDAV / Alist'), findsOneWidget);
    expect(find.text('根目录（默认 /）'), findsOneWidget);
    expect(find.text('密码（可选）'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
