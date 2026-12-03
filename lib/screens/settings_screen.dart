import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_components.dart';
import '../widgets/khang_logo.dart';
import '../widgets/sleep_timer_sheet.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  double _cacheSizeMb = 0.0;
  bool _loadingCache = true;
  bool _clearingCache = false;

  @override
  void initState() {
    super.initState();
    _refreshCacheSize();
  }

  Future<void> _refreshCacheSize() async {
    try {
      final tempDir = await getTemporaryDirectory();
      final dirs = [
        Directory('${tempDir.path}/audio_cache'),
        Directory('${tempDir.path}/head_cache'),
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
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    await _refreshCacheSize();
    if (!mounted) return;
    setState(() => _clearingCache = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Đã xóa bộ nhớ đệm âm thanh và hình ảnh.'),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final isLight = p.isLight;
    final bgColor = isLight ? const Color(0xFFF2F2F7) : const Color(0xFF000000);
    final cardColor = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF1C1C1E);
    final dividerColor = isLight
        ? const Color(0xFFC6C6C8).withValues(alpha: 0.7)
        : const Color(0xFF38383A).withValues(alpha: 0.85);
    final sectionLabelColor =
        isLight ? const Color(0xFF6D6D72) : const Color(0xFF8E8E93);

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        bottom: false,
        child: ResponsiveCenter(
          maxWidth: 760,
          child: ListView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 150),
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 18),
                child: Text(
                  'Cài đặt',
                  style: AppleTypography.largeTitle(p.textPrimary),
                ),
              ),

              _GroupedSectionHeader('ÂM THANH & PHÁT NHẠC', sectionLabelColor),
              _InsetGroupedCard(
                color: cardColor,
                dividerColor: dividerColor,
                children: [
                  _SettingsToggleRow(
                    icon: CupertinoIcons.arrow_right_arrow_left,
                    title: 'Chuyển bài mượt mà (Crossfade)',
                    subtitle: state.crossfadeEnabled && state.crossfadeDuration > 0
                        ? 'Hòa âm chồng lấp ${state.crossfadeDuration} giây'
                        : 'Đang tắt',
                    value: state.crossfadeEnabled,
                    onChanged: state.setCrossfadeEnabled,
                  ),
                  if (state.crossfadeEnabled)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(54, 4, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Thời lượng hòa âm',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: p.textSecondary,
                                ),
                              ),
                              Text(
                                state.crossfadeDuration == 0
                                    ? 'Tắt'
                                    : '${state.crossfadeDuration}s',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: p.accent,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          SizedBox(
                            width: double.infinity,
                            child: CupertinoSlider(
                              value: state.crossfadeDuration
                                  .clamp(0, 12)
                                  .toDouble(),
                              min: 0,
                              max: 12,
                              divisions: 12,
                              activeColor: p.accent,
                              onChanged: (v) {
                                final sec = v.round();
                                if (sec != state.crossfadeDuration) {
                                  HapticFeedback.selectionClick();
                                  state.setCrossfadeDuration(sec);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  _SettingsNavRow(
                    icon: CupertinoIcons.moon_zzz,
                    title: 'Hẹn giờ đi ngủ',
                    trailingText: state.sleepTimerState.isActive
                        ? state.sleepTimerState.formattedLabel
                        : 'Tắt',
                    trailingHighlight: state.sleepTimerState.isActive,
                    onTap: () => showSleepTimerSheet(context),
                  ),
                  _SettingsToggleRow(
                    icon: CupertinoIcons.infinite,
                    title: 'Tự động gợi ý vô tận',
                    subtitle: 'Tự thêm nhạc hợp gu khi gần hết danh sách chờ',
                    value: state.autoplayRadioEnabled,
                    onChanged: state.setAutoplayRadioEnabled,
                  ),
                  _SettingsToggleRow(
                    icon: CupertinoIcons.volume_up,
                    title: 'Cân bằng âm lượng',
                    subtitle: 'Giữ mức âm lượng đồng đều giữa các bài hát',
                    value: state.normalizeVolume,
                    onChanged: state.setNormalizeVolume,
                  ),
                ],
              ),

              const SizedBox(height: 24),
              _GroupedSectionHeader('TẢI XUỐNG & BỘ NHỚ', sectionLabelColor),
              _InsetGroupedCard(
                color: cardColor,
                dividerColor: dividerColor,
                children: [
                  _SettingsInfoRow(
                    icon: CupertinoIcons.arrow_down_circle,
                    title: 'Nhạc đã tải ngoại tuyến',
                    value: '${state.downloads.length} bài',
                  ),
                  _SettingsInfoRow(
                    icon: CupertinoIcons.tray_full,
                    title: 'Bộ nhớ đệm hiện tại',
                    value: _loadingCache
                        ? '...'
                        : '${_cacheSizeMb.toStringAsFixed(1)} MB',
                  ),
                  _SettingsActionRow(
                    icon: CupertinoIcons.trash,
                    title: _clearingCache
                        ? 'Đang dọn dẹp bộ nhớ đệm...'
                        : 'Xóa bộ nhớ đệm',
                    destructive: true,
                    onTap: _clearingCache ? null : _clearCache,
                  ),
                ],
              ),

              const SizedBox(height: 24),
              _GroupedSectionHeader('GIAO DIỆN & TRẢI NGHIỆM', sectionLabelColor),
              _InsetGroupedCard(
                color: cardColor,
                dividerColor: dividerColor,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Row(
                      children: [
                        _MonochromeBadge(icon: CupertinoIcons.paintbrush),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Giao diện',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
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
                          children: const {
                            false: Padding(
                              padding: EdgeInsets.symmetric(horizontal: 10),
                              child: Text('Tối', style: TextStyle(fontSize: 13)),
                            ),
                            true: Padding(
                              padding: EdgeInsets.symmetric(horizontal: 10),
                              child: Text('Sáng', style: TextStyle(fontSize: 13)),
                            ),
                          },
                        ),
                      ],
                    ),
                  ),
                  _SettingsToggleRow(
                    icon: CupertinoIcons.sparkles,
                    title: 'Hiệu ứng nền động Player',
                    subtitle: 'Nền màu chuyển động theo ảnh bìa bài hát',
                    value: state.dynamicPlayerBgEnabled,
                    onChanged: state.setDynamicPlayerBgEnabled,
                  ),
                  _SettingsToggleRow(
                    icon: CupertinoIcons.forward_end_alt,
                    title: 'Tự động bỏ qua đoạn dạo MV',
                    subtitle: 'Bỏ qua intro và đoạn thoại không phải nhạc',
                    value: state.skipSponsorIntroEnabled,
                    onChanged: state.setSkipSponsorIntroEnabled,
                  ),
                ],
              ),

              const SizedBox(height: 24),
              _GroupedSectionHeader(
                'TÀI KHOẢN & THÔNG TIN ỨNG DỤNG',
                sectionLabelColor,
              ),
              _InsetGroupedCard(
                color: cardColor,
                dividerColor: dividerColor,
                children: [
                  _AccountGroupedRow(
                    state: state,
                    onOpenAuth: () => _showAuthSheet(context),
                  ),
                  if (state.authUser != null) ...[
                    _SettingsActionRow(
                      icon: CupertinoIcons.arrow_2_circlepath,
                      title: state.syncStatus == CloudSyncStatus.syncing
                          ? 'Đang đồng bộ đám mây...'
                          : 'Đồng bộ đám mây ngay',
                      onTap: state.syncStatus == CloudSyncStatus.syncing
                          ? null
                          : () => state.syncWithCloud(),
                    ),
                    _SettingsActionRow(
                      icon: CupertinoIcons.square_arrow_right,
                      title: 'Đăng xuất',
                      destructive: true,
                      onTap: state.signOut,
                    ),
                  ],
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
                    child: Row(
                      children: [
                        const KhangLogo(size: 32, borderRadius: 8),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Khang Music',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: p.textPrimary,
                                ),
                              ),
                              Text(
                                'Phiên bản 2.0 • Apple Liquid Glass Edition',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: p.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAuthSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _AuthModalSheet(),
    );
  }
}

class _GroupedSectionHeader extends StatelessWidget {
  final String text;
  final Color color;

  const _GroupedSectionHeader(this.text, this.color);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 16, bottom: 7),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
          color: color,
        ),
      ),
    );
  }
}

class _InsetGroupedCard extends StatelessWidget {
  final Color color;
  final Color dividerColor;
  final List<Widget> children;

  const _InsetGroupedCard({
    required this.color,
    required this.dividerColor,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final separated = <Widget>[];
    for (int i = 0; i < children.length; i++) {
      separated.add(children[i]);
      if (i < children.length - 1) {
        separated.add(
          Divider(
            height: 0.5,
            thickness: 0.5,
            indent: 54,
            color: dividerColor,
          ),
        );
      }
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Container(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: separated,
        ),
      ),
    );
  }
}

class _MonochromeBadge extends StatelessWidget {
  final IconData icon;
  final bool destructive;

  const _MonochromeBadge({
    required this.icon,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bg = destructive
        ? const Color(0xFFFF453A).withValues(alpha: 0.14)
        : (p.isLight
            ? Colors.black.withValues(alpha: 0.06)
            : Colors.white.withValues(alpha: 0.10));
    final fg = destructive
        ? const Color(0xFFFF453A)
        : (p.isLight ? const Color(0xFF1C1C1E) : const Color(0xFFE5E5EA));

    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Icon(icon, size: 16, color: fg),
    );
  }
}

class _SettingsToggleRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _SettingsToggleRow({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 11, 14, 11),
      child: Row(
        children: [
          _MonochromeBadge(icon: icon),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: p.textPrimary,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 1.5),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: p.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          CupertinoSwitch(
            value: value,
            activeTrackColor: const Color(0xFF30D158),
            onChanged: (v) {
              HapticFeedback.selectionClick();
              onChanged(v);
            },
          ),
        ],
      ),
    );
  }
}

class _SettingsNavRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String trailingText;
  final bool trailingHighlight;
  final VoidCallback onTap;

  const _SettingsNavRow({
    required this.icon,
    required this.title,
    required this.trailingText,
    this.trailingHighlight = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
          child: Row(
            children: [
              _MonochromeBadge(icon: icon),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: p.textPrimary,
                  ),
                ),
              ),
              Text(
                trailingText,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight:
                      trailingHighlight ? FontWeight.w600 : FontWeight.w400,
                  color: trailingHighlight ? p.accent : p.textSecondary,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                CupertinoIcons.chevron_forward,
                size: 15,
                color: p.textSecondary.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsInfoRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String value;

  const _SettingsInfoRow({
    required this.icon,
    required this.title,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
      child: Row(
        children: [
          _MonochromeBadge(icon: icon),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: p.textPrimary,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              color: p.textSecondary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsActionRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final bool destructive;
  final VoidCallback? onTap;

  const _SettingsActionRow({
    required this.icon,
    required this.title,
    this.destructive = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = destructive ? const Color(0xFFFF453A) : p.accent;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
          child: Row(
            children: [
              _MonochromeBadge(icon: icon, destructive: destructive),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: fg,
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

class _AccountGroupedRow extends StatelessWidget {
  final AppState state;
  final VoidCallback onOpenAuth;

  const _AccountGroupedRow({
    required this.state,
    required this.onOpenAuth,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final user = state.authUser;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: user == null ? onOpenAuth : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: user != null
                      ? p.accent.withValues(alpha: 0.16)
                      : (p.isLight
                          ? Colors.black.withValues(alpha: 0.06)
                          : Colors.white.withValues(alpha: 0.10)),
                ),
                child: Center(
                  child: user != null
                      ? Text(
                          user.displayName.isNotEmpty
                              ? user.displayName[0].toUpperCase()
                              : 'K',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: p.accent,
                          ),
                        )
                      : Icon(
                          CupertinoIcons.person_fill,
                          size: 18,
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
                      user != null ? user.displayName : 'Đăng nhập Khang Cloud',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 1.5),
                    Text(
                      user != null
                          ? user.email
                          : 'Đồng bộ thư viện & playlist với Windows Desktop',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: p.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (user == null)
                Icon(
                  CupertinoIcons.chevron_forward,
                  size: 15,
                  color: p.textSecondary.withValues(alpha: 0.6),
                )
              else
                _SyncPill(status: state.syncStatus),
            ],
          ),
        ),
      ),
    );
  }
}

class _SyncPill extends StatelessWidget {
  final CloudSyncStatus status;

  const _SyncPill({required this.status});

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      CloudSyncStatus.syncing => ('Đang đồng bộ', const Color(0xFF38BDF8)),
      CloudSyncStatus.error => ('Lỗi đồng bộ', const Color(0xFFFF453A)),
      CloudSyncStatus.synced || CloudSyncStatus.idle => (
          'Đã đồng bộ',
          const Color(0xFF30D158),
        ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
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

    return ResponsiveCenter(
      maxWidth: 520,
      child: Container(
        padding: EdgeInsets.fromLTRB(22, 18, 22, 26 + bottomInset),
        decoration: BoxDecoration(
          color: p.isLight
              ? const Color(0xFAFFFFFF)
              : const Color(0xF71C1C1E),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          border: Border.all(
            color: p.isLight
                ? Colors.black.withValues(alpha: 0.08)
                : Colors.white12,
            width: 0.5,
          ),
        ),
        child: SingleChildScrollView(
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
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const KhangLogo(size: 40, borderRadius: 11),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Khang Music Cloud',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Đồng bộ Bài hát đã thích, Playlist và Cài đặt với bản Desktop.',
                          style: TextStyle(
                            fontSize: 12,
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: p.card,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: p.border),
                ),
                child: Row(
                  children: [
                    _tabBtn(context, false, 'Đăng nhập'),
                    _tabBtn(context, true, 'Tạo tài khoản mới'),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (_isSignUp) ...[
                _inputField(
                  context,
                  controller: _nameCtrl,
                  hint: 'Tên hiển thị (Ví dụ: Khang Nguyễn)',
                  icon: CupertinoIcons.person,
                ),
                const SizedBox(height: 10),
              ],
              _inputField(
                context,
                controller: _emailCtrl,
                hint: 'Email',
                icon: CupertinoIcons.mail,
                keyboardType: TextInputType.emailAddress,
              ),
              const SizedBox(height: 10),
              _inputField(
                context,
                controller: _passCtrl,
                hint: 'Mật khẩu (tối thiểu 6 ký tự)',
                icon: CupertinoIcons.lock,
                obscure: true,
              ),
              if (_errorMsg != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.redAccent.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    _errorMsg!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Colors.redAccent,
                    ),
                  ),
                ),
              ],
              if (_infoMsg != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: p.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.accent.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    _infoMsg!,
                    style: TextStyle(fontSize: 12, color: p.accent),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                height: 46,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: p.accentContrast,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: _submitting ? null : _submit,
                  child: _submitting
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: p.accentContrast,
                          ),
                        )
                      : Text(
                          _isSignUp ? 'Tạo tài khoản' : 'Đăng nhập',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tabBtn(BuildContext context, bool signUpTab, String label) {
    final p = context.palette;
    final active = _isSignUp == signUpTab;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() {
          _isSignUp = signUpTab;
          _errorMsg = null;
          _infoMsg = null;
        }),
        child: AnimatedContainer(
          duration: kMicroDuration,
          curve: kMicroCurve,
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color:
                active ? p.accent.withValues(alpha: 0.18) : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: active
                  ? p.accent.withValues(alpha: 0.35)
                  : Colors.transparent,
            ),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: active ? p.accent : p.textSecondary,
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
  }) {
    final p = context.palette;
    return TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboardType,
      style: TextStyle(color: p.textPrimary, fontSize: 14),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: p.textSecondary, fontSize: 13.5),
        prefixIcon: Icon(icon, size: 18, color: p.textSecondary),
        filled: true,
        fillColor: p.card,
        contentPadding: const EdgeInsets.symmetric(vertical: 13),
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
