import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

class AppleTypography {
  static const String? displayFont = null;
  static const String? textFont = null;

  static TextStyle largeTitle(Color color) => TextStyle(
        fontFamily: displayFont,
        fontSize: 32,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.8,
        height: 1.1,
        color: color,
      );

  static TextStyle sectionTitle(Color color) => TextStyle(
        fontFamily: displayFont,
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.45,
        color: color,
      );

  static TextStyle nowPlayingTitle(Color color) => TextStyle(
        fontFamily: displayFont,
        fontSize: 23,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.45,
        color: color,
      );

  static TextStyle eyebrow(Color color) => TextStyle(
        fontFamily: textFont,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.0,
        color: color,
      );

  static TextStyle nowPlayingArtist() => TextStyle(
        fontFamily: textFont,
        fontSize: 17,
        fontWeight: FontWeight.w500,
        letterSpacing: -0.2,
        color: Colors.white.withValues(alpha: 0.68),
      );

  static TextStyle tabularTime(Color color) => TextStyle(
        fontFamily: textFont,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        letterSpacing: -0.1,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
}

class KhangPalette extends ThemeExtension<KhangPalette> {
  final bool isLight;
  final Color canvas;
  final Color panel;
  final Color card;
  final Color cardHover;
  final Color glassSurface;
  final Color border;
  final Color borderGlow;
  final Color textPrimary;
  final Color textSecondary;
  final Color accent;
  final Color accentContrast;
  final Color chipActiveBg;
  final Color chipActiveFg;
  final Color chipInactiveBg;

  const KhangPalette({
    required this.isLight,
    required this.canvas,
    required this.panel,
    required this.card,
    required this.cardHover,
    required this.glassSurface,
    required this.border,
    required this.borderGlow,
    required this.textPrimary,
    required this.textSecondary,
    required this.accent,
    required this.accentContrast,
    required this.chipActiveBg,
    required this.chipActiveFg,
    required this.chipInactiveBg,
  });

  /// Apple Music Obsidian (OLED True Black + #FA2D48).
  static final KhangPalette dark = KhangPalette(
    isLight: false,
    canvas: const Color(0xFF000000),
    panel: const Color(0xFF1C1C1E),
    card: const Color(0xFF1C1C1E),
    cardHover: const Color(0xFF2C2C2E),
    glassSurface: const Color(0xEB1C1C1E),
    border: Colors.white.withValues(alpha: 0.09),
    borderGlow: const Color(0xFFFA2D48).withValues(alpha: 0.38),
    textPrimary: const Color(0xFFFFFFFF),
    textSecondary: const Color(0xFF8E8E93),
    accent: const Color(0xFFFA2D48),
    accentContrast: const Color(0xFFFFFFFF),
    chipActiveBg: const Color(0xFFFA2D48),
    chipActiveFg: const Color(0xFFFFFFFF),
    chipInactiveBg: const Color(0xFF1C1C1E),
  );

  /// Apple Music Light (Clean White + #F2F2F7 + #FA2D48).
  static final KhangPalette light = KhangPalette(
    isLight: true,
    canvas: const Color(0xFFFFFFFF),
    panel: const Color(0xFFF2F2F7),
    card: const Color(0xFFF2F2F7),
    cardHover: const Color(0xFFE5E5EA),
    glassSurface: const Color(0xF0F9F9FB),
    border: Colors.black.withValues(alpha: 0.08),
    borderGlow: const Color(0xFFFA2D48).withValues(alpha: 0.38),
    textPrimary: const Color(0xFF000000),
    textSecondary: const Color(0xFF6C6C70),
    accent: const Color(0xFFFA2D48),
    accentContrast: const Color(0xFFFFFFFF),
    chipActiveBg: const Color(0xFFFA2D48),
    chipActiveFg: const Color(0xFFFFFFFF),
    chipInactiveBg: const Color(0xFFF2F2F7),
  );

  List<BoxShadow> get softCardShadows => isLight
      ? [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ]
      : [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ];

  List<BoxShadow> get hoverCardShadows => softCardShadows;

  List<BoxShadow> get accentGlowShadows => [
        BoxShadow(
          color: accent.withValues(alpha: isLight ? 0.22 : 0.28),
          blurRadius: 10,
          offset: const Offset(0, 3),
        ),
      ];

  LinearGradient get cardGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isLight
            ? const [Color(0xFFF2F2F7), Color(0xFFF2F2F7)]
            : const [Color(0xFF1C1C1E), Color(0xFF1C1C1E)],
      );

  LinearGradient get hoverCardGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isLight
            ? const [Color(0xFFE5E5EA), Color(0xFFE5E5EA)]
            : const [Color(0xFF2C2C2E), Color(0xFF2C2C2E)],
      );

  @override
  KhangPalette copyWith({
    bool? isLight,
    Color? canvas,
    Color? panel,
    Color? card,
    Color? cardHover,
    Color? glassSurface,
    Color? border,
    Color? borderGlow,
    Color? textPrimary,
    Color? textSecondary,
    Color? accent,
    Color? accentContrast,
    Color? chipActiveBg,
    Color? chipActiveFg,
    Color? chipInactiveBg,
  }) {
    return KhangPalette(
      isLight: isLight ?? this.isLight,
      canvas: canvas ?? this.canvas,
      panel: panel ?? this.panel,
      card: card ?? this.card,
      cardHover: cardHover ?? this.cardHover,
      glassSurface: glassSurface ?? this.glassSurface,
      border: border ?? this.border,
      borderGlow: borderGlow ?? this.borderGlow,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      accent: accent ?? this.accent,
      accentContrast: accentContrast ?? this.accentContrast,
      chipActiveBg: chipActiveBg ?? this.chipActiveBg,
      chipActiveFg: chipActiveFg ?? this.chipActiveFg,
      chipInactiveBg: chipInactiveBg ?? this.chipInactiveBg,
    );
  }

  @override
  KhangPalette lerp(ThemeExtension<KhangPalette>? other, double t) {
    if (other is! KhangPalette) return this;
    return KhangPalette(
      isLight: t < 0.5 ? isLight : other.isLight,
      canvas: Color.lerp(canvas, other.canvas, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      card: Color.lerp(card, other.card, t)!,
      cardHover: Color.lerp(cardHover, other.cardHover, t)!,
      glassSurface: Color.lerp(glassSurface, other.glassSurface, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderGlow: Color.lerp(borderGlow, other.borderGlow, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentContrast: Color.lerp(accentContrast, other.accentContrast, t)!,
      chipActiveBg: Color.lerp(chipActiveBg, other.chipActiveBg, t)!,
      chipActiveFg: Color.lerp(chipActiveFg, other.chipActiveFg, t)!,
      chipInactiveBg: Color.lerp(chipInactiveBg, other.chipInactiveBg, t)!,
    );
  }
}

extension KhangThemeContext on BuildContext {
  KhangPalette get palette =>
      Theme.of(this).extension<KhangPalette>() ?? KhangPalette.dark;
}

class AppTheme {
  static ThemeData buildTheme(bool isLight) {
    final p = isLight ? KhangPalette.light : KhangPalette.dark;
    final brightness = isLight ? Brightness.light : Brightness.dark;

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: AppleTypography.textFont,
      scaffoldBackgroundColor: p.canvas,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        },
      ),
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: brightness,
        primaryColor: p.accent,
        scaffoldBackgroundColor: p.canvas,
        barBackgroundColor: p.glassSurface,
        textTheme: CupertinoTextThemeData(
          textStyle: TextStyle(
            fontFamily: AppleTypography.textFont,
            color: p.textPrimary,
          ),
        ),
      ),
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: p.accent,
        onPrimary: p.accentContrast,
        secondary: p.accent,
        onSecondary: p.accentContrast,
        error: const Color(0xFFFF453A),
        onError: Colors.white,
        surface: p.panel,
        onSurface: p.textPrimary,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: p.canvas,
        foregroundColor: p.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      dividerColor: p.border,
      extensions: [p],
    );
  }
}
