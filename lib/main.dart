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
import 'screens/jam_room_screen.dart';
import 'screens/library_screen.dart';
import 'screens/search_screen.dart';
import 'screens/settings_screen.dart';
import 'services/app_update_service.dart';
import 'services/audio_handler.dart';
import 'services/hive_cache_service.dart';
import 'services/khang_jam_service.dart';
import 'services/remote_config_service.dart';
import 'services/rust_core_bridge.dart';
import 'services/supabase_sync_service.dart';
import 'theme/app_theme.dart';
import 'utils/app_strings.dart';
import 'widgets/khang_logo.dart';
import 'widgets/mini_player.dart';
import 'widgets/track_widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSize = 80;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 64 << 20;

  await HiveCacheService.init();
  RemoteConfigService.loadCachedSync();
  unawaited(RustCoreBridge.instance.ensureStarted());

  final KhangAudioHandler audioHandler = Platform.isWindows
      ? KhangAudioHandler()
      : await AudioService.init(
          builder: () => KhangAudioHandler(),
          config: const AudioServiceConfig(
            androidNotificationChannelId: 'com.khangmusic.audio',
            androidNotificationChannelName: 'Khang Music',
            androidNotificationOngoing: false,
            androidStopForegroundOnPause: false,
            artDownscaleWidth: 600,
            artDownscaleHeight: 600,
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
    final lowEndMode = ref.watch(
      appStateProvider.select((s) => s.lowEndMode),
    );
    ref.watch(
      appStateProvider.select((s) => s.languageCode),
    );

    SystemChrome.setSystemUIOverlayStyle(
      isLight ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
    );

    return KhangPerformanceScope(
      lowEndMode: lowEndMode,
      child: MaterialApp(
        title: 'Khang Music',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.buildTheme(isLight),
        home: const MainShell(),
      ),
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
  // Tab order: 0 = Home, 1 = Library, 2 = Jam, 3 = Search, 4 = Settings
  final ValueNotifier<int> _tabIndexNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _librarySegmentNotifier = ValueNotifier<int>(0);
  bool _showIntro = true;
  bool _lastLifecycleBg = false;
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
      LibraryScreen(segmentNotifier: _librarySegmentNotifier),
      const JamRoomScreen(embedded: true),
      const SearchScreen(),
      const SettingsScreen(),
    ];
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      if (_lastLifecycleBg) return;
      _lastLifecycleBg = true;
      ref.read(appStateProvider).onAppLifecyclePaused();
    } else if (state == AppLifecycleState.resumed) {
      _lastLifecycleBg = false;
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
    super.dispose();
  }

  void _selectTab(int index) {
    HapticFeedback.selectionClick();
    if (_tabIndexNotifier.value != index) {
      _tabIndexNotifier.value = index;
    }
  }

  void _openStatsTab() {
    _librarySegmentNotifier.value = 1;
    _selectTab(1);
  }

  void _openSettingsTab() {
    _selectTab(4);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Scaffold(
      backgroundColor: p.canvas,
      body: Stack(
        children: [
          ValueListenableBuilder<int>(
            valueListenable: _tabIndexNotifier,
            builder: (_, tabIndex, __) => IndexedStack(
              index: tabIndex,
              children: List<Widget>.generate(
                _pages.length,
                (i) => TickerMode(
                  enabled: tabIndex == i,
                  child: RepaintBoundary(child: _pages[i]),
                ),
              ),
            ),
          ),
          const _OfflineModeBanner(),
          const _StatusNoticeOverlay(),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _AppleBottomDock(
              tabIndexNotifier: _tabIndexNotifier,
              onSelectTab: _selectTab,
            ),
          ),
          if (_showIntro)
            _AppleMinimalIntroOverlay(
              onFinished: () {
                if (mounted) setState(() => _showIntro = false);
              },
            ),
        ],
      ),
    );
  }
}

/// Pure-GPU ~500ms Apple Music minimal intro (scale 0.92 -> 1.0 + fade out).
class _AppleMinimalIntroOverlay extends StatefulWidget {
  final VoidCallback onFinished;

  const _AppleMinimalIntroOverlay({required this.onFinished});

  @override
  State<_AppleMinimalIntroOverlay> createState() =>
      _AppleMinimalIntroOverlayState();
}

class _AppleMinimalIntroOverlayState extends State<_AppleMinimalIntroOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _scaleCtrl;
  late final AnimationController _fadeCtrl;
  late final Animation<double> _scaleAnim;
  late final Animation<double> _fadeAnim;
  Timer? _holdTimer;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _scaleCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _fadeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _scaleAnim = Tween<double>(begin: 0.92, end: 1.0).animate(
      CurvedAnimation(parent: _scaleCtrl, curve: Curves.easeOutCubic),
    );
    _fadeAnim = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(parent: _fadeCtrl, curve: Curves.easeOut),
    );
    _fadeCtrl.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        widget.onFinished();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnimations) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onFinished();
      });
      return;
    }
    _scaleCtrl.forward().whenComplete(() {
      if (!mounted) return;
      _holdTimer = Timer(const Duration(milliseconds: 100), () {
        if (mounted) _fadeCtrl.forward();
      });
    });
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _scaleCtrl.dispose();
    _fadeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Positioned.fill(
      child: IgnorePointer(
        child: FadeTransition(
          opacity: _fadeAnim,
          child: ColoredBox(
            color: p.canvas,
            child: Center(
              child: ScaleTransition(
                scale: _scaleAnim,
                child: KhangLogo(
                  size: 72,
                  showBorder: p.isLight,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OfflineModeBanner extends ConsumerWidget {
  const _OfflineModeBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOffline = ref.watch(appStateProvider.select((s) => s.isOffline));
    if (!isOffline) return const SizedBox.shrink();
    final p = context.palette;
    return Positioned(
      top: MediaQuery.of(context).padding.top + 8,
      left: 16,
      right: 16,
      child: Center(
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
          decoration: BoxDecoration(
            color: p.isLight
                ? const Color(0xF5FFFFFF)
                : const Color(0xF51C1C1E),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: p.border, width: 0.6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.wifi_slash,
                size: 15,
                color: p.accent,
              ),
              const SizedBox(width: 8),
              Text(
                tr('Đang ngoại tuyến', 'Offline mode'),
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(width: 10),
              GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  openOfflineDownloadsScreen(context);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: p.accent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    tr('Nhạc đã tải', 'Downloads'),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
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
                  : const Color(0xF21C1C1E),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: p.border, width: 0.6),
            ),
            child: Text(
              notice,
              maxLines: 2,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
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

class _AppleBottomDock extends ConsumerWidget {
  final ValueNotifier<int> tabIndexNotifier;
  final ValueChanged<int> onSelectTab;

  const _AppleBottomDock({
    required this.tabIndexNotifier,
    required this.onSelectTab,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final isLowEnd = KhangPerformanceScope.of(context);
    ref.watch(appStateProvider.select((s) => s.languageCode));
    final hasTrack = ref.watch(
      currentTrackProvider.select((t) => t != null),
    );
    final jamConnected = ref.watch(
      jamProvider.select((j) => j.isConnected),
    );
    final jamMemberCount = ref.watch(
      jamProvider.select((j) => j.memberCount),
    );

    final tabBarColor = p.isLight
        ? const Color(0xF0F9F9FB)
        : (isLowEnd ? const Color(0xFF141416) : const Color(0xE6141416));

    final tabBar = ValueListenableBuilder<int>(
      valueListenable: tabIndexNotifier,
      builder: (_, currentIndex, __) => DecoratedBox(
        decoration: BoxDecoration(
          color: tabBarColor,
          border: Border(
            top: BorderSide(color: p.border, width: 0.5),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 54,
            child: Row(
              children: [
                _AppleTabItem(
                  active: currentIndex == 0,
                  icon: CupertinoIcons.house,
                  activeIcon: CupertinoIcons.house_fill,
                  label: tr('Trang chủ', 'Home'),
                  onTap: () => onSelectTab(0),
                ),
                _AppleTabItem(
                  active: currentIndex == 1,
                  icon: CupertinoIcons.music_albums,
                  activeIcon: CupertinoIcons.music_albums_fill,
                  label: tr('Thư viện', 'Library'),
                  onTap: () => onSelectTab(1),
                ),
                _AppleTabItem(
                  key: const Key('dock_jam_tab'),
                  active: currentIndex == 2,
                  icon: CupertinoIcons.person_2,
                  activeIcon: CupertinoIcons.person_2_fill,
                  activeColorOverride: jamConnected ? const Color(0xFF34C759) : null,
                  showLiveBadge: jamConnected,
                  liveBadgeCount: jamMemberCount,
                  label: tr('Phòng Jam', 'Jam'),
                  onTap: () => onSelectTab(2),
                ),
                _AppleTabItem(
                  active: currentIndex == 3,
                  icon: CupertinoIcons.search,
                  activeIcon: CupertinoIcons.search,
                  label: tr('Tìm kiếm', 'Search'),
                  onTap: () => onSelectTab(3),
                ),
                _AppleTabItem(
                  active: currentIndex == 4,
                  icon: CupertinoIcons.gear,
                  activeIcon: CupertinoIcons.gear_solid,
                  label: tr('Cài đặt', 'Settings'),
                  onTap: () => onSelectTab(4),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSize(
          duration: Duration(milliseconds: isLowEnd ? 120 : 240),
          curve: Curves.easeOutCubic,
          alignment: Alignment.bottomCenter,
          child: AnimatedSwitcher(
            duration: Duration(milliseconds: isLowEnd ? 120 : 240),
            transitionBuilder: (child, anim) => SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.28),
                end: Offset.zero,
              ).animate(
                CurvedAnimation(
                  parent: anim,
                  curve: Curves.easeOutCubic,
                ),
              ),
              child: FadeTransition(opacity: anim, child: child),
            ),
            child: hasTrack
                ? const Padding(
                    key: ValueKey('mini_player_dock'),
                    padding: EdgeInsets.fromLTRB(10, 0, 10, 8),
                    child: MiniPlayer(embedded: true),
                  )
                : const SizedBox.shrink(key: ValueKey('mini_player_empty')),
          ),
        ),
        ClipRect(
          child: isLowEnd
              ? tabBar
              : BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: tabBar,
                ),
        ),
      ],
    );
  }
}

class _AppleTabItem extends StatefulWidget {
  final bool active;
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final VoidCallback onTap;
  final Color? activeColorOverride;
  final bool showLiveBadge;
  final int liveBadgeCount;

  const _AppleTabItem({
    super.key,
    required this.active,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.onTap,
    this.activeColorOverride,
    this.showLiveBadge = false,
    this.liveBadgeCount = 0,
  });

  @override
  State<_AppleTabItem> createState() => _AppleTabItemState();
}

class _AppleTabItemState extends State<_AppleTabItem> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final activeColor = widget.activeColorOverride ?? p.accent;
    final color = widget.active
        ? activeColor
        : (widget.showLiveBadge ? const Color(0xFF34C759) : p.textSecondary);

    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: _pressed ? 0.88 : 1.0,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(
                    widget.active ? widget.activeIcon : widget.icon,
                    size: 21,
                    color: color,
                  ),
                  if (widget.showLiveBadge)
                    Positioned(
                      right: -8,
                      top: -4,
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: widget.liveBadgeCount > 0 ? 4 : 3.5,
                          vertical: 1,
                        ),
                        constraints: const BoxConstraints(minWidth: 14, minHeight: 14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF34C759),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: p.isLight ? Colors.white : const Color(0xFF141416),
                            width: 1.2,
                          ),
                        ),
                        child: Center(
                          child: Text(
                            widget.liveBadgeCount > 0 ? '${widget.liveBadgeCount}' : '•',
                            style: const TextStyle(
                              fontSize: 8.5,
                              height: 1.0,
                              fontWeight: FontWeight.w800,
                              color: Colors.black,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: -0.15,
                  fontWeight: (widget.active || widget.showLiveBadge)
                      ? FontWeight.w600
                      : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
