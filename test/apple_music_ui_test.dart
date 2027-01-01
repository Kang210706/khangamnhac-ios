import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/theme/app_theme.dart';
import 'package:khangamnhac_mobile/widgets/crossfade_dialog.dart';
import 'package:khangamnhac_mobile/widgets/glass_components.dart';
import 'package:khangamnhac_mobile/widgets/sleep_timer_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubAudioHandler implements KhangAudioHandler {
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
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('AppTheme uses Apple Music Obsidian #FA2D48 palette with zero cyan', () {
    final dark = AppTheme.buildTheme(false).extension<KhangPalette>()!;
    final light = AppTheme.buildTheme(true).extension<KhangPalette>()!;

    expect(dark.canvas, const Color(0xFF000000));
    expect(dark.panel, const Color(0xFF1C1C1E));
    expect(dark.accent, const Color(0xFFFA2D48));
    expect(light.canvas, const Color(0xFFFFFFFF));
    expect(light.panel, const Color(0xFFF2F2F7));
    expect(light.accent, const Color(0xFFFA2D48));
  });

  testWidgets('AppleGroupedSection and AppleSettingsTile render monochrome cleanly',
      (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(false),
        home: Scaffold(
          body: AppleGroupedSection(
            header: 'Playback',
            children: [
              AppleSettingsTile(
                icon: CupertinoIcons.waveform,
                title: 'Audio & Effects',
                valueText: 'Flat',
                showChevron: true,
                onTap: () => tapped = true,
              ),
              const AppleSettingsTile(
                icon: CupertinoIcons.moon,
                title: 'Sleep Timer',
                valueText: 'Off',
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('PLAYBACK'), findsOneWidget);
    expect(find.text('Audio & Effects'), findsOneWidget);
    expect(find.text('Flat'), findsOneWidget);
    expect(find.text('Sleep Timer'), findsOneWidget);

    await tester.tap(find.text('Audio & Effects'));
    await tester.pumpAndSettle();
    expect(tapped, isTrue);
  });

  testWidgets('Crossfade and Sleep Timer dialogs render centered in screen',
      (tester) async {
    final appState = AppState(audioHandler: _StubAudioHandler());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appStateProvider.overrideWith((ref) => appState)],
        child: MaterialApp(
          theme: AppTheme.buildTheme(false),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    onPressed: () => showCrossfadeDialog(ctx),
                    child: const Text('Open Crossfade'),
                  ),
                  TextButton(
                    onPressed: () => showSleepTimerSheet(ctx),
                    child: const Text('Open Sleep'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    final screenCenterY = tester.getCenter(find.byType(Scaffold)).dy;

    await tester.tap(find.text('Open Crossfade'));
    await tester.pumpAndSettle();
    final crossfadeY = tester.getCenter(find.text('Crossfade')).dy;
    expect((crossfadeY - screenCenterY).abs(), lessThan(220));
    expect(find.byKey(const Key('crossfade_slider')), findsOneWidget);

    await tester.tap(find.text('Xong'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Sleep'));
    await tester.pumpAndSettle();
    final sleepCenterY =
        tester.getCenter(find.text('Hẹn giờ tắt nhạc')).dy;
    expect((sleepCenterY - screenCenterY).abs(), lessThan(240));
  });
}
