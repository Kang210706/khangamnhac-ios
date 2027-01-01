import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/music_models.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import 'glass_components.dart';
import 'khang_logo.dart';
import 'track_widgets.dart';

List<String> extractLyricCardLines(LyricsResult lyrics) {
  if (lyrics.synced.isNotEmpty) {
    return lyrics.synced
        .map((l) => l.text.trim())
        .where((t) => t.isNotEmpty)
        .toList();
  }
  final plain = lyrics.plain;
  if (plain == null || plain.trim().isEmpty) return const [];
  return plain
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
}

Future<void> showLyricsCardSheet(
  BuildContext context, {
  required List<String> lines,
  int initialActiveIndex = -1,
  required String title,
  required String artist,
  required String artworkUrl,
  Color accentColor = const Color(0xFF0A84FF),
}) {
  final cleanLines = lines.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  if (cleanLines.isEmpty) return Future.value();
  HapticFeedback.lightImpact();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.68),
    builder: (_) => LyricsCardSheet(
      lines: cleanLines,
      initialActiveIndex: initialActiveIndex,
      title: title,
      artist: artist,
      artworkUrl: artworkUrl,
      accentColor: accentColor,
    ),
  );
}

enum LyricsCardThemePreset {
  dominantGradient,
  obsidian,
  pearlLight,
  skyStudio,
}

class _CardThemeSpec {
  final LyricsCardThemePreset preset;
  final String label;
  final List<Color> gradient;
  final Color textColor;
  final Color subTextColor;
  final Color borderColor;
  final bool isLight;

  const _CardThemeSpec({
    required this.preset,
    required this.label,
    required this.gradient,
    required this.textColor,
    required this.subTextColor,
    required this.borderColor,
    this.isLight = false,
  });
}

class LyricsCardSheet extends StatefulWidget {
  static const int maxSelectedLines = 6;
  static const MethodChannel photoChannel =
      MethodChannel('khang_music/photo_saver');

  final List<String> lines;
  final int initialActiveIndex;
  final String title;
  final String artist;
  final String artworkUrl;
  final Color accentColor;
  @visibleForTesting
  final Future<ShareResultStatus> Function(ShareParams params)? shareOverride;

  const LyricsCardSheet({
    super.key,
    required this.lines,
    this.initialActiveIndex = -1,
    required this.title,
    required this.artist,
    required this.artworkUrl,
    this.accentColor = const Color(0xFF0A84FF),
    this.shareOverride,
  });

  @override
  State<LyricsCardSheet> createState() => _LyricsCardSheetState();
}

class _LyricsCardSheetState extends State<LyricsCardSheet> {
  final GlobalKey _cardKey = GlobalKey();
  final GlobalKey _shareButtonKey = GlobalKey();
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  late final Set<int> _selectedIndices;
  LyricsCardThemePreset _preset = LyricsCardThemePreset.dominantGradient;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _selectedIndices = _computeInitialSelection(
      widget.lines.length,
      widget.initialActiveIndex,
    );
  }

  static Set<int> _computeInitialSelection(int total, int activeIdx) {
    if (total <= 0) return {};
    final start = (activeIdx >= 0 && activeIdx < total) ? activeIdx : 0;
    final result = <int>{start};
    if (start + 1 < total) {
      result.add(start + 1);
    }
    return result;
  }

  List<_CardThemeSpec> _themes() {
    final hsl = HSLColor.fromColor(widget.accentColor);
    final top = hsl
        .withSaturation(hsl.saturation.clamp(0.45, 0.85))
        .withLightness(0.32)
        .toColor();
    final bottom = hsl
        .withSaturation(hsl.saturation.clamp(0.38, 0.78))
        .withLightness(0.16)
        .toColor();

    return [
      _CardThemeSpec(
        preset: LyricsCardThemePreset.dominantGradient,
        label: tr('Màu bìa', 'Dominant'),
        gradient: [top, bottom],
        textColor: Colors.white,
        subTextColor: Colors.white.withValues(alpha: 0.78),
        borderColor: Colors.white.withValues(alpha: 0.22),
      ),
      _CardThemeSpec(
        preset: LyricsCardThemePreset.obsidian,
        label: tr('Tối giản', 'Obsidian'),
        gradient: const [Color(0xFF181B24), Color(0xFF0B0C10)],
        textColor: const Color(0xFFF8FAFC),
        subTextColor: const Color(0xFFB4BED1),
        borderColor: Colors.white.withValues(alpha: 0.14),
      ),
      _CardThemeSpec(
        preset: LyricsCardThemePreset.pearlLight,
        label: tr('Sáng ngà', 'Pearl'),
        gradient: const [Color(0xFFFAF7F0), Color(0xFFEBE4D4)],
        textColor: const Color(0xFF14171F),
        subTextColor: const Color(0xFF475569),
        borderColor: Colors.black.withValues(alpha: 0.10),
        isLight: true,
      ),
      _CardThemeSpec(
        preset: LyricsCardThemePreset.skyStudio,
        label: tr('Xanh trời', 'Sky Studio'),
        gradient: const [Color(0xFF0A2E5C), Color(0xFF0E6BA8)],
        textColor: Colors.white,
        subTextColor: const Color(0xFFD6EEFF),
        borderColor: Colors.white.withValues(alpha: 0.22),
      ),
    ];
  }

  void _toggleLine(int idx) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedIndices.contains(idx)) {
        if (_selectedIndices.length > 1) {
          _selectedIndices.remove(idx);
        }
      } else if (_selectedIndices.length < LyricsCardSheet.maxSelectedLines) {
        _selectedIndices.add(idx);
      } else {
        _showToast(
          tr(
            'Chọn tối đa ${LyricsCardSheet.maxSelectedLines} dòng lyrics.',
            'Select up to ${LyricsCardSheet.maxSelectedLines} lyric lines.',
          ),
        );
      }
    });
  }

  Future<Uint8List> _captureCardPng() async {
    var boundary = _cardKey.currentContext?.findRenderObject()
        as RenderRepaintBoundary?;
    if (boundary == null) {
      throw Exception('Missing RepaintBoundary');
    }
    if (boundary.debugNeedsPaint) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) {
        throw Exception('Lyrics card unmounted before paint');
      }
      boundary = _cardKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary? ??
          boundary;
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

  Future<void> _saveImage() async {
    if (_busy) return;
    HapticFeedback.mediumImpact();
    setState(() => _busy = true);
    try {
      final pngBytes = await _captureCardPng();
      try {
        await LyricsCardSheet.photoChannel.invokeMethod<dynamic>(
          'saveImageBytes',
          pngBytes,
        );
      } on MissingPluginException {
        final docs = await getApplicationDocumentsDirectory();
        final file = File(
          '${docs.path}/khang_lyrics_${DateTime.now().millisecondsSinceEpoch}.png',
        );
        await file.writeAsBytes(pngBytes, flush: true);
      }
      if (!mounted) return;
      _showToast(
        tr(
          'Đã lưu thẻ lyrics vào Thư viện Ảnh.',
          'Saved lyrics card to Photos.',
        ),
      );
    } catch (_) {
      if (!mounted) return;
      _showToast(
        tr(
          'Không thể lưu ảnh. Vui lòng kiểm tra quyền lưu trữ.',
          'Could not save image. Please check storage permissions.',
        ),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Rect _shareOriginRect() {
    final box =
        _shareButtonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null &&
        box.hasSize &&
        box.size.width > 0 &&
        box.size.height > 0) {
      return box.localToGlobal(Offset.zero) & box.size;
    }
    return const Rect.fromLTWH(0, 0, 1, 1);
  }

  Future<void> _shareImage() async {
    if (_busy) return;
    HapticFeedback.mediumImpact();
    setState(() => _busy = true);
    try {
      final origin = _shareOriginRect();
      final pngBytes = await _captureCardPng();
      final tempDir = await getTemporaryDirectory();
      final file = File(
        '${tempDir.path}/lyrics_share_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(pngBytes, flush: true);

      final title = widget.title.trim();
      final artist = widget.artist.trim();
      final shareText = (title.isEmpty && artist.isEmpty)
          ? 'Khang Music'
          : (artist.isEmpty ? title : '$title — $artist');

      final params = ShareParams(
        files: [XFile(file.path, mimeType: 'image/png')],
        text: shareText,
        sharePositionOrigin: origin,
      );

      final status = widget.shareOverride != null
          ? await widget.shareOverride!(params)
          : (await SharePlus.instance.share(params)).status;

      if (!mounted) return;
      if (status == ShareResultStatus.unavailable) {
        _showToast(
          tr(
            'Nền tảng này chưa hỗ trợ trình chia sẻ hệ thống.',
            'System share sheet is not supported on this platform.',
          ),
          isError: true,
        );
      }
    } catch (_) {
      if (!mounted) return;
      _showToast(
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

  void _showToast(String msg, {bool isError = false}) {
    final messenger =
        _messengerKey.currentState ?? ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(fontWeight: FontWeight.w600)),
        behavior: SnackBarBehavior.floating,
        backgroundColor:
            isError ? const Color(0xFFFF453A) : const Color(0xFF1C1C1E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final themes = _themes();
    final activeTheme = themes.firstWhere(
      (t) => t.preset == _preset,
      orElse: () => themes.first,
    );
    final orderedIndices = _selectedIndices.toList()..sort();
    final selectedLines = [for (final i in orderedIndices) widget.lines[i]];
    final totalChars = selectedLines.fold<int>(0, (acc, s) => acc + s.length);
    final lyricFontSize = (selectedLines.length <= 2 && totalChars < 95)
        ? 19.0
        : (selectedLines.length <= 4 && totalChars < 200)
            ? 16.5
            : 14.5;

    return ResponsiveCenter(
      maxWidth: 560,
      alignment: Alignment.bottomCenter,
      heightFactor: 1.0,
      child: FractionallySizedBox(
        heightFactor: 0.92,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            border: Border(top: BorderSide(color: p.border)),
          ),
          child: ScaffoldMessenger(
            key: _messengerKey,
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: Column(
                children: [
                  const SizedBox(height: 10),
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.textSecondary.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 12, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('Tạo thẻ lyrics', 'Create Lyrics Card'),
                          style: AppleTypography.sectionTitle(p.textPrimary),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: p.accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${orderedIndices.length}/${LyricsCardSheet.maxSelectedLines}',
                          key: const Key('lyrics_card_count_badge'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: p.accent,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(
                          CupertinoIcons.xmark_circle_fill,
                          color: p.textSecondary,
                          size: 22,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        RepaintBoundary(
                          key: _cardKey,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: activeTheme.gradient,
                                ),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: activeTheme.borderColor,
                                  width: 1.0,
                                ),
                              ),
                              child: Stack(
                                children: [
                                  Positioned.fill(
                                    child: IgnorePointer(
                                      child: CustomPaint(
                                        painter: _LyricsCardBackdropPainter(
                                          accentColor: widget.accentColor,
                                          isLight: activeTheme.isLight,
                                          textColor: activeTheme.textColor,
                                          subTextColor: activeTheme.subTextColor,
                                        ),
                                      ),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(20),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 9,
                                          ),
                                          decoration: BoxDecoration(
                                            color: activeTheme.isLight
                                                ? Colors.black
                                                    .withValues(alpha: 0.045)
                                                : Colors.white
                                                    .withValues(alpha: 0.08),
                                            borderRadius:
                                                BorderRadius.circular(14),
                                            border: Border.all(
                                              color: activeTheme.borderColor,
                                              width: 0.7,
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              ArtworkImage(
                                                url: widget.artworkUrl,
                                                size: 42,
                                                borderRadius: 9,
                                                highQuality: true,
                                              ),
                                              const SizedBox(width: 11),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      widget.title,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 14.5,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: activeTheme
                                                            .textColor,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      widget.artist,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: activeTheme
                                                            .subTextColor,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(height: 14),
                                        Text(
                                          '“',
                                          style: TextStyle(
                                            fontFamily:
                                                AppleTypography.displayFont,
                                            fontSize: 40,
                                            fontWeight: FontWeight.w900,
                                            height: 0.72,
                                            color: activeTheme.textColor
                                                .withValues(alpha: 0.24),
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        for (var i = 0;
                                            i < selectedLines.length;
                                            i++) ...[
                                          Text(
                                            selectedLines[i],
                                            style: TextStyle(
                                              fontFamily:
                                                  AppleTypography.displayFont,
                                              fontSize: lyricFontSize,
                                              fontWeight: FontWeight.w800,
                                              height: 1.35,
                                              letterSpacing: -0.2,
                                              color: activeTheme.textColor,
                                            ),
                                          ),
                                          if (i < selectedLines.length - 1)
                                            const SizedBox(height: 6),
                                        ],
                                        const SizedBox(height: 18),
                                        Container(
                                          height: 0.8,
                                          color: activeTheme.borderColor,
                                        ),
                                        const SizedBox(height: 12),
                                        Row(
                                          children: [
                                            KhangLogo(
                                              size: 22,
                                              borderRadius: 6,
                                              showBorder: activeTheme.isLight,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                'KHANG MUSIC',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w800,
                                                  letterSpacing: 1.6,
                                                  color:
                                                      activeTheme.subTextColor,
                                                ),
                                              ),
                                            ),
                                            SizedBox(
                                              width: 56,
                                              height: 14,
                                              child: CustomPaint(
                                                painter:
                                                    _LyricsCardWaveStripPainter(
                                                  color:
                                                      activeTheme.subTextColor,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: themes.map((t) {
                              final selected = t.preset == _preset;
                              return Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: GestureDetector(
                                  key: Key('lyrics_theme_${t.preset.name}'),
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    setState(() => _preset = t.preset);
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 11,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: selected
                                          ? p.accent.withValues(alpha: 0.16)
                                          : p.card,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: selected ? p.accent : p.border,
                                        width: selected ? 1.2 : 0.8,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                          width: 14,
                                          height: 14,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            gradient: LinearGradient(
                                              colors: t.gradient,
                                            ),
                                            border: Border.all(
                                              color: t.borderColor,
                                              width: 0.8,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          t.label,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: selected
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: selected
                                                ? p.accent
                                                : p.textPrimary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          tr(
                            'Chọn 1–6 dòng lời bài hát',
                            'Pick 1–6 lyric lines',
                          ),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: p.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (var idx = 0; idx < widget.lines.length; idx++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: InkWell(
                              key: Key('lyrics_line_option_$idx'),
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => _toggleLine(idx),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: _selectedIndices.contains(idx)
                                      ? p.accent.withValues(alpha: 0.14)
                                      : p.card,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: _selectedIndices.contains(idx)
                                        ? p.accent.withValues(alpha: 0.65)
                                        : p.border,
                                    width: 0.8,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      _selectedIndices.contains(idx)
                                          ? CupertinoIcons.checkmark_circle_fill
                                          : CupertinoIcons.circle,
                                      size: 18,
                                      color: _selectedIndices.contains(idx)
                                          ? p.accent
                                          : p.textSecondary,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        widget.lines[idx],
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          height: 1.35,
                                          fontWeight:
                                              _selectedIndices.contains(idx)
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            bottomNavigationBar: SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: p.border)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('lyrics_card_save_button'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.textPrimary,
                          side: BorderSide(color: p.border),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: _busy ? null : _saveImage,
                        icon: const Icon(
                          CupertinoIcons.arrow_down_to_line,
                          size: 18,
                        ),
                        label: Text(
                          tr('Lưu ảnh', 'Save'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: KeyedSubtree(
                        key: _shareButtonKey,
                        child: ElevatedButton.icon(
                          key: const Key('lyrics_card_share_button'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: p.chipActiveBg,
                            foregroundColor: p.chipActiveFg,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: _busy ? null : _shareImage,
                          icon: const Icon(CupertinoIcons.share, size: 18),
                          label: Text(
                            tr('Chia sẻ', 'Share'),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  }
}

class _LyricsCardBackdropPainter extends CustomPainter {
  final Color accentColor;
  final bool isLight;
  final Color textColor;
  final Color subTextColor;

  const _LyricsCardBackdropPainter({
    required this.accentColor,
    required this.isLight,
    required this.textColor,
    required this.subTextColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1. Dual radial studio spotlight orbs (zero BackdropFilter)
    final topCenter = Offset(w * 0.88, h * 0.14);
    final topGlow = Paint()
      ..shader = RadialGradient(
        colors: [
          (isLight ? accentColor : Colors.white)
              .withValues(alpha: isLight ? 0.14 : 0.15),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: topCenter, radius: w * 0.72));
    canvas.drawRect(Offset.zero & size, topGlow);

    final bottomCenter = Offset(w * 0.14, h * 0.88);
    final bottomGlow = Paint()
      ..shader = RadialGradient(
        colors: [
          accentColor.withValues(alpha: isLight ? 0.10 : 0.18),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: bottomCenter, radius: w * 0.65));
    canvas.drawRect(Offset.zero & size, bottomGlow);

    // 2. Fine concentric orbital arc accents in top-right corner
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9;
    final orbitCenter = Offset(w * 0.90, h * 0.12);
    for (var i = 0; i < 3; i++) {
      ringPaint.color = textColor.withValues(
        alpha: (isLight ? 0.06 : 0.08) - i * 0.018,
      );
      canvas.drawCircle(orbitCenter, w * (0.14 + i * 0.095), ringPaint);
    }

    // 3. Subtle decorative acoustic waveform along top edge
    const topHeights = [0.28, 0.55, 0.82, 0.44, 0.96, 0.62, 0.36, 0.74, 0.48, 0.30];
    final wavePaint = Paint()
      ..style = PaintingStyle.fill
      ..color = subTextColor.withValues(alpha: isLight ? 0.18 : 0.22);
    const barW = 2.0;
    const gap = 3.0;
    final startX = w - 20.0 - topHeights.length * (barW + gap);
    for (var i = 0; i < topHeights.length; i++) {
      final bh = 10.0 * topHeights[i];
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(startX + i * (barW + gap), 10.0 - bh / 2, barW, bh),
          const Radius.circular(999),
        ),
        wavePaint,
      );
    }

    // 4. Crisp inner editorial frame hairline
    final framePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..color = textColor.withValues(alpha: isLight ? 0.06 : 0.08);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(8, 8, w - 16, h - 16),
        const Radius.circular(14),
      ),
      framePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _LyricsCardBackdropPainter oldDelegate) {
    return oldDelegate.accentColor != accentColor ||
        oldDelegate.isLight != isLight ||
        oldDelegate.textColor != textColor ||
        oldDelegate.subTextColor != subTextColor;
  }
}

class _LyricsCardWaveStripPainter extends CustomPainter {
  final Color color;

  const _LyricsCardWaveStripPainter({required this.color});

  static const List<double> _bars = [
    0.32, 0.64, 0.48, 0.92, 0.70, 1.0, 0.58, 0.80, 0.42, 0.72, 0.36, 0.54,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;
    const gap = 2.4;
    final barW = ((size.width - gap * (_bars.length - 1)) / _bars.length)
        .clamp(1.6, 3.2);
    for (var i = 0; i < _bars.length; i++) {
      final bh = (size.height * _bars[i]).clamp(3.0, size.height);
      final y = (size.height - bh) / 2;
      paint.color = color.withValues(alpha: i % 3 == 0 ? 0.62 : 0.34);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * (barW + gap), y, barW, bh),
          const Radius.circular(999),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LyricsCardWaveStripPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}
