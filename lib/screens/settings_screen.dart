import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../services/app_update_service.dart';
import '../services/dsp_service.dart';
import '../services/encrypted_smart_cache_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/glass_components.dart';
import '../widgets/khang_logo.dart';
import '../widgets/sleep_timer_sheet.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  List<(String id, String label, IconData icon)> get _tabs => [
        ('general', tr('Chung', 'General'), CupertinoIcons.slider_horizontal_3),
        ('audio', tr('Âm thanh & Hiệu ứng', 'Audio & Effects'), CupertinoIcons.waveform),
        ('network', tr('Mạng', 'Network'), CupertinoIcons.wifi),
        ('storage', tr('Lưu trữ', 'Storage'), CupertinoIcons.tray_full),
        ('about', tr('Giới thiệu', 'About'), CupertinoIcons.info_circle),
      ];

  static const List<int> _crossfadePresets = [0, 3, 5, 8, 10];

  String _activeTab = 'general';
  final ScrollController _scrollController = ScrollController();
  final Map<String, GlobalKey> _sectionKeys = {
    'general': GlobalKey(),
    'audio': GlobalKey(),
    'network': GlobalKey(),
    'storage': GlobalKey(),
    'about': GlobalKey(),
  };
  double _cacheSizeMb = 0.0;
  bool _loadingCache = true;
  bool _clearingCache = false;
  bool _testingNet = false;
  ({bool ok, String message})? _netTestResult;
  bool _checkingUpdate = false;
  String? _updateStatusMessage;

  @override
  void initState() {
    super.initState();
    _refreshCacheSize();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToSection(String id) {
    setState(() => _activeTab = id);
    final ctx = _sectionKeys[id]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        alignment: 0.02,
      );
    }
  }

  Future<void> _refreshCacheSize() async {
    try {
      final tempDir = await getTemporaryDirectory();
      final dirs = [
        Directory('${tempDir.path}/audio_cache'),
        Directory('${tempDir.path}/head_cache'),
        Directory('${tempDir.path}/smart_enc_cache'),
      ];
      int totalBytes = 0;
      for (final dir in dirs) {
        if (await dir.exists()) {
          await for (final entity in dir.list(recursive: true, followLinks: false)) {
            if (entity is File) {
              try {
                totalBytes += await entity.length();
              } catch (_) {}
            }
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _cacheSizeMb = totalBytes / (1024 * 1024);
        _loadingCache = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingCache = false);
    }
  }

  Future<void> _clearCache() async {
    if (_clearingCache) return;
    HapticFeedback.mediumImpact();
    setState(() => _clearingCache = true);
    try {
      final tempDir = await getTemporaryDirectory();
      final dirs = [
        Directory('${tempDir.path}/audio_cache'),
        Directory('${tempDir.path}/head_cache'),
        Directory('${tempDir.path}/smart_enc_cache'),
      ];
      for (final dir in dirs) {
        if (await dir.exists()) {
          await for (final entity in dir.list(followLinks: false)) {
            try {
              await entity.delete(recursive: true);
            } catch (_) {}
          }
        }
      }
      await EncryptedSmartCacheService.instance.clearAll();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    await _refreshCacheSize();
    if (!mounted) return;
    setState(() => _clearingCache = false);
    ref.read(appStateProvider).showNotice(
          tr('Đã dọn sạch bộ nhớ đệm', 'Cleared temporary cache'),
        );
  }

  Future<void> _checkUpdateManually() async {
    if (_checkingUpdate) return;
    HapticFeedback.lightImpact();
    setState(() {
      _checkingUpdate = true;
      _updateStatusMessage = null;
    });
    final res = await AppUpdateService.instance.checkForUpdateDetailed(
      respectSkipped: false,
    );
    if (!mounted) return;
    setState(() {
      _checkingUpdate = false;
      if (res.error != null) {
        _updateStatusMessage = res.error;
      } else if (res.update == null) {
        _updateStatusMessage = tr(
          'Bạn đang dùng phiên bản mới nhất (v${AppUpdateService.currentVersion})',
          'You are on the latest version (v${AppUpdateService.currentVersion})',
        );
      } else {
        _updateStatusMessage = tr(
          'Đã tìm thấy bản mới v${res.update!.version}',
          'New update found: v${res.update!.version}',
        );
      }
    });
    if (res.update != null && mounted) {
      await AppUpdateService.showUpdateDialog(context, res.update!);
    }
  }

  Future<void> _testNetwork() async {
    if (_testingNet) return;
    HapticFeedback.lightImpact();
    setState(() {
      _testingNet = true;
      _netTestResult = null;
    });
    try {
      final sw = Stopwatch()..start();
      final res = await InternetAddress.lookup('music.youtube.com')
          .timeout(const Duration(seconds: 4));
      sw.stop();
      if (!mounted) return;
      setState(() {
        _testingNet = false;
        _netTestResult = res.isNotEmpty
            ? (
                ok: true,
                message: tr(
                  'Kết nối YouTube Music ổn định (${sw.elapsedMilliseconds}ms)',
                  'YouTube Music connection stable (${sw.elapsedMilliseconds}ms)',
                ),
              )
            : (
                ok: false,
                message: tr(
                  'Không phân giải được máy chủ nhạc',
                  'Could not resolve music server',
                ),
              );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _testingNet = false;
        _netTestResult = (
          ok: false,
          message: tr(
            'Mạng yếu hoặc bị chặn — hãy bật Luồng phát dự phòng',
            'Weak or blocked network — enable Backup Stream',
          ),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);

    return Scaffold(
      backgroundColor: p.canvas,
      body: SafeArea(
        bottom: false,
        child: ResponsiveCenter(
          maxWidth: 820,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
                child: Row(
                  children: [
                    const KhangLogo(size: 28),
                    const SizedBox(width: 10),
                    Text(
                      tr('Cài đặt', 'Settings'),
                      style: AppleTypography.largeTitle(p.textPrimary),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 38,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  itemCount: _tabs.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final tab = _tabs[idx];
                    final selected = _activeTab == tab.$1;
                    return GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _scrollToSection(tab.$1);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: selected ? p.chipActiveBg : p.card,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: selected ? p.chipActiveBg : p.border,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              tab.$3,
                              size: 15,
                              color: selected ? p.chipActiveFg : p.textSecondary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              tab.$2,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: selected
                                    ? p.chipActiveFg
                                    : p.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),
              Expanded(
                child: SingleChildScrollView(
                  controller: _scrollController,
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 150),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final tab in _tabs) ...[
                        Padding(
                          key: _sectionKeys[tab.$1],
                          padding: EdgeInsets.only(
                            top: tab.$1 == 'general' ? 4 : 20,
                            bottom: 10,
                            left: 4,
                          ),
                          child: Row(
                            children: [
                              Icon(tab.$3, size: 16, color: p.accent),
                              const SizedBox(width: 8),
                              Text(
                                tab.$2.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.9,
                                  color: p.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        ..._buildTabBodyForSection(context, state, tab.$1),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTabBodyForSection(
    BuildContext context,
    AppState state,
    String sectionId,
  ) {
    final p = context.palette;
    switch (sectionId) {
      case 'audio':
        final dsp = state.dspConfig;
        return [
          _DesktopCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(CupertinoIcons.waveform_path_ecg,
                        size: 18, color: p.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tr('Bộ xử lý âm thanh', 'Audio Effects Processor'),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    if (dsp.hasAnyActive)
                      GestureDetector(
                        onTap: state.resetDsp,
                        child: Text(
                          tr('Đặt lại', 'Reset'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: p.accent,
                          ),
                        ),
                      ),
                  ],
                ),
                Divider(color: p.border, height: 22),
                if (Platform.isAndroid || Platform.isIOS) ...[
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: ((DspService.instance.activeSessionId != null &&
                                  DspService.instance.activeSessionId! > 0) ||
                              DspService.instance.lastStatus?['ok'] == true)
                          ? p.accent.withValues(alpha: 0.12)
                          : p.card,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: ((DspService.instance.activeSessionId != null &&
                                    DspService.instance.activeSessionId! > 0) ||
                                DspService.instance.lastStatus?['ok'] == true)
                            ? p.accent.withValues(alpha: 0.35)
                            : p.border,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.graphic_eq_rounded,
                          size: 16,
                          color: ((DspService.instance.activeSessionId != null &&
                                      DspService.instance.activeSessionId! > 0) ||
                                  DspService.instance.lastStatus?['ok'] == true)
                              ? p.accent
                              : p.textSecondary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            ((DspService.instance.activeSessionId != null &&
                                        DspService.instance.activeSessionId! > 0) ||
                                    DspService.instance.lastStatus?['ok'] == true)
                                ? '${tr('Bộ xử lý âm thanh đang hoạt động', 'Audio processor active')}'
                                    '${DspService.instance.lastStatus?['reverbActive'] == true ? tr(' · Vang bật', ' · Reverb on') : ''}'
                                    '${(DspService.instance.lastStatus?['dpActive'] == true || DspService.instance.lastStatus?['eqActive'] == true) ? tr(' · Cân bằng âm', ' · EQ on') : ''}'
                                : tr(
                                    'Phát 1 bài hát để áp dụng hiệu ứng âm thanh trực tiếp',
                                    'Play a track to apply real-time audio effects',
                                  ),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: p.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                _DesktopToggleTile(
                  icon: Icons.equalizer_rounded,
                  title: tr('Bộ cân bằng 10 dải tần', '10-Band Equalizer'),
                  subtitle: dsp.eqEnabled
                      ? '${tr('Chế độ', 'Preset')}: ${dsp.eqPreset}'
                      : tr(
                          'Chỉnh dải tần 32Hz – 16KHz theo gu nghe',
                          'Adjust 32Hz – 16KHz frequencies to your taste',
                        ),
                  value: dsp.eqEnabled,
                  onChanged: state.setEqEnabled,
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 34,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    itemCount: DspService.eqPresets.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, idx) {
                      final name = DspService.eqPresets.keys.elementAt(idx);
                      final selected = dsp.eqEnabled && dsp.eqPreset == name;
                      return InteractiveFilterChip(
                        label: name,
                        selected: selected,
                        onTap: () => state.setEqPreset(name),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  height: 170,
                  padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
                  decoration: BoxDecoration(
                    color: p.isLight
                        ? Colors.black.withValues(alpha: 0.03)
                        : const Color(0xFF0A0D14),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: dsp.eqEnabled
                          ? p.accent.withValues(alpha: 0.28)
                          : p.border,
                    ),
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned(
                        left: 6,
                        right: 6,
                        child: Container(
                          height: 1,
                          color: p.textSecondary.withValues(alpha: 0.14),
                        ),
                      ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: List.generate(10, (i) {
                          final val = dsp.eqBands[i];
                          return Expanded(
                            child: Column(
                              children: [
                                Text(
                                  '${val >= 0 ? '+' : ''}${val.round()}',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    color: dsp.eqEnabled
                                        ? p.accent
                                        : p.textSecondary,
                                  ),
                                ),
                                Expanded(
                                  child: RotatedBox(
                                    quarterTurns: 3,
                                    child: SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: 3,
                                        thumbShape: const RoundSliderThumbShape(
                                            enabledThumbRadius: 6),
                                        overlayShape:
                                            const RoundSliderOverlayShape(
                                                overlayRadius: 12),
                                      ),
                                      child: Slider(
                                        value: val,
                                        min: -12,
                                        max: 12,
                                        activeColor: dsp.eqEnabled
                                            ? p.accent
                                            : p.textSecondary
                                                .withValues(alpha: 0.4),
                                        inactiveColor: p.textSecondary
                                            .withValues(alpha: 0.2),
                                        onChanged: (v) =>
                                            state.setEqBand(i, v),
                                      ),
                                    ),
                                  ),
                                ),
                                Text(
                                  DspService.eqLabels[i],
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: p.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                      ),
                    ],
                  ),
                ),
                Divider(color: p.border, height: 22),
                _DesktopToggleTile(
                  icon: CupertinoIcons.sparkles,
                  title: tr('Hiệu ứng vang', 'Reverb Effect'),
                  subtitle: tr(
                    'Tạo chiều sâu không gian phòng nghe và sân khấu',
                    'Add room and concert hall acoustic depth',
                  ),
                  value: dsp.reverbEnabled,
                  onChanged: state.setReverbEnabled,
                ),
                if (dsp.reverbEnabled) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ('room', tr('Phòng nhỏ', 'Small Room')),
                      ('hall', tr('Hội trường', 'Concert Hall')),
                      ('plate', tr('Phòng thu', 'Plate Studio')),
                    ].map((entry) {
                      return InteractiveFilterChip(
                        label: entry.$2,
                        selected: dsp.reverbMode == entry.$1,
                        onTap: () => state.setReverbMode(entry.$1),
                      );
                    }).toList(),
                  ),
                ],
                Divider(color: p.border, height: 22),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      tr('Tăng âm trầm', 'Bass Boost'),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    Text(
                      '${(dsp.bassBoost / 10).round()}%',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: p.accent,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: dsp.bassBoost.toDouble(),
                  min: 0,
                  max: 1000,
                  divisions: 20,
                  activeColor: p.accent,
                  inactiveColor: p.textSecondary.withValues(alpha: 0.2),
                  onChanged: (v) => state.setBassBoost(v.round()),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      tr('Khuếch đại âm lượng', 'Loudness Gain'),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    Text(
                      '+${(dsp.loudnessGainMb / 100).toStringAsFixed(1)} dB',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: p.accent,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: dsp.loudnessGainMb.toDouble(),
                  min: 0,
                  max: 600,
                  divisions: 12,
                  activeColor: p.accent,
                  inactiveColor: p.textSecondary.withValues(alpha: 0.2),
                  onChanged: (v) => state.setLoudnessGain(v.round()),
                ),
                Divider(color: p.border, height: 18),
                _DesktopToggleTile(
                  icon: CupertinoIcons.headphones,
                  title: tr('Âm thanh không gian 8D', '8D Spatial Audio'),
                  subtitle: tr(
                    'Mở rộng âm trường vòm nổi khối khi đeo tai nghe',
                    '360-degree immersive stereo panning for headphones',
                  ),
                  value: dsp.audio8DEnabled,
                  onChanged: state.setAudio8DEnabled,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _DesktopCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DesktopToggleTile(
                  icon: CupertinoIcons.arrow_right_arrow_left,
                  title: tr('Chuyển nhạc mượt mà', 'Crossfade'),
                  subtitle: tr(
                    'Hòa âm chồng lấp cuối bài và đầu bài kế tiếp',
                    'Smoothly blend the end of a track into the next',
                  ),
                  value: state.crossfadeEnabled,
                  onChanged: state.setCrossfadeEnabled,
                ),
                if (state.crossfadeEnabled) ...[
                  Divider(color: p.border, height: 22),
                  Text(
                    tr('Thời lượng chuyển tiếp', 'Crossfade Duration'),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: p.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _crossfadePresets.map((sec) {
                      final active = state.crossfadeDuration == sec;
                      return InteractiveFilterChip(
                        label: sec == 0 ? tr('Tắt', 'Off') : '${sec}s',
                        selected: active,
                        onTap: () => state.setCrossfadeDuration(sec),
                      );
                    }).toList(),
                  ),
                ],
                Divider(color: p.border, height: 22),
                _DesktopNavTile(
                  icon: CupertinoIcons.moon_zzz_fill,
                  title: tr('Hẹn giờ tắt nhạc', 'Sleep Timer'),
                  subtitle: state.sleepTimerState.isActive
                      ? '${tr('Đang đếm ngược', 'Countdown')}: ${state.sleepTimerState.formattedLabel}'
                      : tr(
                          'Tự động nhỏ dần âm lượng và tạm dừng nhạc',
                          'Gradually fade out and pause playback',
                        ),
                  trailing: state.sleepTimerState.isActive
                      ? state.sleepTimerState.formattedLabel
                      : tr('Tắt', 'Off'),
                  highlightTrailing: state.sleepTimerState.isActive,
                  onTap: () => showSleepTimerSheet(context),
                ),
                Divider(color: p.border, height: 22),
                _DesktopToggleTile(
                  icon: CupertinoIcons.volume_up,
                  title: tr('Cân bằng âm lượng', 'Normalize Volume'),
                  subtitle: tr(
                    'Giữ mức âm lượng đồng đều giữa các bài hát',
                    'Keep volume consistent across all tracks',
                  ),
                  value: state.normalizeVolume,
                  onChanged: state.setNormalizeVolume,
                ),
                Divider(color: p.border, height: 22),
                _DesktopToggleTile(
                  icon: CupertinoIcons.infinite,
                  title: tr('Tự động gợi ý vô tận', 'Infinite Autoplay'),
                  subtitle: tr(
                    'Tự thêm bài hợp gu khi gần hết danh sách chờ',
                    'Automatically queue similar tracks when queue runs low',
                  ),
                  value: state.autoplayRadioEnabled,
                  onChanged: state.setAutoplayRadioEnabled,
                ),
                Divider(color: p.border, height: 22),
                _DesktopToggleTile(
                  icon: CupertinoIcons.forward_end_alt_fill,
                  title: tr('Tự động bỏ qua đoạn dạo', 'Skip Intro & Non-Music'),
                  subtitle: tr(
                    'Nhảy qua đoạn mở đầu và thoại không phải nhạc',
                    'Skip non-music intros and spoken segments',
                  ),
                  value: state.skipSponsorIntroEnabled,
                  onChanged: state.setSkipSponsorIntroEnabled,
                ),
              ],
            ),
          ),
        ];

      case 'network':
        return [
          _DesktopCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DesktopToggleTile(
                  icon: CupertinoIcons.shield_lefthalf_fill,
                  title: tr('Luồng phát dự phòng', 'Backup Stream'),
                  subtitle: tr(
                    'Tự chuyển sang nguồn khác khi luồng chính bị giới hạn',
                    'Automatically switch sources when the primary stream fails',
                  ),
                  value: state.backupStreamEnabled,
                  onChanged: state.setBackupStreamEnabled,
                ),
                Divider(color: p.border, height: 24),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.textPrimary,
                      backgroundColor: p.panel,
                      side: BorderSide(color: p.border),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: _testingNet ? null : _testNetwork,
                    icon: _testingNet
                        ? const CupertinoActivityIndicator(radius: 9)
                        : Icon(CupertinoIcons.wifi, size: 17, color: p.accent),
                    label: Text(
                      _testingNet
                          ? tr('Đang kiểm tra kết nối...', 'Testing connection...')
                          : tr('Kiểm tra kết nối máy chủ nhạc', 'Test Music Server Connection'),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                if (_netTestResult != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: (_netTestResult!.ok
                              ? const Color(0xFF10B981)
                              : const Color(0xFFFF453A))
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: (_netTestResult!.ok
                                ? const Color(0xFF10B981)
                                : const Color(0xFFFF453A))
                            .withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      _netTestResult!.message,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: _netTestResult!.ok
                            ? const Color(0xFF34D399)
                            : const Color(0xFFFF453A),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ];

      case 'storage':
        final dlBytes =
            state.downloads.fold<int>(0, (sum, d) => sum + d.fileSize);
        final dlMb = (dlBytes / (1024 * 1024)).toStringAsFixed(1);
        return [
          _DesktopCard(
            child: Column(
              children: [
                _DesktopInfoTile(
                  icon: CupertinoIcons.arrow_down_circle_fill,
                  title: tr('Nhạc đã tải ngoại tuyến', 'Offline Downloads'),
                  value:
                      '${state.downloads.length} ${tr('bài', 'tracks')} ($dlMb MB)',
                ),
                Divider(color: p.border, height: 22),
                _DesktopInfoTile(
                  icon: CupertinoIcons.tray_full,
                  title: tr('Bộ nhớ đệm âm thanh & ảnh', 'Audio & Artwork Cache'),
                  value: _loadingCache
                      ? '...'
                      : '${_cacheSizeMb.toStringAsFixed(1)} MB',
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFFF453A),
                      backgroundColor:
                          const Color(0xFFFF453A).withValues(alpha: 0.10),
                      side: BorderSide(
                        color: const Color(0xFFFF453A).withValues(alpha: 0.3),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: _clearingCache ? null : _clearCache,
                    icon: const Icon(CupertinoIcons.trash, size: 16),
                    label: Text(
                      _clearingCache
                          ? tr('Đang dọn dẹp...', 'Clearing...')
                          : tr('Xóa bộ nhớ đệm tạm thời', 'Clear Temporary Cache'),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ];

      case 'about':
        return [
          _DesktopCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const KhangBrandWordmark(logoSize: 40, fontSize: 22),
                const SizedBox(height: 14),
                _DesktopInfoTile(
                  icon: CupertinoIcons.tag_fill,
                  title: tr('Phiên bản', 'Version'),
                  value:
                      'v${AppUpdateService.currentVersion} (${AppUpdateService.currentBuildNumber})',
                ),
                Divider(color: p.border, height: 22),
                _DesktopInfoTile(
                  icon: CupertinoIcons.mail_solid,
                  title: tr('Liên hệ hỗ trợ', 'Support Email'),
                  value: 'khang.nguyen.eng@gmail.com',
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.textPrimary,
                      backgroundColor: p.panel,
                      side: BorderSide(color: p.border),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: _checkingUpdate ? null : _checkUpdateManually,
                    icon: _checkingUpdate
                        ? const CupertinoActivityIndicator(radius: 9)
                        : Icon(
                            CupertinoIcons.arrow_down_circle_fill,
                            size: 17,
                            color: p.accent,
                          ),
                    label: Text(
                      _checkingUpdate
                          ? tr('Đang kiểm tra...', 'Checking...')
                          : tr('Kiểm tra cập nhật', 'Check for updates'),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                if (_updateStatusMessage != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _updateStatusMessage!,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: p.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.textPrimary,
                      backgroundColor: p.panel,
                      side: BorderSide(color: p.border),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () async {
                      if (Platform.isIOS) {
                        await AppUpdateService.instance.openAltStoreSource();
                      } else {
                        await Clipboard.setData(
                          const ClipboardData(
                            text: AppUpdateService.altStoreSourceUrl,
                          ),
                        );
                        ref.read(appStateProvider).showNotice(
                              tr(
                                'Đã sao chép liên kết nguồn AltStore/SideStore',
                                'Copied AltStore/SideStore source URL',
                              ),
                            );
                      }
                    },
                    icon: Icon(
                      CupertinoIcons.link,
                      size: 16,
                      color: p.accent,
                    ),
                    label: Text(
                      tr(
                        'Thêm nguồn AltStore / SideStore',
                        'Add AltStore / SideStore Source',
                      ),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ];

      case 'general':
      default:
        return [
          _DesktopCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _AccountDesktopRow(
                  state: state,
                  onOpenAuth: () => _showAuthSheet(context),
                ),
                if (state.authUser != null) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: p.textPrimary,
                            side: BorderSide(color: p.border),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: state.syncStatus == CloudSyncStatus.syncing
                              ? null
                              : () => state.syncWithCloud(),
                          icon: const Icon(
                            CupertinoIcons.arrow_2_circlepath,
                            size: 15,
                          ),
                          label: Text(
                            state.syncStatus == CloudSyncStatus.syncing
                                ? tr('Đang đồng bộ...', 'Syncing...')
                                : tr('Đồng bộ ngay', 'Sync now'),
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFFF453A),
                          side: BorderSide(
                            color:
                                const Color(0xFFFF453A).withValues(alpha: 0.35),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: state.signOut,
                        icon: const Icon(
                          CupertinoIcons.square_arrow_right,
                          size: 15,
                        ),
                        label: Text(
                          tr('Đăng xuất', 'Sign out'),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          _DesktopCard(
            child: Column(
              children: [
                Row(
                  children: [
                    Icon(CupertinoIcons.paintbrush_fill,
                        size: 18, color: p.accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        tr('Chủ đề giao diện', 'Appearance'),
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    CupertinoSlidingSegmentedControl<bool>(
                      groupValue: state.isLightTheme,
                      onValueChanged: (val) {
                        if (val != null) {
                          HapticFeedback.selectionClick();
                          state.setTheme(val);
                        }
                      },
                      children: {
                        false: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            tr('Tối', 'Dark'),
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        true: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            tr('Sáng', 'Light'),
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      },
                    ),
                  ],
                ),
                Divider(color: p.border, height: 22),
                Row(
                  children: [
                    Icon(CupertinoIcons.globe, size: 18, color: p.accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        tr('Ngôn ngữ', 'Language'),
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    CupertinoSlidingSegmentedControl<String>(
                      groupValue: state.languageCode,
                      onValueChanged: (val) {
                        if (val != null) {
                          state.setLanguage(val);
                        }
                      },
                      children: const {
                        'vi': Padding(
                          padding: EdgeInsets.symmetric(horizontal: 10),
                          child: Text('Tiếng Việt', style: TextStyle(fontSize: 12.5)),
                        ),
                        'en': Padding(
                          padding: EdgeInsets.symmetric(horizontal: 10),
                          child: Text('English', style: TextStyle(fontSize: 12.5)),
                        ),
                      },
                    ),
                  ],
                ),
                Divider(color: p.border, height: 22),
                _DesktopToggleTile(
                  icon: CupertinoIcons.sparkles,
                  title: tr('Hiệu ứng nền động trình phát', 'Dynamic Player Background'),
                  subtitle: tr(
                    'Chuyển màu nền phát nhạc theo ảnh bìa bài hát',
                    'Match player background colors to track artwork',
                  ),
                  value: state.dynamicPlayerBgEnabled,
                  onChanged: state.setDynamicPlayerBgEnabled,
                ),
                Divider(color: p.border, height: 22),
                _DesktopToggleTile(
                  icon: CupertinoIcons.bolt_circle,
                  title: tr('Máy yếu thì bấm vào đây', 'Low-End Device Mode'),
                  subtitle: '',
                  value: state.lowEndMode,
                  onChanged: state.setLowEndMode,
                ),
              ],
            ),
          ),
        ];
    }
  }

  void _showAuthSheet(BuildContext context) {
    HapticFeedback.lightImpact();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.56),
      builder: (_) => const _AuthModalSheet(),
    );
  }
}

class _DesktopCard extends StatelessWidget {
  final Widget child;

  const _DesktopCard({required this.child});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: p.isLight
              ? [Colors.white, const Color(0xFFF8FAFC)]
              : [const Color(0xFF141822), const Color(0xFF0E1118)],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: p.isLight
              ? Colors.black.withValues(alpha: 0.08)
              : Colors.white.withValues(alpha: 0.09),
          width: 0.9,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: p.isLight ? 0.05 : 0.26),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 1.5,
              margin: const EdgeInsets.symmetric(horizontal: 28),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.transparent,
                    p.accent.withValues(alpha: 0.48),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: child,
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopToggleTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _DesktopToggleTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      children: [
        Icon(icon, size: 18, color: p.accent),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
              if (subtitle.trim().isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12, color: p.textSecondary),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        CupertinoSwitch(
          value: value,
          activeTrackColor: p.accent,
          onChanged: (v) {
            HapticFeedback.selectionClick();
            onChanged(v);
          },
        ),
      ],
    );
  }
}

class _DesktopNavTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String trailing;
  final bool highlightTrailing;
  final VoidCallback onTap;

  const _DesktopNavTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.trailing,
    this.highlightTrailing = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Icon(icon, size: 18, color: p.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: p.textSecondary),
                  ),
                ],
              ),
            ),
            Text(
              trailing,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: highlightTrailing ? p.accent : p.textSecondary,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              CupertinoIcons.chevron_forward,
              size: 15,
              color: p.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopInfoTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String value;

  const _DesktopInfoTile({
    required this.icon,
    required this.title,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      children: [
        Icon(icon, size: 18, color: p.accent),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
            ),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 13.5,
            color: p.textSecondary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _AccountDesktopRow extends StatelessWidget {
  final AppState state;
  final VoidCallback onOpenAuth;

  const _AccountDesktopRow({
    required this.state,
    required this.onOpenAuth,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final user = state.authUser;
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: p.panel,
            border: Border.all(color: p.border),
          ),
          child: Center(
            child: user != null
                ? Text(
                    user.displayName.isNotEmpty
                        ? user.displayName[0].toUpperCase()
                        : 'K',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: p.accent,
                    ),
                  )
                : Icon(
                    CupertinoIcons.person_fill,
                    size: 20,
                    color: p.textSecondary,
                  ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                user != null ? user.displayName : 'Tài khoản Khang Cloud',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              Text(
                user != null
                    ? user.email
                    : 'Đăng nhập để đồng bộ thư viện với Desktop',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: p.textSecondary),
              ),
            ],
          ),
        ),
        if (user == null)
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: p.chipActiveBg,
              foregroundColor: p.chipActiveFg,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: onOpenAuth,
            child: const Text(
              'Đăng nhập',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    );
  }
}

class _AuthModalSheet extends ConsumerStatefulWidget {
  const _AuthModalSheet();

  @override
  ConsumerState<_AuthModalSheet> createState() => _AuthModalSheetState();
}

class _AuthModalSheetState extends ConsumerState<_AuthModalSheet> {
  bool _isSignUp = false;
  bool _submitting = false;
  bool _obscurePass = true;
  String? _errorMsg;
  String? _infoMsg;

  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    HapticFeedback.mediumImpact();
    setState(() {
      _errorMsg = null;
      _infoMsg = null;
      _submitting = true;
    });
    final state = ref.read(appStateProvider);
    if (_isSignUp) {
      final res = await state.signUp(
        _emailCtrl.text,
        _passCtrl.text,
        _nameCtrl.text,
      );
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMsg = res.error;
        _infoMsg = res.info;
      });
      if (res.error == null && res.info == null) {
        Navigator.pop(context);
      }
    } else {
      final err = await state.signIn(_emailCtrl.text, _passCtrl.text);
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMsg = err;
      });
      if (err == null) {
        Navigator.pop(context);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ResponsiveCenter(
        maxWidth: 500,
        child: Container(
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(top: BorderSide(color: p.border)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: p.textSecondary.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  const KhangBrandWordmark(logoSize: 38, fontSize: 20),
                  const SizedBox(height: 18),
                  CupertinoSlidingSegmentedControl<bool>(
                    groupValue: _isSignUp,
                    backgroundColor: p.card,
                    thumbColor: p.cardHover,
                    onValueChanged: (val) {
                      if (val == null) return;
                      HapticFeedback.selectionClick();
                      setState(() {
                        _isSignUp = val;
                        _errorMsg = null;
                        _infoMsg = null;
                      });
                    },
                    children: const {
                      false: Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('Đăng nhập'),
                      ),
                      true: Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('Tạo tài khoản'),
                      ),
                    },
                  ),
                  const SizedBox(height: 16),
                  if (_isSignUp) ...[
                    _inputField(
                      context,
                      controller: _nameCtrl,
                      hint: 'Tên hiển thị',
                      icon: CupertinoIcons.person,
                    ),
                    const SizedBox(height: 10),
                  ],
                  _inputField(
                    context,
                    controller: _emailCtrl,
                    hint: 'Địa chỉ Email',
                    icon: CupertinoIcons.mail,
                    keyboardType: TextInputType.emailAddress,
                  ),
                  const SizedBox(height: 10),
                  _inputField(
                    context,
                    controller: _passCtrl,
                    hint: 'Mật khẩu (tối thiểu 6 ký tự)',
                    icon: CupertinoIcons.lock,
                    obscure: _obscurePass,
                    suffix: IconButton(
                      icon: Icon(
                        _obscurePass
                            ? CupertinoIcons.eye
                            : CupertinoIcons.eye_slash,
                        size: 18,
                        color: p.textSecondary,
                      ),
                      onPressed: () =>
                          setState(() => _obscurePass = !_obscurePass),
                    ),
                  ),
                  if (_errorMsg != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _errorMsg!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFFFF453A),
                      ),
                    ),
                  ],
                  if (_infoMsg != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _infoMsg!,
                      style: TextStyle(fontSize: 12.5, color: p.accent),
                    ),
                  ],
                  const SizedBox(height: 18),
                  SizedBox(
                    height: 50,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: p.chipActiveBg,
                        foregroundColor: p.chipActiveFg,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: _submitting ? null : _submit,
                      child: _submitting
                          ? CupertinoActivityIndicator(color: p.chipActiveFg)
                          : Text(
                              _isSignUp ? 'Đăng ký' : 'Đăng nhập',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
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
    );
  }

  Widget _inputField(
    BuildContext context, {
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    bool obscure = false,
    TextInputType? keyboardType,
    Widget? suffix,
  }) {
    final p = context.palette;
    return TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboardType,
      style: TextStyle(color: p.textPrimary, fontSize: 14.5),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: p.textSecondary, fontSize: 14),
        prefixIcon: Icon(icon, size: 18, color: p.textSecondary),
        suffixIcon: suffix,
        filled: true,
        fillColor: p.card,
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.accent),
        ),
      ),
    );
  }
}
