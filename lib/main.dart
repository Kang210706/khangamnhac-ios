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
import 'services/audio_handler.dart';
import 'services/hive_cache_service.dart';
import 'services/progressive_audio_cache_service.dart';
import 'services/remote_config_service.dart';
import 'services/supabase_sync_service.dart';
import 'theme/app_theme.dart';
import 'widgets/glass_components.dart';
import 'widgets/mini_player.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSize = 100;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 80 << 20;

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
  int _currentIndex = 0;
  final ValueNotifier<int> _librarySegmentNotifier = ValueNotifier<int>(0);
  final ValueNotifier<bool> _navCollapsed = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      ref.read(appStateProvider).onAppLifecyclePaused();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _librarySegmentNotifier.dispose();
    _navCollapsed.dispose();
    super.dispose();
  }

  void _openStatsTab() {
    _librarySegmentNotifier.value = 1;
    _navCollapsed.value = false;
    setState(() => _currentIndex = 2);
  }

  void _openSettingsTab() {
    _navCollapsed.value = false;
    setState(() => _currentIndex = 3);
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? 0;
      if (delta > 10 && notification.metrics.pixels > 60) {
        if (!_navCollapsed.value) _navCollapsed.value = true;
      } else if (delta < -8 || notification.metrics.pixels <= 16) {
        if (_navCollapsed.value) _navCollapsed.value = false;
      }
    }
    return false;
  }

  IconData _activeTabIcon() {
    switch (_currentIndex) {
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
    final notice = ref.watch(
      appStateProvider.select((s) => s.statusNotice),
    );
    final hasTrack = ref.watch(
      currentTrackProvider.select((t) => t != null),
    );

    final pages = [
      HomeScreen(
        onOpenStats: _openStatsTab,
        onOpenSettings: _openSettingsTab,
      ),
      const SearchScreen(),
      LibraryScreen(segmentNotifier: _librarySegmentNotifier),
      const SettingsScreen(),
    ];

    return Scaffold(
      backgroundColor: p.canvas,
      body: NotificationListener<ScrollNotification>(
        onNotification: _handleScrollNotification,
        child: Stack(
          children: [
            IndexedStack(
              index: _currentIndex,
              children: pages,
            ),
            if (notice != null)
              Positioned(
                top: MediaQuery.of(context).padding.top + 12,
                left: 20,
                right: 20,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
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
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: ValueListenableBuilder<bool>(
                    valueListenable: _navCollapsed,
                    builder: (context, collapsed, _) {
                      final showCompact = collapsed && hasTrack;
                      return AnimatedSwitcher(
                        duration: const Duration(milliseconds: 320),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        child: showCompact
                            ? Padding(
                                key: const ValueKey('dock_collapsed'),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 14),
                                child: ResponsiveCenter(
                                  child: Row(
                                    children: [
                                      _LiquidGlassCircleButton(
                                        icon: _activeTabIcon(),
                                        active: true,
                                        onTap: () {
                                          HapticFeedback.selectionClick();
                                          _navCollapsed.value = false;
                                        },
                                      ),
                                      const SizedBox(width: 10),
                                      const Expanded(
                                        child: RepaintBoundary(
                                          child: MiniPlayer(compact: true),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      _LiquidGlassCircleButton(
                                        icon: CupertinoIcons.search,
                                        active: _currentIndex == 1,
                                        onTap: () {
                                          HapticFeedback.selectionClick();
                                          _navCollapsed.value = false;
                                          setState(() => _currentIndex = 1);
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : Column(
                                key: const ValueKey('dock_expanded'),
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const RepaintBoundary(child: MiniPlayer()),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    child: ResponsiveCenter(
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(32),
                                              child: BackdropFilter(
                                                filter: ImageFilter.blur(
                                                  sigmaX: 16,
                                                  sigmaY: 16,
                                                ),
                                                child: Container(
                                                  height: 58,
                                                  decoration: BoxDecoration(
                                                    gradient: LinearGradient(
                                                      begin: Alignment.topLeft,
                                                      end:
                                                          Alignment.bottomRight,
                                                      colors: p.isLight
                                                          ? [
                                                              Colors.white
                                                                  .withValues(
                                                                alpha: 0.88,
                                                              ),
                                                              Colors.white
                                                                  .withValues(
                                                                alpha: 0.72,
                                                              ),
                                                            ]
                                                          : [
                                                              Colors.white
                                                                  .withValues(
                                                                alpha: 0.12,
                                                              ),
                                                              Colors.white
                                                                  .withValues(
                                                                alpha: 0.05,
                                                              ),
                                                            ],
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      32,
                                                    ),
                                                    border: Border.all(
                                                      color: p.isLight
                                                          ? Colors.black
                                                              .withValues(
                                                              alpha: 0.10,
                                                            )
                                                          : Colors.white
                                                              .withValues(
                                                              alpha: 0.18,
                                                            ),
                                                      width: 0.8,
                                                    ),
                                                  ),
                                                  child: Row(
                                                    children: [
                                                      _NavTabItem(
                                                        active:
                                                            _currentIndex == 0,
                                                        icon:
                                                            CupertinoIcons.house,
                                                        activeIcon:
                                                            CupertinoIcons
                                                                .house_fill,
                                                        label: 'Trang chủ',
                                                        onTap: () {
                                                          HapticFeedback
                                                              .selectionClick();
                                                          setState(
                                                            () =>
                                                                _currentIndex =
                                                                    0,
                                                          );
                                                        },
                                                      ),
                                                      _NavTabItem(
                                                        active:
                                                            _currentIndex == 2,
                                                        icon: CupertinoIcons
                                                            .music_albums,
                                                        activeIcon:
                                                            CupertinoIcons
                                                                .music_albums_fill,
                                                        label: 'Thư viện',
                                                        onTap: () {
                                                          HapticFeedback
                                                              .selectionClick();
                                                          setState(
                                                            () =>
                                                                _currentIndex =
                                                                    2,
                                                          );
                                                        },
                                                      ),
                                                      _NavTabItem(
                                                        active:
                                                            _currentIndex == 3,
                                                        icon: CupertinoIcons
                                                            .settings,
                                                        activeIcon:
                                                            CupertinoIcons
                                                                .settings_solid,
                                                        label: 'Cài đặt',
                                                        onTap: () {
                                                          HapticFeedback
                                                              .selectionClick();
                                                          setState(
                                                            () =>
                                                                _currentIndex =
                                                                    3,
                                                          );
                                                        },
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          _LiquidGlassCircleButton(
                                            icon: CupertinoIcons.search,
                                            active: _currentIndex == 1,
                                            size: 58,
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              setState(() => _currentIndex = 1);
                                            },
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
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
      child: ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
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
                        Colors.white.withValues(alpha: 0.9),
                        Colors.white.withValues(alpha: 0.72),
                      ]
                    : [
                        Colors.white.withValues(alpha: 0.14),
                        Colors.white.withValues(alpha: 0.06),
                      ],
              ),
              border: Border.all(
                color: active
                    ? p.accent.withValues(alpha: 0.6)
                    : (p.isLight
                        ? Colors.black.withValues(alpha: 0.10)
                        : Colors.white.withValues(alpha: 0.18)),
                width: 0.8,
              ),
            ),
            child: Icon(
              icon,
              size: 22,
              color: active ? p.accent : p.textPrimary,
            ),
          ),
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
          child: AnimatedScale(
            scale: _hovered ? 1.06 : 1.0,
            duration: kMicroDuration,
            curve: kMicroCurve,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  widget.active ? widget.activeIcon : widget.icon,
                  size: 22,
                  color: highlighted ? p.accent : p.textSecondary,
                ),
                const SizedBox(height: 3),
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
    );
  }
}
