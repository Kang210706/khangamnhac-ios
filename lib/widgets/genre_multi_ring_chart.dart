import 'dart:math';

import 'package:flutter/material.dart';

import '../models/music_models.dart';
import '../theme/app_theme.dart';

class GenreSlice {
  final String label;
  final double ratio;
  final int percent;
  final Color startColor;
  final Color endColor;

  const GenreSlice({
    required this.label,
    required this.ratio,
    required this.percent,
    required this.startColor,
    required this.endColor,
  });
}

class GenreMultiRingChart extends StatefulWidget {
  final List<PlayHistoryRecord> records;
  final List<Track> fallbackTracks;

  const GenreMultiRingChart({
    super.key,
    required this.records,
    this.fallbackTracks = const [],
  });

  @override
  State<GenreMultiRingChart> createState() => _GenreMultiRingChartState();
}

class _GenreMultiRingChartState extends State<GenreMultiRingChart>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    )..forward();
    _anim = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _classifyGenre(String title, String artist, int durationSec) {
    final hay = '$title $artist'.toLowerCase();
    if (durationSec >= 780 ||
        hay.contains('podcast') ||
        hay.contains('vietcetera') ||
        hay.contains('have a sip') ||
        hay.contains('tri kỷ') ||
        hay.contains('sunhuyn') ||
        hay.contains('hieu.tv') ||
        hay.contains('tun kể') ||
        hay.contains('spiderum')) {
      return 'Podcast';
    }
    const rapHints = [
      'mck',
      'hieuthuhai',
      'low g',
      'obito',
      'tlinh',
      'wxrdie',
      'rhyder',
      'binz',
      'đen',
      'den vau',
      'karik',
      'b ray',
      'rap',
      'hip-hop',
      'kendrick',
      'travis scott',
      'drake',
    ];
    if (rapHints.any((k) => hay.contains(k))) {
      return 'Rap / Hip-hop';
    }
    const balladIndieHints = [
      'vũ.',
      'ngọt',
      'cá hồi hoang',
      'chillies',
      'thắng',
      'phan mạnh quỳnh',
      'hà anh tuấn',
      'trung quân',
      'bùi anh tuấn',
      'vũ cát tường',
      'ballad',
      'indie',
      'acoustic',
      'buitruonglinh',
    ];
    if (balladIndieHints.any((k) => hay.contains(k))) {
      return 'Ballad / Indie';
    }
    final hasVnDiacritic = RegExp(
      r'[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ]',
      caseSensitive: false,
    ).hasMatch(hay);
    const vpopAscii = [
      'soobin',
      'wren evans',
      'mono',
      'amee',
      'grey d',
      'hngle',
      'erik',
      'duc phuc',
      'min',
      'son tung',
      'duong domic',
      'quang hung',
    ];
    if (hasVnDiacritic || vpopAscii.any((k) => hay.contains(k))) {
      return 'V-Pop';
    }
    return 'US-UK';
  }

  List<GenreSlice> _computeSlices() {
    final counts = <String, int>{
      'V-Pop': 0,
      'Rap / Hip-hop': 0,
      'Ballad / Indie': 0,
      'US-UK': 0,
      'Podcast': 0,
    };

    if (widget.records.isNotEmpty) {
      for (final r in widget.records) {
        final g = _classifyGenre(r.title, r.artist, r.durationListened);
        counts[g] = (counts[g] ?? 0) + max(1, r.durationListened ~/ 30);
      }
    } else if (widget.fallbackTracks.isNotEmpty) {
      for (final t in widget.fallbackTracks) {
        final g = _classifyGenre(t.title, t.artist, t.duration);
        counts[g] = (counts[g] ?? 0) + 1;
      }
    }

    final total = counts.values.fold<int>(0, (a, b) => a + b);
    const palette = <String, (Color, Color)>{
      'V-Pop': (Color(0xFF38BDF8), Color(0xFF0284C7)),
      'Rap / Hip-hop': (Color(0xFFFF375F), Color(0xFFFF6B8B)),
      'Ballad / Indie': (Color(0xFFAF52DE), Color(0xFFD946EF)),
      'US-UK': (Color(0xFF30D158), Color(0xFF34D399)),
      'Podcast': (Color(0xFFFF9F0A), Color(0xFFFBBF24)),
    };

    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    if (total == 0) {
      return [
        const GenreSlice(
          label: 'V-Pop',
          ratio: 0.45,
          percent: 45,
          startColor: Color(0xFF38BDF8),
          endColor: Color(0xFF0284C7),
        ),
        const GenreSlice(
          label: 'Rap / Hip-hop',
          ratio: 0.25,
          percent: 25,
          startColor: Color(0xFFFF375F),
          endColor: Color(0xFFFF6B8B),
        ),
        const GenreSlice(
          label: 'Ballad / Indie',
          ratio: 0.15,
          percent: 15,
          startColor: Color(0xFFAF52DE),
          endColor: Color(0xFFD946EF),
        ),
        const GenreSlice(
          label: 'US-UK',
          ratio: 0.10,
          percent: 10,
          startColor: Color(0xFF30D158),
          endColor: Color(0xFF34D399),
        ),
        const GenreSlice(
          label: 'Podcast',
          ratio: 0.05,
          percent: 5,
          startColor: Color(0xFFFF9F0A),
          endColor: Color(0xFFFBBF24),
        ),
      ];
    }

    return entries
        .where((e) => e.value > 0)
        .take(5)
        .map((e) {
          final ratio = (e.value / total).clamp(0.03, 1.0);
          final colors = palette[e.key] ??
              (const Color(0xFF38BDF8), const Color(0xFF0284C7));
          return GenreSlice(
            label: e.key,
            ratio: ratio,
            percent: (ratio * 100).round().clamp(1, 100),
            startColor: colors.$1,
            endColor: colors.$2,
          );
        })
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final slices = _computeSlices();
    final top = slices.first;

    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: p.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: p.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Phân tích thể loại nghe',
                  style: TextStyle(
                    fontFamily: AppleTypography.displayFont,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: p.textPrimary,
                  ),
                ),
                Text(
                  'Top: ${top.label}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: top.startColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Center(
              child: SizedBox(
                width: 212,
                height: 212,
                child: AnimatedBuilder(
                  animation: _anim,
                  builder: (_, __) => CustomPaint(
                    painter: _MultiRingPainter(
                      slices: slices,
                      progress: _anim.value,
                      trackBg: p.isLight
                          ? Colors.black.withValues(alpha: 0.06)
                          : Colors.white.withValues(alpha: 0.08),
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${top.percent}%',
                            style: TextStyle(
                              fontFamily: AppleTypography.displayFont,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: p.textPrimary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          Text(
                            top.label,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: p.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: slices.map((s) {
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: s.startColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            colors: [s.startColor, s.endColor],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        s.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${s.percent}%',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: s.startColor,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }
}

class _MultiRingPainter extends CustomPainter {
  final List<GenreSlice> slices;
  final double progress;
  final Color trackBg;

  const _MultiRingPainter({
    required this.slices,
    required this.progress,
    required this.trackBg,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = min(size.width, size.height) / 2 - 8;
    const strokeWidth = 10.5;
    const gap = 4.5;

    for (int i = 0; i < slices.length; i++) {
      final slice = slices[i];
      final radius = maxRadius - i * (strokeWidth + gap);
      if (radius <= 24) break;

      final rect = Rect.fromCircle(center: center, radius: radius);

      final bgPaint = Paint()
        ..color = trackBg
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth;
      canvas.drawCircle(center, radius, bgPaint);

      final sweep = (2 * pi * slice.ratio * progress).clamp(0.08, 2 * pi);
      final fgPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(
          startAngle: -pi / 2,
          endAngle: -pi / 2 + 2 * pi,
          colors: [slice.startColor, slice.endColor, slice.startColor],
        ).createShader(rect);

      canvas.drawArc(rect, -pi / 2, sweep, false, fgPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _MultiRingPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.slices != slices;
  }
}
