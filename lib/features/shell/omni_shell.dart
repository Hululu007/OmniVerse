import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/platform/adaptive_scaffold.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/app_update_service.dart';
import '../discover/discover_page.dart';
import '../downloads/downloads_page.dart';
import '../library/library_page.dart';
import '../settings/settings_page.dart';
import '../sources/sources_page.dart';
import 'app_lock_screen.dart';

/// OmniVerse 统一中枢主外壳（iOS 液态毛玻璃导航 + 丝滑页面切换 + 隐私锁与防窥模糊遮罩）
class OmniShell extends ConsumerStatefulWidget {
  final int initialIndex;
  final bool checkUpdateOnLaunch;

  const OmniShell({
    super.key,
    this.initialIndex = 0,
    this.checkUpdateOnLaunch = true,
  });

  @override
  ConsumerState<OmniShell> createState() => _OmniShellState();
}

class _OmniShellState extends ConsumerState<OmniShell>
    with WidgetsBindingObserver {
  late int _index;
  bool _checkedUpdate = false;
  bool _unlockedThisSession = false;
  bool _inPrivacyCurtain = false;

  static const _destinations = [
    NavDestinationItem(
      label: '发现',
      icon: CupertinoIcons.compass,
      selectedIcon: CupertinoIcons.compass_fill,
    ),
    NavDestinationItem(
      label: '追更库',
      icon: CupertinoIcons.bookmark,
      selectedIcon: CupertinoIcons.bookmark_fill,
    ),
    NavDestinationItem(
      label: '源中心',
      icon: CupertinoIcons.cube_box,
      selectedIcon: CupertinoIcons.cube_box_fill,
    ),
    NavDestinationItem(
      label: '缓存',
      icon: CupertinoIcons.arrow_down_circle,
      selectedIcon: CupertinoIcons.arrow_down_circle_fill,
    ),
    NavDestinationItem(
      label: '设置',
      icon: CupertinoIcons.slider_horizontal_3,
      selectedIcon: CupertinoIcons.slider_horizontal_3,
    ),
  ];

  static const _pages = [
    DiscoverPage(),
    LibraryPage(),
    SourcesPage(),
    DownloadsPage(),
    SettingsPage(),
  ];

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    WidgetsBinding.instance.addObserver(this);
    if (widget.checkUpdateOnLaunch) {
      Future<void>.delayed(const Duration(seconds: 2), _checkUpdateSilently);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final settings = ref.read(omniSettingsProvider);
    final lockActive =
        settings.appLockEnabled && settings.appLockPinHash.isNotEmpty;
    if (!lockActive) return;

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      setState(() {
        _inPrivacyCurtain = true;
        if (settings.lockOnBackground && state == AppLifecycleState.paused) {
          _unlockedThisSession = false;
        }
      });
    } else if (state == AppLifecycleState.resumed) {
      setState(() => _inPrivacyCurtain = false);
    }
  }

  Future<void> _checkUpdateSilently() async {
    if (_checkedUpdate || !mounted) return;
    _checkedUpdate = true;
    final settings = ref.read(omniSettingsProvider);
    if (!settings.autoCheckUpdate) return;
    final res = await AppUpdateService.checkForUpdate(
      feedUrl: settings.updateFeedUrl,
    );
    if (!mounted) return;
    if (res.hasUpdate && res.release != null) {
      await AppUpdateService.showUpdateDialog(
        context,
        release: res.release!,
        feedUrl: settings.updateFeedUrl,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(omniSettingsProvider);
    final lockActive =
        settings.appLockEnabled && settings.appLockPinHash.isNotEmpty;
    final needUnlock = lockActive && !_unlockedThisSession;

    return Stack(
      children: [
        AdaptiveScaffold(
          selectedIndex: _index,
          onDestinationSelected: (i) => setState(() => _index = i),
          destinations: _destinations,
          pages: _pages,
        ),
        if (needUnlock)
          Positioned.fill(
            child: AppLockScreen(
              expectedHash: settings.appLockPinHash,
              onUnlocked: () => setState(() => _unlockedThisSession = true),
            ),
          )
        else if (_inPrivacyCurtain)
          Positioned.fill(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
              child: const ColoredBox(
                color: Color(0xBB060812),
                child: Center(
                  child: Icon(
                    CupertinoIcons.lock_fill,
                    size: 42,
                    color: Colors.white30,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
