import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/screens/now_playing_screen.dart';
import 'package:khangamnhac_mobile/theme/app_theme.dart';
import 'package:khangamnhac_mobile/utils/app_strings.dart';
import 'package:khangamnhac_mobile/widgets/lyrics_card_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  late Directory tempDir;

  setUp(() async {
    AppStrings.lang = 'vi';
    tempDir = await Directory.systemTemp.createTemp('khang_lyrics_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      return tempDir.path;
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(LyricsCardSheet.photoChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(LyricsCardSheet.shareChannel, null);
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  test('extractLyricCardLines handles synced and plain lyrics cleanly', () {
    const synced = LyricsResult(
      synced: [
        LyricLine(
          timestamp: Duration(seconds: 1),
          endTimestamp: Duration(seconds: 4),
          text: '  Dòng một  ',
        ),
        LyricLine(
          timestamp: Duration(seconds: 4),
          endTimestamp: Duration(seconds: 8),
          text: '   ',
        ),
        LyricLine(
          timestamp: Duration(seconds: 8),
          endTimestamp: Duration(seconds: 12),
          text: 'Dòng hai',
        ),
      ],
    );
    expect(extractLyricCardLines(synced), ['Dòng một', 'Dòng hai']);

    const plain = LyricsResult(plain: 'Câu đầu tiên\n\nCâu thứ hai\r\nCâu ba');
    expect(
      extractLyricCardLines(plain),
      ['Câu đầu tiên', 'Câu thứ hai', 'Câu ba'],
    );
  });

  testWidgets(
      'LyricsCardSheet preselects lines, enforces 1..6 limit, switches themes, and invokes save/share channels without overflow on 1080x2400',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Uint8List? savedPng;
    Map<dynamic, dynamic>? sharedArgs;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(LyricsCardSheet.photoChannel, (call) async {
      if (call.method == 'saveImageBytes') {
        savedPng = call.arguments as Uint8List?;
        return true;
      }
      return null;
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(LyricsCardSheet.shareChannel, (call) async {
      if (call.method == 'shareImage') {
        sharedArgs = call.arguments as Map<dynamic, dynamic>?;
        return true;
      }
      return null;
    });

    final sampleLines = List<String>.generate(
      8,
      (i) => 'Lời bài hát số ${i + 1} với dấu tiếng Việt',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(false),
        home: Scaffold(
          body: LyricsCardSheet(
            lines: sampleLines,
            initialActiveIndex: 1,
            title: 'Chạy Ngay Đi',
            artist: 'Sơn Tùng M-TP',
            artworkUrl: '',
            accentColor: const Color(0xFF0A84FF),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Auto-preselects active line (idx 1) + next line (idx 2) -> 2/6
    expect(find.text('2/6'), findsOneWidget);
    expect(find.text('KHANG MUSIC'), findsOneWidget);
    expect(find.text('Chạy Ngay Đi'), findsOneWidget);

    // Select 4 more lines -> 6/6, then 7th toggle keeps count at 6/6
    for (final idx in [0, 3, 4, 5, 6]) {
      final finder = find.byKey(Key('lyrics_line_option_$idx'));
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    expect(find.text('6/6'), findsOneWidget);

    // Switch through all 4 theme presets cleanly
    for (final preset in LyricsCardThemePreset.values) {
      final themeFinder = find.byKey(Key('lyrics_theme_${preset.name}'));
      await tester.ensureVisible(themeFinder);
      await tester.tap(themeFinder);
      await tester.pumpAndSettle();
    }

    // Save PNG invokes khang_music/photo_saver with valid non-empty PNG bytes
    await tester.tap(find.byKey(const Key('lyrics_card_save_button')));
    await tester.pump();
    for (var i = 0; i < 30 && savedPng == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(savedPng, isNotNull);
    expect(savedPng!.length, greaterThan(100));
    expect(savedPng!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);

    ScaffoldMessenger.of(tester.element(find.byType(LyricsCardSheet)))
        .hideCurrentSnackBar();
    await tester.pumpAndSettle();

    // Share PNG writes temp file and invokes khang_music/share
    await tester.tap(find.byKey(const Key('lyrics_card_share_button')));
    await tester.pump();
    for (var i = 0; i < 30 && sharedArgs == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(sharedArgs, isNotNull);
    final sharedPath = sharedArgs!['path'] as String;
    expect(File(sharedPath).existsSync(), isTrue);
    expect(File(sharedPath).lengthSync(), greaterThan(100));
    expect(sharedArgs!['text'], contains('Chạy Ngay Đi'));

    // Flush flutter_cache_manager's 10s cleanup timer cleanly
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('LyricsCardSheet handles MissingPluginException on share gracefully',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(LyricsCardSheet.shareChannel, (call) {
      throw MissingPluginException('No share plugin');
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(false),
        home: const Scaffold(
          body: LyricsCardSheet(
            lines: ['Dòng 1', 'Dòng 2'],
            title: 'Test Track',
            artist: 'Artist',
            artworkUrl: '',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('lyrics_card_share_button')));
    await tester.pump();
    const expectedToast = 'Nền tảng này chưa hỗ trợ trình chia sẻ hệ thống.';
    for (var i = 0;
        i < 30 && find.text(expectedToast).evaluate().isEmpty;
        i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(find.text(expectedToast), findsOneWidget);

    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
      'InlineLyricsCardHeader renders all synced controls at 360dp width (textScaler 1.0 & 1.1) with zero overflow',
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
      expect(find.text('LỜI BÀI HÁT'), findsOneWidget);
      expect(find.text('ĐỒNG BỘ'), findsOneWidget);
      expect(find.text('Thẻ lyrics'), findsOneWidget);
      expect(find.text('Mở rộng'), findsOneWidget);
    }
  });

  testWidgets(
      'LyricsCardSheet artistic card renders at 360dp width (textScaler 1.0 & 1.1) across presets with zero overflow',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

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
              body: LyricsCardSheet(
                lines: const [
                  'Một dòng lời bài hát dài để kiểm tra bố cục trên màn hình 360dp',
                  'Dòng thứ hai mang âm hưởng studio',
                  'Dòng thứ ba tiếp nối giai điệu',
                  'Dòng thứ tư không bị tràn khung',
                ],
                initialActiveIndex: 0,
                title: 'Nơi Này Có Anh',
                artist: 'Sơn Tùng M-TP',
                artworkUrl: '',
                accentColor: const Color(0xFF38BDF8),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('KHANG MUSIC'), findsOneWidget);
      expect(find.text('“'), findsOneWidget);

      for (final preset in LyricsCardThemePreset.values) {
        final themeFinder = find.byKey(Key('lyrics_theme_${preset.name}'));
        await tester.ensureVisible(themeFinder);
        await tester.tap(themeFinder);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    }

    await tester.pump(const Duration(seconds: 11));
  });
}
