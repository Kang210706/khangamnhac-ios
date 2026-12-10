import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'providers/app_state.dart';
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'screens/search_screen.dart';
import 'screens/settings_screen.dart';
import 'services/app_update_service.dart';
import 'services/audio_handler.dart';
import 'services/hive_cache_service.dart';
import 'services/progressive_audio_cache_service.dart';
import 'services/remote_config_service.dart';
import 'services/supabase_sync_service.dart';
import 'theme/app_theme.dart';
import 'utils/app_strings.dart';
import 'widgets/glass_components.dart';
import 'widgets/mini_player.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSize = 80;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 64 << 20;

  await HiveCacheService.init();
  RemoteConfigService.loadCachedSync();

  final KhangAudioHandler audioHandler = Platform.isWindows
      ? KhangAudioHandler()
      : await AudioService.init(
          builder: () => KhangAudioHandler(),
          config: const AudioServiceConfig(
            androidNotificationChannelId: 'com.khangmusic.audio',
            androidNotificationChannelName: 'Khang Music',
            androidNotificationOngoing: true,
          ),
        );

  final appState = AppState(audioHandler: audioHandler);

  runApp(
    ProviderScope(
      overrides: [
        appStateProvider.overrideWith((ref) => appState),
      ],
      child: const KhangMusicApp(),
    ),
  );

  unawaited(_bootstrapBackgroundServices(appState));
}

Future<void> _bootstrapBackgroundServices(AppState appState) async {
  await Future.wait([
    ProgressiveAudioCacheService.instance.init(),
    appState.initLocalLibrary(),
    dotenv.load(fileName: '.env').catchError((_) {}),
    HiveCacheService.pruneAllCaches(maxEntries: 150),
  ]);
  await SupabaseSyncService.initialize();
  unawaited(RemoteConfigService.refreshFromSupabase());
  appState.initCloudAuth();
}

class KhangMusicApp extends ConsumerWidget {
  const KhangMusicApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLight = ref.watch(
      appStateProvider.select((s) => s.isLightTheme),
    );
    ref.watch(
      appStateProvider.select((s) => s.languageCode),
    );

    SystemChrome.setSystemUIOverlayStyle(
      isLight ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
    );

    return MaterialApp(
      title: 'Khang Music',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.buildTheme(isLight),
      home: const MainShell(),
    );
  }
}

class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell>
    with WidgetsBindingObserver {
  final ValueNotifier<int> _tabIndexNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _librarySegmentNotifier = ValueNotifier<int>(0);
  final ValueNotifier<bool> _navCollapsed = ValueNotifier<bool>(false);
  late final List<Widget> _pages;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkForAppUpdate());
    _pages = [
      HomeScreen(
        onOpenStats: _openStatsTab,
        onOpenSettings: _openSettingsTab,
      ),
      const SearchScreen(),
      LibraryScreen(segmentNotifier: _librarySegmentNotifier),
      const SettingsScreen(),
    ];
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      ref.read(appStateProvider).onAppLifecyclePaused();
    } else if (state == AppLifecycleState.resumed) {
      ref.read(appStateProvider).onAppLifecycleResumed();
    }
  }

  Future<void> _checkForAppUpdate() async {
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    final update = await AppUpdateService.instance.checkForUpdate(
      respectSkipped: true,
    );
    if (update != null && mounted) {
      await AppUpdateService.showUpdateDialog(context, update);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabIndexNotifier.dispose();
    _librarySegmentNotifier.dispose();
    _navCollapsed.dispose();
    super.dispose();
  }

  void _selectTab(int index) {
    HapticFeedback.selectionClick();
    _navCollapsed.value = false;
    if (_tabIndexNotifier.value != index) {
      _tabIndexNotifier.value = index;
    }
  }

  void _openStatsTab() {
    _librarySegmentNotifier.value = 1;
    _selectTab(2);
  }

  void _openSettingsTab() {
    _selectTab(3);
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? 0;
      if (delta > 12 && notification.metrics.pixels > 60) {
        if (!_navCollapsed.value) _navCollapsed.value = true;
      } else if (delta < -10 || notification.metrics.pixels <= 16) {
        if (_navCollapsed.value) _navCollapsed.value = false;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bottomPad = MediaQuery.of(context).padding.bottom > 0 ? 12.0 : 14.0;

    return Scaffold(
      backgroundColor: p.canvas,
      body: NotificationListener<ScrollNotification>(
        onNotification: _handleScrollNotification,
        child: Stack(
          children: [
            ValueListenableBuilder<int>(
              valueListenable: _tabIndexNotifier,
              builder: (_, tabIndex, __) => IndexedStack(
                index: tabIndex,
                children: _pages,
              ),
            ),
            const _StatusNoticeOverlay(),
            Positioned(
              left: 0,
              right: 0,
              bottom: bottomPad,
              child: _MorphingLiquidDock(
                collapsedNotifier: _navCollapsed,
                tabIndexNotifier: _tabIndexNotifier,
                onSelectTab: _selectTab,
                onExpand: () {
                  HapticFeedback.selectionClick();
                  _navCollapsed.value = false;
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusNoticeOverlay extends ConsumerWidget {
  const _StatusNoticeOverlay();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = ref.watch(
      appStateProvider.select((s) => s.statusNotice),
    );
    if (notice == null) return const SizedBox.shrink();
    final p = context.palette;
    return Positioned(
      top: MediaQuery.of(context).padding.top + 12,
      left: 20,
      right: 20,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            decoration: BoxDecoration(
              color: p.isLight
                  ? const Color(0xF5FFFFFF)
                  : const Color(0xF218181C),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: p.borderGlow, width: 0.5),
            ),
            child: Text(
              notice,
              maxLines: 2,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MorphingLiquidDock extends ConsumerStatefulWidget {
  final ValueNotifier<bool> collapsedNotifier;
  final ValueNotifier<int> tabIndexNotifier;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onExpand;

  const _MorphingLiquidDock({
    required this.collapsedNotifier,
    required this.tabIndexNotifier,
    required this.onSelectTab,
    required this.onExpand,
  });

  @override
  ConsumerState<_MorphingLiquidDock> createState() =>
      _MorphingLiquidDockState();
}

class _MorphingLiquidDockState extends ConsumerState<_MorphingLiquidDock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _morphCtrl;
  late final Animation<double> _curve;
  bool _hasTrackCached = false;

  static const double _expandedTabHeight = 56.0;
  static const double _collapsedSize = 52.0;
  static const double _miniExpandedHeight = 58.0;
  static const double _verticalGap = 10.0;
  static const double _horizontalGap = 8.0;

  @override
  void initState() {
    super.initState();
    _morphCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
    _curve = CurvedAnimation(
      parent: _morphCtrl,
      curve: Curves.easeInOutCubicEmphasized,
      reverseCurve: Curves.easeOutCubic,
    );
    widget.collapsedNotifier.addListener(_syncMorphTarget);
  }

  void _syncMorphTarget() {
    final shouldCollapse = widget.collapsedNotifier.value && _hasTrackCached;
    if (shouldCollapse) {
      _morphCtrl.forward();
    } else {
      _morphCtrl.reverse();
    }
  }

  @override
  void dispose() {
    widget.collapsedNotifier.removeListener(_syncMorphTarget);
    _morphCtrl.dispose();
    super.dispose();
  }

  IconData _activeTabIcon(int index) {
    switch (index) {
      case 0:
        return CupertinoIcons.house_fill;
      case 2:
        return CupertinoIcons.music_albums_fill;
      case 3:
        return CupertinoIcons.settings_solid;
      default:
        return CupertinoIcons.search;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    ref.watch(appStateProvider.select((s) => s.languageCode));
    final hasTrack = ref.watch(
      currentTrackProvider.select((t) => t != null),
    );
    if (_hasTrackCached != hasTrack) {
      _hasTrackCached = hasTrack;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncMorphTarget();
      });
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: ResponsiveCenter(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final totalWidth = constraints.maxWidth;
            final expandedTabWidth =
                (totalWidth - _expandedTabHeight - 10.0).clamp(160.0, totalWidth);
            const expandedTotalHeight =
                _miniExpandedHeight + _verticalGap + _expandedTabHeight;

            return AnimatedBuilder(
              animation: _curve,
              builder: (context, _) {
                final t = hasTrack ? _curve.value : 0.0;
                final dockHeight = hasTrack
                    ? lerpDouble(expandedTotalHeight, _collapsedSize, t)!
                    : _expandedTabHeight;
                final tabHeight =
                    lerpDouble(_expandedTabHeight, _collapsedSize, t)!;
                final tabWidth =
                    lerpDouble(expandedTabWidth, _collapsedSize, t)!;
                final searchSize =
                    lerpDouble(_expandedTabHeight, _collapsedSize, t)!;

                final miniBottom =
                    lerpDouble(_expandedTabHeight + _verticalGap, 0.0, t)!;
                final miniHeight =
                    lerpDouble(_miniExpandedHeight, _collapsedSize, t)!;
                final sideInset =
                    lerpDouble(0.0, _collapsedSize + _horizontalGap, t)!;

                final tabsOpacity = (1.0 - t * 2.2).clamp(0.0, 1.0);
                final collapsedIconOpacity = ((t - 0.42) * 2.1).clamp(0.0, 1.0);
                final isCompact = t > 0.5;

                return ValueListenableBuilder<int>(
                  valueListenable: widget.tabIndexNotifier,
                  builder: (context, currentIndex, _) {
                    return SizedBox(
                      height: dockHeight,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          if (hasTrack)
                            Positioned(
                              left: sideInset,
                              right: sideInset,
                              bottom: miniBottom,
                              height: miniHeight,
                              child: RepaintBoundary(
                                child: MiniPlayer(
                                  compact: isCompact,
                                  embedded: true,
                                ),
                              ),
                            ),
                          Positioned(
                            left: 0,
                            bottom: 0,
                            width: tabWidth,
                            height: tabHeight,
                            child: RepaintBoundary(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: isCompact ? widget.onExpand : null,
                                child: Container(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: p.isLight
                                          ? [
                                              const Color(0xFAFFFFFF),
                                              const Color(0xF0F1F5F9),
                                            ]
                                          : [
                                              const Color(0xFA191C24),
                                              const Color(0xF50E1016),
                                            ],
                                    ),
                                    borderRadius: BorderRadius.circular(32),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: p.isLight ? 0.12 : 0.42,
                                        ),
                                        blurRadius: 18,
                                        offset: const Offset(0, 6),
                                      ),
                                    ],
                                    border: Border.all(
                                      color: isCompact
                                          ? p.accent.withValues(alpha: 0.65)
                                          : (p.isLight
                                              ? Colors.black
                                                  .withValues(alpha: 0.10)
                                              : Colors.white
                                                  .withValues(alpha: 0.16)),
                                      width: 0.9,
                                    ),
                                  ),
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      if (tabsOpacity > 0.01)
                                        IgnorePointer(
                                          ignoring: isCompact,
                                          child: Opacity(
                                            opacity: tabsOpacity,
                                            child: Row(
                                              children: [
                                                _NavTabItem(
                                                  active: currentIndex == 0,
                                                  icon: CupertinoIcons.house,
                                                  activeIcon:
                                                      CupertinoIcons.house_fill,
                                                  label:
                                                      tr('Trang chủ', 'Home'),
                                                  onTap: () =>
                                                      widget.onSelectTab(0),
                                                ),
                                                _NavTabItem(
                                                  active: currentIndex == 2,
                                                  icon: CupertinoIcons
                                                      .music_albums,
                                                  activeIcon: CupertinoIcons
                                                      .music_albums_fill,
                                                  label:
                                                      tr('Thư viện', 'Library'),
                                                  onTap: () =>
                                                      widget.onSelectTab(2),
                                                ),
                                                _NavTabItem(
                                                  active: currentIndex == 3,
                                                  icon: CupertinoIcons.settings,
                                                  activeIcon: CupertinoIcons
                                                      .settings_solid,
                                                  label: tr(
                                                      'Cài đặt', 'Settings'),
                                                  onTap: () =>
                                                      widget.onSelectTab(3),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      if (collapsedIconOpacity > 0.01)
                                        Opacity(
                                          opacity: collapsedIconOpacity,
                                          child: Icon(
                                            _activeTabIcon(currentIndex),
                                            size: 21,
                                            color: p.accent,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: RepaintBoundary(
                              child: _LiquidGlassCircleButton(
                                icon: CupertinoIcons.search,
                                active: currentIndex == 1,
                                size: searchSize,
                                onTap: () => widget.onSelectTab(1),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _LiquidGlassCircleButton extends StatelessWidget {
  final IconData icon;
  final bool active;
  final double size;
  final VoidCallback onTap;

  const _LiquidGlassCircleButton({
    required this.icon,
    required this.active,
    this.size = 54,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: p.isLight
                ? [
                    const Color(0xFAFFFFFF),
                    const Color(0xF0F1F5F9),
                  ]
                : [
                    const Color(0xFA191C24),
                    const Color(0xF50E1016),
                  ],
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: p.isLight ? 0.12 : 0.40),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
          border: Border.all(
            color: active
                ? p.accent.withValues(alpha: 0.65)
                : (p.isLight
                    ? Colors.black.withValues(alpha: 0.10)
                    : Colors.white.withValues(alpha: 0.16)),
            width: 0.9,
          ),
        ),
        child: Icon(
          icon,
          size: 22,
          color: active ? p.accent : p.textPrimary,
        ),
      ),
    );
  }
}

class _NavTabItem extends StatefulWidget {
  final bool active;
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final VoidCallback onTap;

  const _NavTabItem({
    required this.active,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.onTap,
  });

  @override
  State<_NavTabItem> createState() => _NavTabItemState();
}

class _NavTabItemState extends State<_NavTabItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final highlighted = widget.active || _hovered;

    return Expanded(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: kMicroDuration,
            curve: kMicroCurve,
            margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
            decoration: BoxDecoration(
              color: widget.active
                  ? p.accent.withValues(alpha: p.isLight ? 0.14 : 0.16)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: widget.active
                    ? p.accent.withValues(alpha: 0.28)
                    : Colors.transparent,
                width: 0.8,
              ),
            ),
            child: AnimatedScale(
              scale: _hovered ? 1.05 : 1.0,
              duration: kMicroDuration,
              curve: kMicroCurve,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    widget.active ? widget.activeIcon : widget.icon,
                    size: 21,
                    color: highlighted ? p.accent : p.textSecondary,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.label,
                    style: TextStyle(
                      fontSize: 10.5,
                      letterSpacing: -0.1,
                      fontWeight:
                          widget.active ? FontWeight.w700 : FontWeight.w500,
                      color: highlighted ? p.accent : p.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
