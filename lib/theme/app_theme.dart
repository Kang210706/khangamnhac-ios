import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

class AppleTypography {
  static const String displayFont = '.SF Pro Display';
  static const String textFont = '.SF Pro Text';

  static TextStyle largeTitle(Color color) => TextStyle(
        fontFamily: displayFont,
        fontSize: 32,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        height: 1.12,
        color: color,
      );

  static TextStyle sectionTitle(Color color) => TextStyle(
        fontFamily: displayFont,
        fontSize: 21,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        color: color,
      );

  static TextStyle nowPlayingTitle(Color color) => TextStyle(
        fontFamily: displayFont,
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        color: color,
      );

  static TextStyle nowPlayingArtist() => TextStyle(
        fontFamily: textFont,
        fontSize: 17,
        fontWeight: FontWeight.w500,
        letterSpacing: -0.2,
        color: Colors.white.withValues(alpha: 0.65),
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

  static final KhangPalette dark = KhangPalette(
    isLight: false,
    canvas: const Color(0xFF0A0A0C),
    panel: const Color(0xFF141416),
    card: const Color(0xFF1A1A1E),
    cardHover: const Color(0xFF232329),
    glassSurface: const Color(0xFF141416).withValues(alpha: 0.80),
    border: Colors.white.withValues(alpha: 0.09),
    borderGlow: const Color(0xFF38BDF8).withValues(alpha: 0.45),
    textPrimary: const Color(0xFFF5F5F7),
    textSecondary: const Color(0xFFA1A1AA),
    accent: const Color(0xFF38BDF8),
    accentContrast: const Color(0xFF0A0A0C),
    chipActiveBg: const Color(0xFFF5F5F7),
    chipActiveFg: const Color(0xFF0A0A0C),
    chipInactiveBg: Colors.white.withValues(alpha: 0.08),
  );

  static final KhangPalette light = KhangPalette(
    isLight: true,
    canvas: const Color(0xFFF2F2F7),
    panel: const Color(0xFFFFFFFF),
    card: const Color(0xFFF6F6F9),
    cardHover: const Color(0xFFEAEAF0),
    glassSurface: const Color(0xFFFFFFFF).withValues(alpha: 0.84),
    border: Colors.black.withValues(alpha: 0.08),
    borderGlow: const Color(0xFF38BDF8).withValues(alpha: 0.65),
    textPrimary: const Color(0xFF111827),
    textSecondary: const Color(0xFF6B7280),
    accent: const Color(0xFF38BDF8),
    accentContrast: const Color(0xFF0A0A0C),
    chipActiveBg: const Color(0xFF111827),
    chipActiveFg: const Color(0xFFFFFFFF),
    chipInactiveBg: Colors.black.withValues(alpha: 0.06),
  );

  List<BoxShadow> get softCardShadows => isLight
      ? [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ]
      : [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.36),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ];

  List<BoxShadow> get hoverCardShadows => [
        ...softCardShadows,
        BoxShadow(
          color: accent.withValues(alpha: isLight ? 0.14 : 0.18),
          blurRadius: 18,
          spreadRadius: -2,
          offset: const Offset(0, 6),
        ),
      ];

  List<BoxShadow> get accentGlowShadows => [
        BoxShadow(
          color: accent.withValues(alpha: 0.36),
          blurRadius: 16,
          spreadRadius: -1,
          offset: const Offset(0, 4),
        ),
      ];

  LinearGradient get cardGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isLight
            ? [const Color(0xFFFFFFFF), const Color(0xFFF8F9FB)]
            : [const Color(0xFF16161A), const Color(0xFF121215)],
      );

  LinearGradient get hoverCardGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isLight
            ? [const Color(0xFFFFFFFF), const Color(0xFFF0F9FF)]
            : [const Color(0xFF1D1F26), const Color(0xFF14171F)],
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
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: brightness,
        primaryColor: p.accent,
        scaffoldBackgroundColor: p.canvas,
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
        error: const Color(0xFFEF4444),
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
