import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/screens/now_playing_screen.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/theme/app_theme.dart';
import 'package:khangamnhac_mobile/widgets/playlist_import_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAudioHandler implements KhangAudioHandler {
  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();

  @override
  Stream<bool> get bufferingStream => const Stream<bool>.empty();

  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  Stream<Duration> get durationStream => const Stream<Duration>.empty();

  @override
  bool get isPlaying => false;

  @override
  Duration get currentDuration => Duration.zero;

  @override
  Future<void> setNormalizedVolume(bool enabled) async {}

  @override
  Future<void> setNativeLoopMode(RepeatMode mode) async {}

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void _expectNoEightByEightCircleDots(WidgetTester tester, Finder scope) {
  final containers = tester.widgetList<Container>(
    find.descendant(of: scope, matching: find.byType(Container)),
  );
  for (final container in containers) {
    final deco = container.decoration;
    final constraints = container.constraints;
    if (deco is BoxDecoration && deco.shape == BoxShape.circle) {
      final isEightByEight = constraints != null &&
          constraints.minWidth == 8 &&
          constraints.maxWidth == 8 &&
          constraints.minHeight == 8 &&
          constraints.maxHeight == 8;
      expect(
        isEightByEight,
        isFalse,
        reason: 'Found legacy 8x8 colored circle dot: $container',
      );
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'PlaylistImportSheet renders Spotify, YouTube, and SoundCloud vector brand icons without 8x8 colored circle dots',
      (tester) async {
    final state = AppState(audioHandler: _FakeAudioHandler());
    addTearDown(state.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(false),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              key: const Key('open_import_btn'),
              onPressed: () => showPlaylistImportSheet(context, state),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('open_import_btn')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    final spotifyFinder = find.byKey(const Key('platform_icon_spotify'));
    final youtubeFinder = find.byKey(const Key('platform_icon_youtube'));
    final soundcloudFinder = find.byKey(const Key('platform_icon_soundcloud'));

    expect(spotifyFinder, findsOneWidget);
    expect(youtubeFinder, findsOneWidget);
    expect(soundcloudFinder, findsOneWidget);

    for (final finder in [spotifyFinder, youtubeFinder, soundcloudFinder]) {
      final paint = tester.widget<CustomPaint>(finder);
      expect(paint.painter, isNotNull);
      final size = tester.getSize(finder);
      expect(size.width, 16);
      expect(size.height, 16);
    }

    _expectNoEightByEightCircleDots(tester, find.byType(BottomSheet));

    // Verify tapping each platform chip switches the input hint cleanly
    await tester.tap(find.text('YouTube / YT Music'));
    await tester.pumpAndSettle();
    expect(
      find.text('https://www.youtube.com/playlist?list=...'),
      findsOneWidget,
    );

    await tester.tap(find.text('SoundCloud'));
    await tester.pumpAndSettle();
    expect(
      find.text('https://soundcloud.com/.../sets/...'),
      findsOneWidget,
    );

    await tester.tap(find.text('Spotify'));
    await tester.pumpAndSettle();
    expect(
      find.text('https://open.spotify.com/playlist/...'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'InlineLyricsCardHeader renders lyrics_section_icon without 8x8 blue dot and with zero overflow at 360dp width (textScaler 1.0 & 1.1)',
      (tester) async {
    for (final scale in [1.0, 1.1]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(false),
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(360, 800),
              textScaler: TextScaler.linear(scale),
            ),
            child: Scaffold(
              body: SizedBox(
                width: 360,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
                    child: InlineLyricsCardHeader(
                      accentColor: const Color(0xFF0A84FF),
                      isSynced: true,
                      onOpenLyricsCard: () {},
                      onExpand: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final iconFinder = find.byKey(const Key('lyrics_section_icon'));
      expect(iconFinder, findsOneWidget);
      final icon = tester.widget<Icon>(iconFinder);
      expect(icon.icon, Icons.lyrics_rounded);
      expect(icon.size, 16);
      expect(icon.color, const Color(0xFF0A84FF));

      expect(find.text('LỜI BÀI HÁT'), findsOneWidget);
      expect(find.text('ĐỒNG BỘ'), findsOneWidget);
      expect(find.text('Thẻ lyrics'), findsOneWidget);
      expect(find.text('Mở rộng'), findsOneWidget);

      _expectNoEightByEightCircleDots(
        tester,
        find.byType(InlineLyricsCardHeader),
      );
    }
  });
}
