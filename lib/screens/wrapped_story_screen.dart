import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/khang_logo.dart';
import '../widgets/track_widgets.dart';

Future<void> openWrappedStoryScreen(BuildContext context) {
  HapticFeedback.lightImpact();
  return Navigator.of(context).push(
    PageRouteBuilder<void>(
      pageBuilder: (_, __, ___) => const WrappedStoryScreen(),
      transitionsBuilder: (_, anim, __, child) {
        return FadeTransition(opacity: anim, child: child);
      },
      transitionDuration: const Duration(milliseconds: 260),
    ),
  );
}

class _SlideThemeSpec {
  final Color baseBg;
  final Color accent;
  final Color secondary;
  final Color stickerBg;
  final Color stickerText;
  final Color glowTopRight;
  final Color glowBottomLeft;

  const _SlideThemeSpec({
    required this.baseBg,
    required this.accent,
    required this.secondary,
    required this.stickerBg,
    required this.stickerText,
    required this.glowTopRight,
    required this.glowBottomLeft,
  });
}

const List<_SlideThemeSpec> _kSlideThemes = [
  _SlideThemeSpec(
    baseBg: Color(0xFF0E1117),
    accent: Color(0xFF1ED760),
    secondary: Color(0xFF38BDF8),
    stickerBg: Color(0xFFCDF564),
    stickerText: Color(0xFF0E1117),
    glowTopRight: Color(0x3D1ED760),
    glowBottomLeft: Color(0x3338BDF8),
  ),
  _SlideThemeSpec(
    baseBg: Color(0xFF120E16),
    accent: Color(0xFFF037A5),
    secondary: Color(0xFFFF4D4F),
    stickerBg: Color(0xFFF037A5),
    stickerText: Color(0xFFFFFFFF),
    glowTopRight: Color(0x42F037A5),
    glowBottomLeft: Color(0x33FF4D4F),
  ),
  _SlideThemeSpec(
    baseBg: Color(0xFF10101A),
    accent: Color(0xFF8B5CF6),
    secondary: Color(0xFF36C4CE),
    stickerBg: Color(0xFF36C4CE),
    stickerText: Color(0xFF0E1117),
    glowTopRight: Color(0x475B2EFF),
    glowBottomLeft: Color(0x3836C4CE),
  ),
  _SlideThemeSpec(
    baseBg: Color(0xFF131116),
    accent: Color(0xFFFF5500),
    secondary: Color(0xFF38BDF8),
    stickerBg: Color(0xFFFF5500),
    stickerText: Color(0xFFFFFFFF),
    glowTopRight: Color(0x40FF5500),
    glowBottomLeft: Color(0x3838BDF8),
  ),
  _SlideThemeSpec(
    baseBg: Color(0xFF0E1117),
    accent: Color(0xFF38BDF8),
    secondary: Color(0xFF1ED760),
    stickerBg: Color(0xFFCDF564),
    stickerText: Color(0xFF0E1117),
    glowTopRight: Color(0x3D38BDF8),
    glowBottomLeft: Color(0x385B2EFF),
  ),
];

const List<double> _kWaveformHeights = [
  0.34, 0.58, 0.42, 0.85, 0.64, 0.96, 0.52, 0.74,
  0.38, 0.88, 0.62, 0.46, 0.92, 0.54, 0.78, 0.40,
  0.70, 0.98, 0.60, 0.48, 0.82, 0.36, 0.68, 0.44,
];

class WrappedStoryScreen extends ConsumerStatefulWidget {
  const WrappedStoryScreen({super.key});

  @override
  ConsumerState<WrappedStoryScreen> createState() => _WrappedStoryScreenState();
}

class _WrappedStoryScreenState extends ConsumerState<WrappedStoryScreen>
    with TickerProviderStateMixin {
  static const MethodChannel _photoChannel =
      MethodChannel('khang_music/photo_saver');
  static const MethodChannel _shareChannel =
      MethodChannel('khang_music/share');

  final PageController _pageController = PageController();
  final List<GlobalKey> _cardKeys = List.generate(5, (_) => GlobalKey());

  late final AnimationController _ambientController;
  late final AnimationController _entranceController;

  int _currentPage = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 28),
    )..repeat();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    )..forward();
  }

  @override
  void dispose() {
    _ambientController.dispose();
    _entranceController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _goToPage(int index) {
    final target = index.clamp(0, 4);
    if (target == _currentPage) return;
    HapticFeedback.selectionClick();
    _pageController.animateToPage(
      target,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  Future<Uint8List> _captureCurrentCardPng() async {
    final ctx = _cardKeys[_currentPage].currentContext;
    final boundary = ctx?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) {
      throw Exception('Missing RepaintBoundary');
    }
    final ui.Image image = await boundary.toImage(pixelRatio: 3.0);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw Exception('Empty PNG ByteData');
      }
      final bytes = byteData.buffer.asUint8List();
      if (bytes.isEmpty) {
        throw Exception('Empty PNG bytes');
      }
      return bytes;
    } finally {
      image.dispose();
    }
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor:
            isError ? const Color(0xFFFF453A) : const Color(0xFF1C1C1E),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    );
  }

  Future<void> _saveCurrentCardHd() async {
    if (_busy) return;
    HapticFeedback.mediumImpact();
    setState(() => _busy = true);
    try {
      final pngBytes = await _captureCurrentCardPng();
      try {
        await _photoChannel.invokeMethod<dynamic>('saveImageBytes', pngBytes);
      } on MissingPluginException {
        final docs = await getApplicationDocumentsDirectory();
        final file = File(
          '${docs.path}/wrapped_${DateTime.now().millisecondsSinceEpoch}.png',
        );
        await file.writeAsBytes(pngBytes, flush: true);
      }
      _showSnack(
        tr(
          'Đã lưu ảnh Wrapped HD vào Thư viện Ảnh.',
          'Saved HD Wrapped card to Photos.',
        ),
      );
    } catch (_) {
      _showSnack(
        tr(
          'Chưa thể lưu ảnh. Hãy kiểm tra quyền Thư viện Ảnh trong Cài đặt.',
          'Could not save image. Please check Photos permissions.',
        ),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareCurrentCard(WrappedSummary summary) async {
    if (_busy) return;
    HapticFeedback.mediumImpact();
    setState(() => _busy = true);
    try {
      final pngBytes = await _captureCurrentCardPng();
      final tempDir = await getTemporaryDirectory();
      final file = File(
        '${tempDir.path}/khang_wrapped_${summary.year}_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(pngBytes, flush: true);
      try {
        await _shareChannel.invokeMethod<dynamic>(
          'shareImage',
          {
            'path': file.path,
            'text':
                'Khang Music Wrapped ${summary.year} • ${summary.totalMinutes} ${tr('phút nghe', 'minutes')} • ${summary.personaTitle}',
          },
        );
      } on MissingPluginException {
        _showSnack(
          tr(
            'Nền tảng này chưa hỗ trợ trình chia sẻ hệ thống.',
            'System share sheet is not supported on this platform.',
          ),
        );
      }
    } catch (_) {
      _showSnack(
        tr(
          'Không thể mở trình chia sẻ hệ thống.',
          'Could not open system share sheet.',
        ),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    final isEn = state.languageCode == 'en';
    final summary = state.wrappedSummary;
    final displayName = state.authUser?.displayName;
    final lowEndMode = state.lowEndMode;
    final disableAnimations =
        lowEndMode || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

    if (disableAnimations && _ambientController.isAnimating) {
      _ambientController.stop();
    } else if (!disableAnimations && !_ambientController.isAnimating) {
      _ambientController.repeat();
    }

    final activeTheme = _kSlideThemes[_currentPage];

    return Scaffold(
      backgroundColor: const Color(0xFF07080C),
      body: SafeArea(
        child: Column(
          children: [
            // Story Progress Bars + Masthead
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Column(
                children: [
                  Row(
                    children: List.generate(5, (i) {
                      final active = i <= _currentPage;
                      return Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _goToPage(i),
                          child: Container(
                            height: 3.5,
                            margin: EdgeInsets.only(right: i < 4 ? 6 : 0),
                            decoration: BoxDecoration(
                              color: active
                                  ? (i == _currentPage
                                      ? activeTheme.accent
                                      : Colors.white.withValues(alpha: 0.85))
                                  : Colors.white.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: activeTheme.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'KHANG MUSIC WRAPPED · ${summary.year}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AppleTypography.displayFont,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.6,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withValues(alpha: 0.10),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.12),
                            ),
                          ),
                          child: const Icon(
                            CupertinoIcons.xmark,
                            size: 15,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // 9:16 Story Cards PageView
            Expanded(
              child: GestureDetector(
                onTapUp: (details) {
                  final w = MediaQuery.of(context).size.width;
                  if (details.localPosition.dx < w * 0.28) {
                    _goToPage(_currentPage - 1);
                  } else if (details.localPosition.dx > w * 0.72) {
                    _goToPage(_currentPage + 1);
                  }
                },
                child: PageView.builder(
                  controller: _pageController,
                  itemCount: 5,
                  physics: const BouncingScrollPhysics(),
                  onPageChanged: (idx) {
                    HapticFeedback.selectionClick();
                    setState(() => _currentPage = idx);
                    if (!disableAnimations) {
                      _entranceController.forward(from: 0.0);
                    }
                  },
                  itemBuilder: (context, idx) {
                    final isCurrent = idx == _currentPage;
                    final theme = _kSlideThemes[idx];
                    return TickerMode(
                      enabled: isCurrent && !disableAnimations,
                      child: _buildCardFrame(
                        key: _cardKeys[idx],
                        theme: theme,
                        ambientAnim: _ambientController,
                        entranceAnim: _entranceController,
                        disableAnimations: disableAnimations,
                        isCurrent: isCurrent,
                        year: summary.year,
                        child: switch (idx) {
                          0 => _OverviewCard(
                              summary: summary,
                              theme: theme,
                              displayName: displayName,
                              ambientAnim: _ambientController,
                              disableAnimations: disableAnimations,
                              isEn: isEn,
                            ),
                          1 => _TopSongCard(
                              summary: summary,
                              theme: theme,
                              ambientAnim: _ambientController,
                              disableAnimations: disableAnimations,
                              isEn: isEn,
                            ),
                          2 => _TopArtistsCard(
                              summary: summary,
                              theme: theme,
                              isEn: isEn,
                            ),
                          3 => _RhythmPersonaCard(
                              summary: summary,
                              theme: theme,
                              isEn: isEn,
                            ),
                          _ => _ShareSummaryCard(
                              summary: summary,
                              theme: theme,
                              isEn: isEn,
                            ),
                        },
                      ),
                    );
                  },
                ),
              ),
            ),

            // Save & Share Action Bar
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xFF0E1117),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        onPressed: _busy ? null : _saveCurrentCardHd,
                        icon: _busy
                            ? const CupertinoActivityIndicator(
                                color: Color(0xFF0E1117),
                              )
                            : const Icon(
                                CupertinoIcons.arrow_down_to_line_alt,
                                size: 18,
                              ),
                        label: Text(
                          _busy
                              ? tr('Đang xuất...', 'Exporting...')
                              : tr('Lưu ảnh 9:16', 'Save 9:16'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          backgroundColor: Colors.white.withValues(alpha: 0.08),
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.16),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        onPressed:
                            _busy ? null : () => _shareCurrentCard(summary),
                        icon: const Icon(CupertinoIcons.share, size: 17),
                        label: Text(
                          tr('Chia sẻ', 'Share'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCardFrame({
    required GlobalKey key,
    required _SlideThemeSpec theme,
    required Animation<double> ambientAnim,
    required Animation<double> entranceAnim,
    required bool disableAnimations,
    required bool isCurrent,
    required int year,
    required Widget child,
  }) {
    final slideAnim = disableAnimations || !isCurrent
        ? const AlwaysStoppedAnimation<Offset>(Offset.zero)
        : Tween<Offset>(
            begin: const Offset(0, 0.03),
            end: Offset.zero,
          ).animate(
            CurvedAnimation(
              parent: entranceAnim,
              curve: Curves.easeOutCubic,
            ),
          );

    final fadeAnim = disableAnimations || !isCurrent
        ? const AlwaysStoppedAnimation<double>(1.0)
        : CurvedAnimation(
            parent: entranceAnim,
            curve: Curves.easeOut,
          );

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: AspectRatio(
          aspectRatio: 9 / 16,
          child: RepaintBoundary(
            key: key,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.baseBg,
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                    width: 1.0,
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Multi-layered decorative backdrop (zero BackdropFilter)
                    CustomPaint(
                      painter: _WrappedBackdropPainter(
                        theme: theme,
                        repaint: disableAnimations ? null : ambientAnim,
                        animateOrbit: !disableAnimations,
                      ),
                    ),

                    // Slide Content with safe vertical scroll guard for font scaling
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 22, 20, 48),
                      child: FadeTransition(
                        opacity: fadeAnim,
                        child: SlideTransition(
                          position: slideAnim,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              return SingleChildScrollView(
                                physics: const ClampingScrollPhysics(),
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    minHeight: constraints.maxHeight,
                                  ),
                                  child: child,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),

                    // Consistent bottom brand watermark
                    Positioned(
                      left: 20,
                      right: 18,
                      bottom: 14,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'KHANG MUSIC · $year',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AppleTypography.displayFont,
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.4,
                                color: Colors.white.withValues(alpha: 0.55),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          const KhangLogo(
                            size: 24,
                            borderRadius: 7,
                            showBorder: false,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StickerPill extends StatelessWidget {
  final String text;
  final Color bg;
  final Color fg;
  final double angle;

  const _StickerPill({
    required this.text,
    required this.bg,
    required this.fg,
    this.angle = -0.04,
  });

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: angle,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppleTypography.displayFont,
            fontSize: 10.5,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.3,
            height: 1.2,
            color: fg,
          ),
        ),
      ),
    );
  }
}

class _OverviewCard extends StatelessWidget {
  final WrappedSummary summary;
  final _SlideThemeSpec theme;
  final String? displayName;
  final Animation<double> ambientAnim;
  final bool disableAnimations;
  final bool isEn;

  const _OverviewCard({
    required this.summary,
    required this.theme,
    required this.displayName,
    required this.ambientAnim,
    required this.disableAnimations,
    required this.isEn,
  });

  @override
  Widget build(BuildContext context) {
    final heroTitle = (displayName != null && displayName!.trim().isNotEmpty)
        ? (isEn
            ? "$displayName's Year in Music"
            : 'Hành trình âm nhạc của $displayName')
        : (isEn ? 'Your Year in Sound' : 'Hành trình âm nhạc của bạn');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: _StickerPill(
                text: isEn
                    ? 'ANNUAL RECAP · ${summary.year}'
                    : 'ẤN BẢN TỔNG KẾT · ${summary.year}',
                bg: theme.stickerBg,
                fg: theme.stickerText,
                angle: -0.04,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              'VOL. ${summary.year}',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.4,
                color: Colors.white.withValues(alpha: 0.55),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text(
          '${summary.totalMinutes}',
          style: const TextStyle(
            fontFamily: AppleTypography.displayFont,
            fontSize: 66,
            fontWeight: FontWeight.w900,
            letterSpacing: -2.2,
            height: 1.05,
            color: Colors.white,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          isEn
              ? 'minutes immersed in sound'
              : 'phút đắm chìm trong giai điệu',
          style: TextStyle(
            fontFamily: AppleTypography.displayFont,
            fontSize: 19,
            fontWeight: FontWeight.w800,
            height: 1.28,
            color: theme.accent,
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 30,
          width: double.infinity,
          child: CustomPaint(
            painter: _WaveformStripPainter(
              accent: theme.accent,
              secondary: theme.secondary,
              repaint: disableAnimations ? null : ambientAnim,
              animate: !disableAnimations,
            ),
          ),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    heroTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppleTypography.displayFont,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      height: 1.28,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isEn
                        ? 'Your signature soundtrack across every mood.'
                        : 'Dấu ấn thanh âm xuyên suốt từng khoảnh khắc.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.38,
                      color: Colors.white.withValues(alpha: 0.72),
                    ),
                  ),
                ],
              ),
            ),
            if (summary.topTrack != null) ...[
              const SizedBox(width: 12),
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.22),
                  ),
                ),
                child: ArtworkImage(
                  url: summary.topTrack!.artworkUrl,
                  size: 56,
                  borderRadius: 13,
                  highQuality: false,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: _MiniMetricBox(
                value: '${summary.totalPlays}',
                label: isEn ? 'Plays' : 'Lượt phát',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _MiniMetricBox(
                value: '${summary.uniqueTracks}',
                label: isEn ? 'Tracks' : 'Bài hát',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _MiniMetricBox(
                value: '${summary.activeDays}',
                label: isEn ? 'Days' : 'Ngày nghe',
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _MiniMetricBox extends StatelessWidget {
  final String value;
  final String label;

  const _MiniMetricBox({
    required this.value,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: AppleTypography.displayFont,
              fontSize: 20,
              fontWeight: FontWeight.w900,
              height: 1.15,
              color: Colors.white,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              height: 1.25,
              color: Colors.white.withValues(alpha: 0.70),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopSongCard extends StatelessWidget {
  final WrappedSummary summary;
  final _SlideThemeSpec theme;
  final Animation<double> ambientAnim;
  final bool disableAnimations;
  final bool isEn;

  const _TopSongCard({
    required this.summary,
    required this.theme,
    required this.ambientAnim,
    required this.disableAnimations,
    required this.isEn,
  });

  @override
  Widget build(BuildContext context) {
    final track = summary.topTrack;
    final topMin = track != null
        ? math.max(1, (track.seconds / 60).round())
        : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _StickerPill(
          text: isEn ? '01 · TOP ANTHEM' : '01 · CA KHÚC CHÂN ÁI',
          bg: theme.stickerBg,
          fg: theme.stickerText,
          angle: 0.035,
        ),
        const SizedBox(height: 22),
        if (track != null) ...[
          SizedBox(
            width: 224,
            height: 168,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Positioned(
                  right: 0,
                  child: disableAnimations
                      ? _VinylDisc(accent: theme.accent)
                      : RotationTransition(
                          turns: ambientAnim,
                          child: _VinylDisc(accent: theme.accent),
                        ),
                ),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.24),
                      width: 1.2,
                    ),
                  ),
                  child: ArtworkImage(
                    url: track.artworkUrl,
                    size: 164,
                    borderRadius: 19,
                    highQuality: true,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              track.title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: AppleTypography.displayFont,
                fontSize: 23,
                fontWeight: FontWeight.w900,
                letterSpacing: -0.4,
                height: 1.24,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            track.artist,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              height: 1.3,
              color: Colors.white.withValues(alpha: 0.78),
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              _TagChip(
                text: isEn
                    ? '${track.plays} plays'
                    : '${track.plays} lượt nghe',
              ),
              _TagChip(
                text: isEn ? '$topMin min' : '$topMin phút',
                bg: const Color(0x24F037A5),
                border: const Color(0x59F037A5),
                fg: const Color(0xFFFDA4AF),
              ),
              _TagChip(text: summary.topGenre),
            ],
          ),
        ] else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              isEn
                  ? 'Listen to more music to unlock your #1 anthem.'
                  : 'Hãy nghe thêm nhạc để mở khóa ca khúc yêu thích nhất của bạn.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14.5, height: 1.4, color: Colors.white70),
            ),
          ),
      ],
    );
  }
}

class _VinylDisc extends StatelessWidget {
  final Color accent;
  const _VinylDisc({required this.accent});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 136,
      height: 136,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF27272A), Color(0xFF09090B)],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: Center(
        child: Container(
          width: 98,
          height: 98,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
          ),
          child: Center(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accent,
                border: Border.all(color: const Color(0xFF18181B), width: 3.5),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  final String text;
  final Color? bg;
  final Color? border;
  final Color? fg;

  const _TagChip({
    required this.text,
    this.bg,
    this.border,
    this.fg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: bg ?? Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: border ?? Colors.white.withValues(alpha: 0.14),
        ),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          height: 1.2,
          color: fg ?? Colors.white,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _TopArtistsCard extends StatelessWidget {
  final WrappedSummary summary;
  final _SlideThemeSpec theme;
  final bool isEn;

  const _TopArtistsCard({
    required this.summary,
    required this.theme,
    required this.isEn,
  });

  @override
  Widget build(BuildContext context) {
    final top1 = summary.topArtist;
    final runnersUp = summary.top5Artists.length > 1
        ? summary.top5Artists.sublist(1)
        : const <WrappedArtistStat>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: _StickerPill(
                text: isEn ? '02 · TOP ARTISTS' : '02 · NGHỆ SĨ HÀNG ĐẦU',
                bg: theme.stickerBg,
                fg: theme.stickerText,
                angle: -0.035,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              isEn
                  ? '${summary.uniqueArtists} artists'
                  : '${summary.uniqueArtists} nghệ sĩ',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: Colors.white.withValues(alpha: 0.78),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (top1 != null) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 68,
                  height: 68,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.30),
                            width: 1.5,
                          ),
                        ),
                        child: ArtworkImage(
                          url: top1.artworkUrl,
                          size: 66,
                          isCircle: true,
                          memCacheSize: 200,
                        ),
                      ),
                      Positioned(
                        right: -4,
                        bottom: -2,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: theme.stickerBg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${summary.topArtistSharePct}%',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              color: theme.stickerText,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isEn ? '#1 MOST PLAYED' : '#1 NGHỆ SĨ SỐ 1',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.3,
                          color: theme.secondary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        top1.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: AppleTypography.displayFont,
                          fontSize: 19,
                          fontWeight: FontWeight.w900,
                          height: 1.24,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${math.max(1, (top1.seconds / 60).round())} ${isEn ? 'min' : 'phút'} · ${top1.plays} ${isEn ? 'plays' : 'lượt nghe'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (runnersUp.isNotEmpty) ...[
            const SizedBox(height: 12),
            ...List.generate(runnersUp.length, (i) {
              final ar = runnersUp[i];
              return Padding(
                padding: EdgeInsets.only(
                  bottom: i < runnersUp.length - 1 ? 8 : 0,
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.055),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.10),
                    ),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 24,
                        child: Text(
                          '0${i + 2}',
                          style: TextStyle(
                            fontFamily: AppleTypography.displayFont,
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: Colors.white.withValues(alpha: 0.48),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      ArtworkImage(
                        url: ar.artworkUrl,
                        size: 36,
                        isCircle: true,
                        memCacheSize: 120,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              ar.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                height: 1.24,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              '${ar.plays} ${isEn ? 'plays' : 'lượt nghe'}',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.white.withValues(alpha: 0.62),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ] else
          Text(
            isEn
                ? 'Not enough artist listening data yet.'
                : 'Chưa có đủ dữ liệu nghệ sĩ.',
            style: const TextStyle(fontSize: 14, color: Colors.white70),
          ),
      ],
    );
  }
}

class _RhythmPersonaCard extends StatelessWidget {
  final WrappedSummary summary;
  final _SlideThemeSpec theme;
  final bool isEn;

  const _RhythmPersonaCard({
    required this.summary,
    required this.theme,
    required this.isEn,
  });

  @override
  Widget build(BuildContext context) {
    const monthLabelsVi = [
      'T1', 'T2', 'T3', 'T4', 'T5', 'T6',
      'T7', 'T8', 'T9', 'T10', 'T11', 'T12',
    ];
    const monthLabelsEn = [
      'J', 'F', 'M', 'A', 'M', 'J',
      'J', 'A', 'S', 'O', 'N', 'D',
    ];
    final monthLabels = isEn ? monthLabelsEn : monthLabelsVi;
    final maxMonth = summary.monthSeconds.fold<int>(1, (a, b) => a > b ? a : b);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: _StickerPill(
                text: isEn
                    ? '03 · RHYTHM & PERSONA'
                    : '03 · NHỊP ĐIỆU & CÁ TÍNH',
                bg: theme.stickerBg,
                fg: theme.stickerText,
                angle: -0.035,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: _TagChip(
                text: summary.topGenre,
                fg: const Color(0xFF38BDF8),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          summary.personaTitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontFamily: AppleTypography.displayFont,
            fontSize: 24,
            fontWeight: FontWeight.w900,
            height: 1.24,
            letterSpacing: -0.5,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          summary.personaDesc,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.42,
            color: Colors.white.withValues(alpha: 0.78),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.065),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isEn ? 'GOLDEN HOUR' : 'KHUNG GIỜ VÀNG',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                        color: Colors.white.withValues(alpha: 0.56),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      summary.rhythmLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        height: 1.25,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    isEn ? 'PEAK MONTH' : 'ĐỈNH ĐIỂM',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                      color: Colors.white.withValues(alpha: 0.56),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    monthLabels[summary.peakMonthIdx],
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFFFF5500),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                isEn ? '12-MONTH PULSE' : 'NHỊP NGHE 12 THÁNG',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '${summary.activeDays} ${isEn ? 'active days' : 'ngày hoạt động'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF38BDF8),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 100,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: List.generate(12, (i) {
              final sec = summary.monthSeconds[i];
              final ratio = sec / maxMonth;
              final barH = (10.0 + ratio * 62.0).clamp(10.0, 72.0);
              final isPeak = i == summary.peakMonthIdx && sec > 0;
              return Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Container(
                      height: barH,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: isPeak
                            ? const Color(0xFFFF5500)
                            : (sec > 0
                                ? const Color(0x7338BDF8)
                                : Colors.white.withValues(alpha: 0.14)),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    SizedBox(
                      height: 14,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          monthLabels[i],
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight:
                                isPeak ? FontWeight.w800 : FontWeight.w600,
                            color: isPeak
                                ? const Color(0xFFFF5500)
                                : Colors.white.withValues(alpha: 0.56),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ),
        ),
      ],
    );
  }
}

class _ShareSummaryCard extends StatelessWidget {
  final WrappedSummary summary;
  final _SlideThemeSpec theme;
  final bool isEn;

  const _ShareSummaryCard({
    required this.summary,
    required this.theme,
    required this.isEn,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _StickerPill(
                    text: summary.personaTitle,
                    bg: theme.stickerBg,
                    fg: theme.stickerText,
                    angle: -0.025,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${summary.year} ${isEn ? 'Soundtrack' : 'Bảng vàng âm nhạc'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppleTypography.displayFont,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      height: 1.24,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${summary.totalMinutes}',
                  style: const TextStyle(
                    fontFamily: AppleTypography.displayFont,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.1,
                    color: Colors.white,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  '${isEn ? 'min' : 'phút'} · ${summary.topGenre}',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF38BDF8),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        Divider(height: 1, color: Colors.white.withValues(alpha: 0.12)),
        const SizedBox(height: 12),

        // Top 5 Tracks compact poster list
        Text(
          isEn ? 'TOP 5 TRACKS' : 'TOP 5 BÀI HÁT',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.3,
            color: Colors.white.withValues(alpha: 0.58),
          ),
        ),
        const SizedBox(height: 7),
        ...List.generate(
          summary.top5Tracks.length,
          (idx) {
            final tr = summary.top5Tracks[idx];
            return Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.055),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.10),
                  ),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 16,
                      child: Text(
                        '${idx + 1}',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          color: idx == 0
                              ? theme.secondary
                              : Colors.white.withValues(alpha: 0.45),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ArtworkImage(
                      url: tr.artworkUrl,
                      size: 28,
                      borderRadius: 6,
                      memCacheSize: 96,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cleanWrappedTrackTitle(tr.title, artist: tr.artist),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              height: 1.22,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            cleanWrappedTrackArtist(tr.artist),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              color: Colors.white.withValues(alpha: 0.62),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        Text(
          isEn ? 'TOP ARTISTS' : 'TOP NGHỆ SĨ',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.3,
            color: Colors.white.withValues(alpha: 0.58),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: List.generate(
            math.min(3, summary.top5Artists.length),
            (idx) {
              final ar = summary.top5Artists[idx];
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.065),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '#${idx + 1}',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        color: idx == 0 ? theme.accent : Colors.white60,
                      ),
                    ),
                    const SizedBox(width: 5),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 115),
                      child: Text(
                        ar.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _WrappedBackdropPainter extends CustomPainter {
  final _SlideThemeSpec theme;
  final bool animateOrbit;
  final Animation<double>? repaint;

  final Paint _glowPaint = Paint();
  final Paint _dotPaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.10)
    ..style = PaintingStyle.fill;
  final Paint _ringPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.0;
  final Paint _ribbonPaint = Paint()..style = PaintingStyle.stroke;
  final Path _ribbonPath = Path();

  _WrappedBackdropPainter({
    required this.theme,
    required this.repaint,
    required this.animateOrbit,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1. Top-right & bottom-left thermal radial edge glows (zero BackdropFilter)
    final topCenter = Offset(w * 0.88, h * 0.12);
    _glowPaint.shader = RadialGradient(
      colors: [theme.glowTopRight, Colors.transparent],
    ).createShader(Rect.fromCircle(center: topCenter, radius: w * 0.82));
    canvas.drawRect(Offset.zero & size, _glowPaint);

    final bottomCenter = Offset(w * 0.12, h * 0.88);
    _glowPaint.shader = RadialGradient(
      colors: [theme.glowBottomLeft, Colors.transparent],
    ).createShader(Rect.fromCircle(center: bottomCenter, radius: w * 0.82));
    canvas.drawRect(Offset.zero & size, _glowPaint);

    // 2. Subtle halftone dot cluster in top-right quadrant
    const step = 16.0;
    for (double x = w * 0.56; x < w - 12; x += step) {
      for (double y = 18.0; y < h * 0.28; y += step) {
        final dist = (Offset(x, y) - Offset(w * 0.86, h * 0.14)).distance;
        if (dist < w * 0.34) {
          canvas.drawCircle(Offset(x, y), 1.0, _dotPaint);
        }
      }
    }

    // 3. Concentric orbital rings
    final orbitCenter = Offset(w * 0.86, h * 0.15);
    final rot = animateOrbit && repaint != null
        ? repaint!.value * math.pi * 2.0
        : 0.0;
    canvas.save();
    canvas.translate(orbitCenter.dx, orbitCenter.dy);
    canvas.rotate(rot);
    _ringPaint.color = Colors.white.withValues(alpha: 0.12);
    canvas.drawCircle(Offset.zero, w * 0.16, _ringPaint);
    _ringPaint.color = Colors.white.withValues(alpha: 0.07);
    canvas.drawCircle(Offset.zero, w * 0.25, _ringPaint);
    _ringPaint.color = Colors.white.withValues(alpha: 0.045);
    canvas.drawCircle(Offset.zero, w * 0.34, _ringPaint);
    canvas.restore();

    // 4. Sweeping geometric ribbons at bottom
    _ribbonPaint
      ..color = theme.accent.withValues(alpha: 0.18)
      ..strokeWidth = 1.8;
    _ribbonPath
      ..reset()
      ..moveTo(-12, h * 0.88)
      ..quadraticBezierTo(w * 0.32, h * 0.78, w * 0.62, h * 0.86)
      ..quadraticBezierTo(w * 0.85, h * 0.92, w + 12, h * 0.81);
    canvas.drawPath(_ribbonPath, _ribbonPaint);

    _ribbonPaint
      ..color = theme.secondary.withValues(alpha: 0.13)
      ..strokeWidth = 1.3;
    _ribbonPath
      ..reset()
      ..moveTo(-12, h * 0.92)
      ..quadraticBezierTo(w * 0.36, h * 0.82, w * 0.65, h * 0.90)
      ..quadraticBezierTo(w * 0.88, h * 0.96, w + 12, h * 0.85);
    canvas.drawPath(_ribbonPath, _ribbonPaint);
  }

  @override
  bool shouldRepaint(covariant _WrappedBackdropPainter oldDelegate) {
    return oldDelegate.theme != theme ||
        oldDelegate.animateOrbit != animateOrbit;
  }
}

class _WaveformStripPainter extends CustomPainter {
  final Color accent;
  final Color secondary;
  final bool animate;
  final Animation<double>? repaint;

  final Paint _barPaint = Paint()..style = PaintingStyle.fill;

  _WaveformStripPainter({
    required this.accent,
    required this.secondary,
    required this.repaint,
    required this.animate,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final count = _kWaveformHeights.length;
    const gap = 4.0;
    final barW = ((size.width - gap * (count - 1)) / count).clamp(2.0, 14.0);
    final phase = animate && repaint != null
        ? repaint!.value * math.pi * 10.0
        : 0.0;

    for (var i = 0; i < count; i++) {
      final base = _kWaveformHeights[i];
      final pulse = animate
          ? (0.82 + 0.18 * math.sin(phase + i * 0.55))
          : 1.0;
      final barH = (size.height * base * pulse).clamp(4.0, size.height);
      final x = i * (barW + gap);
      final y = size.height - barH;
      _barPaint.color = i % 4 == 0
          ? accent
          : (i % 2 == 0 ? secondary : Colors.white.withValues(alpha: 0.22));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, barW, barH),
          const Radius.circular(999),
        ),
        _barPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformStripPainter oldDelegate) {
    return oldDelegate.accent != accent ||
        oldDelegate.secondary != secondary ||
        oldDelegate.animate != animate;
  }
}
