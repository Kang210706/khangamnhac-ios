import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/music_models.dart';
import '../../providers/app_state.dart';
import '../../services/hive_cache_service.dart';
import '../../services/lyrics_service.dart';
import '../../widgets/lyrics_card_sheet.dart';
import '../../widgets/track_widgets.dart';

/// Inline synced lyrics card extracted from `now_playing_screen.dart`.
/// Persists per-track lyric sync offset (`-15s..+15s`) in Hive.
class InlineSyncedLyricsCard extends ConsumerStatefulWidget {
  final Color accentColor;
  final VoidCallback onExpand;

  const InlineSyncedLyricsCard({
    super.key,
    required this.accentColor,
    required this.onExpand,
  });

  @override
  ConsumerState<InlineSyncedLyricsCard> createState() =>
      _InlineSyncedLyricsCardState();
}

class _InlineSyncedLyricsCardState
    extends ConsumerState<InlineSyncedLyricsCard> {
  final ScrollController _scrollController = ScrollController();
  bool _userScrolling = false;
  Timer? _resumeTimer;
  int _lastActiveIdx = -1;
  int _lyricOffsetMs = 0;
  String? _loadedOffsetTrackId;
  bool _showTranslation = true;
  bool _showRomanization = false;
  LyricsTranslationBundle? _translationBundle;
  String? _translationKey;

  @override
  void initState() {
    super.initState();
    unawaited(_loadBilingualPrefs());
  }

  Future<void> _loadBilingualPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _showTranslation = prefs.getBool('khang_lyrics_bilingual_v1') ?? true;
        _showRomanization = prefs.getBool('khang_lyrics_roman_v1') ?? false;
      });
    } catch (_) {}
  }

  Future<void> _toggleTranslation() async {
    HapticFeedback.selectionClick();
    final next = !_showTranslation;
    setState(() => _showTranslation = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('khang_lyrics_bilingual_v1', next);
    } catch (_) {}
  }

  Future<void> _toggleRomanization() async {
    HapticFeedback.selectionClick();
    final next = !_showRomanization;
    setState(() => _showRomanization = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('khang_lyrics_roman_v1', next);
    } catch (_) {}
  }

  void _ensureTranslation(Track? track, List<LyricLine> lines) {
    if (track == null ||
        lines.isEmpty ||
        (!_showTranslation && !_showRomanization)) {
      return;
    }
    final key = '${track.id}::${lines.length}';
    if (_translationKey == key) return;
    _translationKey = key;
    final rawLines = lines.map((l) => l.text).toList();
    unawaited(
      LyricsService.fetchLyricsTranslation(track.id, rawLines).then((bundle) {
        if (mounted && _translationKey == key && bundle != null) {
          setState(() => _translationBundle = bundle);
        }
      }),
    );
  }

  @override
  void dispose() {
    _resumeTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _syncOffsetForTrack(String? trackId) {
    if (trackId == null || trackId == _loadedOffsetTrackId) return;
    _loadedOffsetTrackId = trackId;
    _lyricOffsetMs = HiveCacheService.getLyricOffsetMs(trackId);
    _lastActiveIdx = -1;
    _translationBundle = null;
    _translationKey = null;
  }

  void _updateOffset(String? trackId, int nextOffset) {
    final clamped = nextOffset.clamp(-15000, 15000);
    setState(() => _lyricOffsetMs = clamped);
    if (trackId != null && trackId.isNotEmpty) {
      unawaited(HiveCacheService.saveLyricOffsetMs(trackId, clamped));
    }
  }

  void _scrollToActive(int idx) {
    if (_userScrolling || !_scrollController.hasClients || idx < 0) return;
    final target = (idx * 40.0 - 96.0).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    _scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final lowEndMode = ref.watch(
      appStateProvider.select((s) => s.lowEndMode),
    );
    final isLoading = ref.watch(
      appStateProvider.select((s) => s.isLoadingLyrics),
    );
    final lyrics = ref.watch(
      appStateProvider.select((s) => s.currentLyrics),
    );
    final track = ref.watch(currentTrackProvider);
    _syncOffsetForTrack(track?.id);
    _ensureTranslation(track, lyrics.synced);
    final hasRom = _translationBundle?.hasRomanization ?? false;

    final cardLines = extractLyricCardLines(lyrics);
    final pos = ref.watch(positionProvider).valueOrNull ?? Duration.zero;
    final activeIdx = lyrics.synced.isNotEmpty
        ? LyricsService.findActiveLineIndex(
            lyrics.synced,
            pos,
            offsetMs: _lyricOffsetMs,
          )
        : -1;

    if (activeIdx != _lastActiveIdx && activeIdx >= 0) {
      _lastActiveIdx = activeIdx;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToActive(activeIdx);
      });
    }

    final tintedBg = Color.lerp(
      const Color(0xFF0E1015),
      widget.accentColor,
      0.16,
    )!;

    Widget buildLyricsList() {
      return SizedBox(
        height: 268,
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n is ScrollStartNotification && n.dragDetails != null) {
              _userScrolling = true;
              _resumeTimer?.cancel();
            } else if (n is ScrollEndNotification && _userScrolling) {
              _resumeTimer?.cancel();
              _resumeTimer = Timer(const Duration(seconds: 3), () {
                _userScrolling = false;
              });
            }
            return false;
          },
          child: ListView.builder(
            controller: _scrollController,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(vertical: 12),
            itemCount: lyrics.synced.length,
            itemBuilder: (_, idx) {
              final line = lyrics.synced[idx];
              final isCurrent = idx == activeIdx;
              final isPast = idx < activeIdx;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  ref.read(appStateProvider).seekTo(line.timestamp);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      AnimatedContainer(
                        duration: Duration(milliseconds: lowEndMode ? 80 : 200),
                        width: isCurrent ? 3.5 : 0,
                        height: isCurrent ? 20 : 0,
                        margin: EdgeInsets.only(right: isCurrent ? 10 : 0),
                        decoration: BoxDecoration(
                          color: widget.accentColor,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AnimatedDefaultTextStyle(
                              duration:
                                  Duration(milliseconds: lowEndMode ? 80 : 220),
                              style: TextStyle(
                                fontSize: isCurrent ? 20 : 15,
                                height: 1.38,
                                letterSpacing: isCurrent ? -0.2 : 0.0,
                                fontWeight: isCurrent
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                color: isCurrent
                                    ? Colors.white
                                    : (isPast
                                        ? Colors.white.withValues(alpha: 0.36)
                                        : Colors.white.withValues(alpha: 0.66)),
                              ),
                              child: Text(line.text),
                            ),
                            if (_showRomanization &&
                                _translationBundle != null &&
                                idx < _translationBundle!.romanizedLines.length &&
                                _translationBundle!.romanizedLines[idx]
                                    .trim()
                                    .isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  _translationBundle!.romanizedLines[idx],
                                  style: TextStyle(
                                    fontSize: isCurrent ? 12 : 11,
                                    fontStyle: FontStyle.italic,
                                    color: Colors.white.withValues(
                                      alpha: isCurrent ? 0.62 : 0.36,
                                    ),
                                  ),
                                ),
                              ),
                            if (_showTranslation &&
                                _translationBundle != null &&
                                idx <
                                    _translationBundle!.translatedLines.length &&
                                _translationBundle!.translatedLines[idx]
                                    .trim()
                                    .isNotEmpty &&
                                _translationBundle!.translatedLines[idx]
                                        .trim()
                                        .toLowerCase() !=
                                    line.text.trim().toLowerCase())
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  _translationBundle!.translatedLines[idx],
                                  style: TextStyle(
                                    fontSize: isCurrent ? 13.5 : 12,
                                    fontWeight: FontWeight.w500,
                                    color: Colors.white.withValues(
                                      alpha: isCurrent ? 0.78 : 0.44,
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
            },
          ),
        ),
      );
    }

    return RepaintBoundary(
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              tintedBg.withValues(alpha: 0.94),
              const Color(0xFF0C0E13).withValues(alpha: 0.94),
            ],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.16),
            width: 0.8,
          ),
          boxShadow: lowEndMode
              ? null
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.26),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
        ),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InlineLyricsCardHeader(
              accentColor: widget.accentColor,
              isSynced: lyrics.synced.isNotEmpty,
              onOpenLyricsCard:
                  (!isLoading && track != null && cardLines.isNotEmpty)
                      ? () => showLyricsCardSheet(
                            context,
                            lines: cardLines,
                            initialActiveIndex: activeIdx,
                            title: track.title,
                            artist: track.artist,
                            artworkUrl: track.artworkUrl,
                            accentColor: widget.accentColor,
                          )
                      : null,
              onExpand: widget.onExpand,
            ),
            if (lyrics.synced.isNotEmpty) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Text(
                      'Đồng bộ:',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.56),
                      ),
                    ),
                    const SizedBox(width: 6),
                    _LyricOffsetChip(
                      label: '-0.5s',
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _updateOffset(track?.id, _lyricOffsetMs - 500);
                      },
                    ),
                    const SizedBox(width: 4),
                    _LyricOffsetChip(
                      label: _lyricOffsetMs == 0
                          ? '0.0s'
                          : '${_lyricOffsetMs > 0 ? '+' : ''}${(_lyricOffsetMs / 1000).toStringAsFixed(1)}s',
                      highlighted: _lyricOffsetMs != 0,
                      accent: widget.accentColor,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _updateOffset(track?.id, 0);
                      },
                    ),
                    const SizedBox(width: 4),
                    _LyricOffsetChip(
                      label: '+0.5s',
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _updateOffset(track?.id, _lyricOffsetMs + 500);
                      },
                    ),
                    const SizedBox(width: 8),
                    _LyricOffsetChip(
                      label: 'Song ngữ',
                      highlighted: _showTranslation,
                      accent: widget.accentColor,
                      onTap: _toggleTranslation,
                    ),
                    if (hasRom) ...[
                      const SizedBox(width: 4),
                      _LyricOffsetChip(
                        label: 'Rom',
                        highlighted: _showRomanization,
                        accent: widget.accentColor,
                        onTap: _toggleRomanization,
                      ),
                    ],
                    if (track != null) ...[
                      const SizedBox(width: 4),
                      _LyricOffsetChip(
                        label: lyrics.isCustom ? 'Sửa lời*' : 'Sửa lời',
                        highlighted: lyrics.isCustom,
                        accent: widget.accentColor,
                        onTap: () => showCustomLyricsDialog(
                          context,
                          ref.read(appStateProvider),
                          track,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),
            if (isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white70,
                    ),
                  ),
                ),
              )
            else if (lyrics.synced.isNotEmpty)
              lowEndMode
                  ? buildLyricsList()
                  : ShaderMask(
                      shaderCallback: (bounds) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.white,
                          Colors.white,
                          Colors.transparent,
                        ],
                        stops: [0.0, 0.08, 0.88, 1.0],
                      ).createShader(bounds),
                      blendMode: BlendMode.dstIn,
                      child: buildLyricsList(),
                    )
            else if (lyrics.plain != null && lyrics.plain!.trim().isNotEmpty)
              SizedBox(
                height: 220,
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Text(
                    lyrics.plain!,
                    style: TextStyle(
                      fontSize: 15.5,
                      height: 1.6,
                      fontWeight: FontWeight.w500,
                      color: Colors.white.withValues(alpha: 0.88),
                    ),
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Chưa có lời bài hát cho ca khúc này.',
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.white.withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                    if (track != null)
                      _LyricOffsetChip(
                        label: '+ Thêm lời',
                        highlighted: true,
                        accent: widget.accentColor,
                        onTap: () => showCustomLyricsDialog(
                          context,
                          ref.read(appStateProvider),
                          track,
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
}

class InlineLyricsCardHeader extends StatelessWidget {
  final Color accentColor;
  final bool isSynced;
  final VoidCallback? onOpenLyricsCard;
  final VoidCallback onExpand;

  const InlineLyricsCardHeader({
    super.key,
    required this.accentColor,
    required this.isSynced,
    this.onOpenLyricsCard,
    required this.onExpand,
  });

  @override
  Widget build(BuildContext context) {
    final leftGroup = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.lyrics_rounded,
          key: const Key('lyrics_section_icon'),
          size: 16,
          color: accentColor,
        ),
        const SizedBox(width: 7),
        const Text(
          'LỜI BÀI HÁT',
          style: TextStyle(
            fontSize: 12.5,
            letterSpacing: 1.0,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        if (isSynced) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              'ĐỒNG BỘ',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
                color: accentColor,
              ),
            ),
          ),
        ],
      ],
    );

    final expandButton = GestureDetector(
      onTap: onExpand,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.11),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.14),
            width: 0.6,
          ),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              CupertinoIcons.arrow_up_left_arrow_down_right,
              size: 12,
              color: Colors.white,
            ),
            SizedBox(width: 4),
            Text(
              'Mở rộng',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );

    if (onOpenLyricsCard == null) {
      return Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: leftGroup,
              ),
            ),
          ),
          const SizedBox(width: 8),
          expandButton,
        ],
      );
    }

    return Row(
      children: [
        Expanded(
          flex: 46,
          child: Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: leftGroup,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          flex: 54,
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    key: const Key('inline_lyrics_card_button'),
                    onTap: onOpenLyricsCard,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.11),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                          width: 0.6,
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.photo_on_rectangle,
                            size: 12,
                            color: Colors.white,
                          ),
                          SizedBox(width: 4),
                          Text(
                            'Thẻ lyrics',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  expandButton,
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _LyricOffsetChip extends StatelessWidget {
  final String label;
  final bool highlighted;
  final Color? accent;
  final VoidCallback onTap;

  const _LyricOffsetChip({
    required this.label,
    this.highlighted = false,
    this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = accent ?? const Color(0xFFFA2D48);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: highlighted
              ? c.withValues(alpha: 0.22)
              : Colors.white.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: highlighted
                ? c.withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.12),
            width: 0.6,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: highlighted ? c : Colors.white70,
          ),
        ),
      ),
    );
  }
}
