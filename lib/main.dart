import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:provider/provider.dart';
import 'providers/app_state.dart';
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'screens/search_screen.dart';
import 'screens/settings_screen.dart';
import 'services/audio_handler.dart';
import 'services/supabase_sync_service.dart';
import 'theme/app_theme.dart';
import 'widgets/mini_player.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    await dotenv.load(fileName: '.env');
  } catch (_) {}

  await SupabaseSyncService.initialize();

  final audioHandler = await AudioService.init(
    builder: () => KhangAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.khangmusic.audio',
      androidNotificationChannelName: 'Khang Music',
      androidNotificationOngoing: true,
    ),
  );

  final appState = AppState(audioHandler: audioHandler);
  await appState.init();

  runApp(
    ChangeNotifierProvider<AppState>.value(
      value: appState,
      child: const KhangMusicApp(),
    ),
  );
}

class KhangMusicApp extends StatelessWidget {
  const KhangMusicApp({super.key});

  @override
  Widget build(BuildContext context) {
    final isLight = context.select<AppState, bool>((s) => s.isLightTheme);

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

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _currentIndex = 0;

  static const List<Widget> _pages = [
    HomeScreen(),
    SearchScreen(),
    LibraryScreen(),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final notice = context.select<AppState, String?>((s) => s.statusNotice);

    return Scaffold(
      backgroundColor: p.canvas,
      body: Stack(
        children: [
          IndexedStack(
            index: _currentIndex,
            children: _pages,
          ),
          if (notice != null)
            Positioned(
              top: MediaQuery.of(context).padding.top + 10,
              left: 20,
              right: 20,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: p.panel.withValues(alpha: 0.96),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: p.accent.withValues(alpha: 0.4)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.35),
                          blurRadius: 16,
                        ),
                      ],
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const MiniPlayer(),
                Container(
                  decoration: BoxDecoration(
                    color: p.panel.withValues(alpha: 0.96),
                    border: Border(top: BorderSide(color: p.border)),
                  ),
                  child: SafeArea(
                    top: false,
                    child: SizedBox(
                      height: 60,
                      child: Row(
                        children: [
                          _navItem(
                            index: 0,
                            icon: CupertinoIcons.house,
                            activeIcon: CupertinoIcons.house_fill,
                            label: 'Trang chủ',
                          ),
                          _navItem(
                            index: 1,
                            icon: CupertinoIcons.search,
                            activeIcon: CupertinoIcons.search,
                            label: 'Tìm kiếm',
                          ),
                          _navItem(
                            index: 2,
                            icon: CupertinoIcons.music_albums,
                            activeIcon: CupertinoIcons.music_albums_fill,
                            label: 'Thư viện',
                          ),
                          _navItem(
                            index: 3,
                            icon: CupertinoIcons.settings,
                            activeIcon: CupertinoIcons.settings_solid,
                            label: 'Cài đặt',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _navItem({
    required int index,
    required IconData icon,
    required IconData activeIcon,
    required String label,
  }) {
    final p = context.palette;
    final active = _currentIndex == index;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _currentIndex = index),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              active ? activeIcon : icon,
              size: 22,
              color: active ? p.accent : p.textSecondary,
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? p.accent : p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
