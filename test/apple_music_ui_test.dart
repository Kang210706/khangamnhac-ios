import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/theme/app_theme.dart';
import 'package:khangamnhac_mobile/widgets/glass_components.dart';

void main() {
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

  testWidgets('AppleGroupedSection and AppleSettingsTile render cleanly', (tester) async {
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
                icon: CupertinoIcons.moon_fill,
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
}
