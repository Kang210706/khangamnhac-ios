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
import '../widgets/crossfade_dialog.dart';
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

  Future<void> _showLanguageDialog(BuildContext context, AppState state) {
    return showAppleCenterDialog<void>(
      context: context,
      maxWidth: 320,
      builder: (ctx) {
        final p = ctx.palette;
        Widget option(String code, String label) {
          final selected = state.languageCode == code;
          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                state.setLanguage(code);
                Navigator.of(ctx).pop();
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 50),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight:
                                selected ? FontWeight.w600 : FontWeight.w500,
                            color: selected ? p.accent : p.textPrimary,
                          ),
                        ),
                      ),
                      if (selected)
                        Icon(
                          CupertinoIcons.check_mark,
                          size: 16,
                          color: p.accent,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('Ngôn ngữ', 'Language'),
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: ColoredBox(
                  color: p.isLight
                      ? Colors.black.withValues(alpha: 0.04)
                      : Colors.white.withValues(alpha: 0.05),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      option('vi', 'Tiếng Việt'),
                      Divider(height: 0.5, thickness: 0.5, color: p.border),
                      option('en', 'English'),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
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
    final crossfadeActive =
        state.crossfadeEnabled && state.crossfadeDuration > 0;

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
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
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
                      // Account card
                      AppleGroupedSection(
                        margin: const EdgeInsets.only(bottom: 26),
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
                                  horizontal: 16,
                                  vertical: 14,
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
                                              size: 22,
                                              color: p.textSecondary,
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
                                              letterSpacing: -0.25,
                                              color: p.textPrimary,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            user?.email.isNotEmpty == true
                                                ? user!.email
                                                : tr(
                                                    'Đăng nhập để đồng bộ thư viện',
                                                    'Sign in to sync library',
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
                                      size: 15,
                                      color: p.textSecondary
                                          .withValues(alpha: 0.55),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),

                      // Playback
                      AppleGroupedSection(
                        header: tr('Nghe nhạc', 'Playback'),
                        children: [
                          AppleSettingsTile(
                            icon: CupertinoIcons.waveform,
                            title: tr('Chất lượng & Hiệu ứng', 'Audio & Effects'),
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
                            key: const Key('settings_crossfade_tile'),
                            icon: CupertinoIcons.shuffle,
                            title: 'Crossfade',
                            valueText: crossfadeActive
                                ? '${state.crossfadeDuration}s'
                                : tr('Tắt', 'Off'),
                            showChevron: true,
                            onTap: () => showCrossfadeDialog(context),
                          ),
                          AppleSettingsTile(
                            icon: CupertinoIcons.infinite,
                            title: tr('Tự động phát', 'Autoplay'),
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
                            key: const Key('settings_sleep_timer_tile'),
                            icon: CupertinoIcons.moon,
                            title: tr('Hẹn giờ tắt nhạc', 'Sleep Timer'),
                            valueText: _sleepTimerLabel(state.sleepTimerState),
                            showChevron: true,
                            onTap: () => showSleepTimerSheet(context),
                          ),
                          AppleSettingsTile(
                            icon: CupertinoIcons.quote_bubble,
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

                      // Appearance
                      AppleGroupedSection(
                        header: tr('Giao diện', 'Appearance'),
                        children: [
                          AppleSettingsTile(
                            icon: state.isLightTheme
                                ? CupertinoIcons.sun_max
                                : CupertinoIcons.moon_stars,
                            title: tr('Giao diện sáng', 'Light Mode'),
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
                            key: const Key('settings_language_tile'),
                            icon: CupertinoIcons.globe,
                            title: tr('Ngôn ngữ', 'Language'),
                            valueText: state.languageCode == 'en'
                                ? 'English'
                                : 'Tiếng Việt',
                            showChevron: true,
                            onTap: () => _showLanguageDialog(context, state),
                          ),
                          AppleSettingsTile(
                            icon: CupertinoIcons.speedometer,
                            title: tr('Tiết kiệm GPU', 'Low-End Mode'),
                            subtitle: tr(
                              'Giảm hiệu ứng mờ để máy mượt hơn',
                              'Reduce blur for smoother rendering',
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

                      // System
                      AppleGroupedSection(
                        header: tr('Hệ thống', 'System'),
                        children: [
                          AppleSettingsTile(
                            icon: CupertinoIcons.tray_full,
                            title: tr('Lưu trữ & Mạng', 'Storage & Network'),
                            valueText: 'Rust LRU',
                            showChevron: true,
                            onTap: () => _push(
                              context,
                              const StorageNetworkSettingsPage(),
                            ),
                          ),
                          AppleSettingsTile(
                            icon: CupertinoIcons.shield,
                            title: tr('Quyền riêng tư & Giới thiệu', 'Privacy & About'),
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
