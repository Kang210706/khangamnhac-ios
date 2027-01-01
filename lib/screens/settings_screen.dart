import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/app_state.dart';
import '../services/app_update_service.dart';
import '../services/sleep_timer_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/auth_modal_sheet.dart';
import '../widgets/glass_components.dart';
import '../widgets/sleep_timer_sheet.dart';
import 'settings/audio_effects_settings_page.dart';
import 'settings/lyrics_sources_settings_page.dart';
import 'settings/privacy_about_settings_page.dart';
import 'settings/storage_network_settings_page.dart';
import 'user_profile_screen.dart';

export '../widgets/auth_modal_sheet.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static const List<int> _crossfadePresets = [0, 3, 5, 8, 10];

  void _push(BuildContext context, Widget page) {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => page),
    );
  }

  String _sleepTimerLabel(SleepTimerState st) {
    if (st.mode == SleepTimerMode.endOfTrack) {
      return tr('Hết bài', 'End of track');
    }
    if (st.mode == SleepTimerMode.countdown && st.remaining.inSeconds > 0) {
      final m = (st.remaining.inSeconds / 60).ceil();
      return '$m ${tr('phút', 'min')}';
    }
    return tr('Tắt', 'Off');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final user = state.authUser;
    final avatarPath = state.userAvatarPath;
    final hasLocalAvatar = avatarPath != null &&
        avatarPath.isNotEmpty &&
        File(avatarPath).existsSync();
    final enabledLyricsCount =
        state.lyricsSources.where((s) => s.enabled).length;

    return AmbientStudioBackdrop(
      child: SafeArea(
        bottom: false,
        child: ResponsiveCenter(
          maxWidth: 720,
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                sliver: SliverToBoxAdapter(
                  child: Text(
                    tr('Cài đặt', 'Settings'),
                    style: AppleTypography.largeTitle(p.textPrimary),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    children: [
                      // Account Header Card
                      AppleGroupedSection(
                        margin: const EdgeInsets.only(bottom: 22),
                        dividerIndent: 16,
                        children: [
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                if (user == null) {
                                  showModalBottomSheet<void>(
                                    context: context,
                                    isScrollControlled: true,
                                    backgroundColor: Colors.transparent,
                                    builder: (_) => const AuthModalSheet(),
                                  );
                                } else {
                                  openUserProfileScreen(context);
                                }
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 48,
                                      height: 48,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: p.cardHover,
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: hasLocalAvatar
                                          ? Image.file(
                                              File(avatarPath),
                                              fit: BoxFit.cover,
                                            )
                                          : Icon(
                                              CupertinoIcons.person_fill,
                                              size: 24,
                                              color: p.accent,
                                            ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            user?.displayName.isNotEmpty == true
                                                ? user!.displayName
                                                : tr('Khang Cloud', 'Khang Cloud'),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 16.5,
                                              fontWeight: FontWeight.w600,
                                              color: p.textPrimary,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            user?.email.isNotEmpty == true
                                                ? user!.email
                                                : tr(
                                                    'Đồng bộ thư viện & hồ sơ',
                                                    'Sync library & profile',
                                                  ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: p.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      CupertinoIcons.chevron_forward,
                                      size: 16,
                                      color: p.textSecondary
                                          .withValues(alpha: 0.65),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),

                      // Playback Section
                      AppleGroupedSection(
                        header: tr('NGHE NHẠC', 'PLAYBACK'),
                        children: [
                          AppleSettingsTile(
                            icon: CupertinoIcons.waveform,
                            iconBgColor: p.accent,
                            title: tr(
                              'Chất lượng & Hiệu ứng âm thanh',
                              'Audio & Effects',
                            ),
                            valueText: state.dspConfig.hasAnyActive
                                ? state.dspConfig.eqPreset
                                : tr('Mặc định', 'Default'),
                            showChevron: true,
                            onTap: () => _push(
                              context,
                              const AudioEffectsSettingsPage(),
                            ),
                          ),
                          AppleSettingsTile(
                            icon: CupertinoIcons.shuffle,
                            iconBgColor: const Color(0xFF5E5CE6),
                            title: 'Crossfade',
                            trailing: CupertinoButton(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(0, 32),
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                final idx = _crossfadePresets
                                    .indexOf(state.crossfadeDuration);
                                final next = _crossfadePresets[
                                    (idx + 1) % _crossfadePresets.length];
                                state.setCrossfadeDuration(next);
                              },
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    state.crossfadeDuration == 0
                                        ? tr('Tắt', 'Off')
                                        : '${state.crossfadeDuration}s',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w500,
                                      color: p.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    CupertinoIcons.chevron_up_chevron_down,
                                    size: 14,
                                    color: p.textSecondary,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          AppleSettingsTile(
                            icon: CupertinoIcons.infinite,
                            iconBgColor: const Color(0xFF34C759),
                            title: tr(
                              'Tự động phát (Autoplay)',
                              'Autoplay Radio',
                            ),
                            trailing: CupertinoSwitch(
                              value: state.autoplayRadioEnabled,
                              activeTrackColor: p.accent,
                              onChanged: (v) {
                                HapticFeedback.selectionClick();
                                state.setAutoplayRadioEnabled(v);
                              },
                            ),
                          ),
                          AppleSettingsTile(
                            icon: CupertinoIcons.moon_fill,
                            iconBgColor: const Color(0xFF0A84FF),
                            title: tr('Hẹn giờ tắt nhạc', 'Sleep Timer'),
                            valueText: _sleepTimerLabel(state.sleepTimerState),
                            showChevron: true,
                            onTap: () => showSleepTimerSheet(context),
                          ),
                          AppleSettingsTile(
                            icon: CupertinoIcons.quote_bubble_fill,
                            iconBgColor: const Color(0xFFFF9500),
                            title: tr('Nguồn lời bài hát', 'Lyrics Sources'),
                            valueText: '$enabledLyricsCount/7',
                            showChevron: true,
                            onTap: () => _push(
                              context,
                              const LyricsSourcesSettingsPage(),
                            ),
                          ),
                        ],
                      ),

                      // Appearance Section
                      AppleGroupedSection(
                        header: tr('GIAO DIỆN', 'APPEARANCE'),
                        children: [
                          AppleSettingsTile(
                            icon: state.isLightTheme
                                ? CupertinoIcons.sun_max_fill
                                : CupertinoIcons.moon_stars_fill,
                            iconBgColor: state.isLightTheme
                                ? const Color(0xFFFF9500)
                                : const Color(0xFF3A3A3C),
                            title: tr('Giao diện sáng', 'Light Appearance'),
                            trailing: CupertinoSwitch(
                              value: state.isLightTheme,
                              activeTrackColor: p.accent,
                              onChanged: (v) {
                                HapticFeedback.selectionClick();
                                state.setTheme(v);
                              },
                            ),
                          ),
                          AppleSettingsTile(
                            icon: CupertinoIcons.globe,
                            iconBgColor: const Color(0xFF30B0C7),
                            title: tr('Ngôn ngữ', 'Language'),
                            valueText: state.languageCode == 'en'
                                ? 'English'
                                : 'Tiếng Việt',
                            showChevron: true,
                            onTap: () => state.setLanguage(
                              state.languageCode == 'en' ? 'vi' : 'en',
                            ),
                          ),
                          AppleSettingsTile(
                            icon: CupertinoIcons.speedometer,
                            iconBgColor: const Color(0xFF636366),
                            title: tr(
                              'Chế độ tiết kiệm GPU',
                              'Low-End GPU Mode',
                            ),
                            subtitle: tr(
                              'Tắt blur & giảm tải ảnh nền để mượt hơn',
                              'Disable blur and trim cache for smoother UI',
                            ),
                            trailing: CupertinoSwitch(
                              value: state.lowEndMode,
                              activeTrackColor: p.accent,
                              onChanged: (v) {
                                HapticFeedback.selectionClick();
                                state.setLowEndMode(v);
                              },
                            ),
                          ),
                        ],
                      ),

                      // Storage & Network
                      AppleGroupedSection(
                        header: tr('LƯU TRỮ & MẠNG', 'STORAGE & NETWORK'),
                        children: [
                          AppleSettingsTile(
                            icon: CupertinoIcons.tray_full_fill,
                            iconBgColor: const Color(0xFF0A84FF),
                            title: tr(
                              'Bộ nhớ đệm & Mạng',
                              'Cache & Network',
                            ),
                            valueText: 'Rust LRU',
                            showChevron: true,
                            onTap: () => _push(
                              context,
                              const StorageNetworkSettingsPage(),
                            ),
                          ),
                        ],
                      ),

                      // Privacy & About
                      AppleGroupedSection(
                        header: tr('THÔNG TIN & PHÁP LÝ', 'ABOUT & PRIVACY'),
                        children: [
                          AppleSettingsTile(
                            icon: CupertinoIcons.shield_lefthalf_fill,
                            iconBgColor: const Color(0xFF34C759),
                            title: tr(
                              'Quyền riêng tư & Giới thiệu',
                              'Privacy & About',
                            ),
                            valueText: 'v${AppUpdateService.currentVersion}',
                            showChevron: true,
                            onTap: () => _push(
                              context,
                              const PrivacyAboutSettingsPage(),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 140),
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
}
