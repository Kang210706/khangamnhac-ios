import 'package:flutter/material.dart';

class KhangPalette extends ThemeExtension<KhangPalette> {
  final bool isLight;
  final Color canvas;
  final Color panel;
  final Color card;
  final Color cardHover;
  final Color border;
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
    required this.border,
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
    canvas: const Color(0xFF09090B),
    panel: const Color(0xFF121215),
    card: const Color(0xFF18181B),
    cardHover: const Color(0xFF222228),
    border: Colors.white.withValues(alpha: 0.08),
    textPrimary: const Color(0xFFF4F4F5),
    textSecondary: const Color(0xFFA1A1AA),
    accent: const Color(0xFF38BDF8),
    accentContrast: const Color(0xFF09090B),
    chipActiveBg: const Color(0xFFF4F4F5),
    chipActiveFg: const Color(0xFF09090B),
    chipInactiveBg: Colors.white.withValues(alpha: 0.08),
  );

  static final KhangPalette light = KhangPalette(
    isLight: true,
    canvas: const Color(0xFFEAECEF),
    panel: const Color(0xFFFFFFFF),
    card: const Color(0xFFF3F4F6),
    cardHover: const Color(0xFFE5E7EB),
    border: Colors.black.withValues(alpha: 0.08),
    textPrimary: const Color(0xFF111827),
    textSecondary: const Color(0xFF6B7280),
    accent: const Color(0xFF38BDF8),
    accentContrast: const Color(0xFF09090B),
    chipActiveBg: const Color(0xFF111827),
    chipActiveFg: const Color(0xFFFFFFFF),
    chipInactiveBg: Colors.black.withValues(alpha: 0.05),
  );

  @override
  KhangPalette copyWith({
    bool? isLight,
    Color? canvas,
    Color? panel,
    Color? card,
    Color? cardHover,
    Color? border,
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
      border: border ?? this.border,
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
      border: Color.lerp(border, other.border, t)!,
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
      scaffoldBackgroundColor: p.canvas,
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
      fontFamily: '.SF Pro Text',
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
