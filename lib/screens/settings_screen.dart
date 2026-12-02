import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_components.dart';
import '../widgets/khang_logo.dart';
import '../widgets/sleep_timer_sheet.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static const List<int> _crossfadeDurations = [0, 3, 4, 5, 8, 10];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);

    return AmbientStudioBackdrop(
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 760;
            final hPad = isWide ? 28.0 : 18.0;

            return ResponsiveCenter(
              maxWidth: 820,
              child: ListView(
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 150),
                children: [
                  Text(
                    'Cài đặt',
                    style: AppleTypography.largeTitle(p.textPrimary),
                  ),
                  const SizedBox(height: 20),
                  _sectionTitle(context, 'TÀI KHOẢN & ĐỒNG BỘ ĐÁM MÂY'),
                  const SizedBox(height: 8),
                  _AccountCard(state: state),
                  const SizedBox(height: 24),
                  _sectionTitle(context, 'GIAO DIỆN'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _ThemeOptionCard(
                          selected: !state.isLightTheme,
                          icon: CupertinoIcons.moon_fill,
                          title: 'Chủ đề Tối',
                          subtitle: 'Dark Studio',
                          previewBg: const Color(0xFF09090B),
                          previewIconColor: const Color(0xFF38BDF8),
                          onTap: () => state.setTheme(false),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _ThemeOptionCard(
                          selected: state.isLightTheme,
                          icon: CupertinoIcons.sun_max_fill,
                          title: 'Chủ đề Sáng',
                          subtitle: 'Light Clean',
                          previewBg: const Color(0xFFEAECEF),
                          previewIconColor: const Color(0xFF0284C7),
                          onTap: () => state.setTheme(true),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  _sectionTitle(context, 'PHÁT NHẠC (PLAYBACK)'),
                  const SizedBox(height: 8),
                  GlassContainer(
                    borderRadius: 20,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: p.card,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: p.border),
                              ),
                              child: Icon(
                                CupertinoIcons.arrow_right_arrow_left,
                                size: 17,
                                color: p.accent,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Chuyển bài mượt mà (BETA)',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'Chuyển tiếp mượt mà giữa các bài hát bằng cách làm mờ dần bài hát hiện tại.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: p.textSecondary,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            CupertinoSwitch(
                              value: state.crossfadeEnabled,
                              activeTrackColor: const Color(0xFF0284C7),
                              onChanged: state.setCrossfadeEnabled,
                            ),
                          ],
                        ),
                        if (state.crossfadeEnabled) ...[
                          const SizedBox(height: 14),
                          Divider(color: p.border, height: 1),
                          const SizedBox(height: 14),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Thời gian chuyển tiếp',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.textSecondary,
                                ),
                              ),
                              Flexible(
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  alignment: WrapAlignment.end,
                                  children: _crossfadeDurations.map((sec) {
                                    final active =
                                        state.crossfadeDuration == sec;
                                    return InteractiveFilterChip(
                                      label: sec == 0 ? 'Tắt' : '${sec}s',
                                      selected: active,
                                      onTap: () =>
                                          state.setCrossfadeDuration(sec),
                                    );
                                  }).toList(),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 14),
                        Divider(color: p.border, height: 1),
                        const SizedBox(height: 14),
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => showSleepTimerSheet(context),
                          child: Row(
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: p.card,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: p.border),
                                ),
                                child: Icon(
                                  Icons.bedtime_outlined,
                                  size: 19,
                                  color: p.accent,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Hẹn giờ đi ngủ',
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: p.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      state.sleepTimerState.isActive
                                          ? 'Đang đếm ngược: ${state.sleepTimerState.formattedLabel}'
                                          : 'Tự động nhỏ dần âm lượng và tạm dừng nhạc',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: state.sleepTimerState.isActive
                                            ? p.accent
                                            : p.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                CupertinoIcons.chevron_forward,
                                size: 16,
                                color: p.textSecondary,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        Divider(color: p.border, height: 1),
                        const SizedBox(height: 14),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: p.card,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: p.border),
                              ),
                              child: Icon(
                                CupertinoIcons.volume_up,
                                size: 18,
                                color: p.accent,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Cân bằng âm lượng',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'Giữ mức âm lượng đồng đều giữa các bài hát khác nhau.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: p.textSecondary,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            CupertinoSwitch(
                              value: state.normalizeVolume,
                              activeTrackColor: const Color(0xFF0284C7),
                              onChanged: state.setNormalizeVolume,
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Divider(color: p.border, height: 1),
                        const SizedBox(height: 14),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: p.card,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: p.border),
                              ),
                              child: Icon(
                                CupertinoIcons.forward_end_alt_fill,
                                size: 18,
                                color: p.accent,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Tự động bỏ qua Intro & đoạn hội thoại MV',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'Dùng SponsorBlock để tự động nhảy qua phần mở đầu, quảng cáo và hội thoại không phải nhạc.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: p.textSecondary,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            CupertinoSwitch(
                              value: state.skipSponsorIntroEnabled,
                              activeTrackColor: const Color(0xFF0284C7),
                              onChanged: state.setSkipSponsorIntroEnabled,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  _sectionTitle(context, 'GIỚI THIỆU'),
                  const SizedBox(height: 8),
                  GlassContainer(
                    borderRadius: 20,
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        const KhangLogo(size: 46, borderRadius: 12),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Khang Music v1.0.4',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Tác giả: Nguyễn Trọng Khang',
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
            );
          },
        ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) {
    final p = context.palette;
    return Text(
      text,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.25,
        color: p.textSecondary,
      ),
    );
  }
}

class _AccountCard extends StatelessWidget {
  final AppState state;

  const _AccountCard({required this.state});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final user = state.authUser;
    final status = state.syncStatus;

    return GlassContainer(
      borderRadius: 20,
      padding: const EdgeInsets.all(16),
      child: user != null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [
                            p.accent.withValues(alpha: 0.25),
                            p.accent.withValues(alpha: 0.08),
                          ],
                        ),
                        border: Border.all(
                          color: p.accent.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Center(
                        child: Text(
                          user.displayName.isNotEmpty
                              ? user.displayName[0].toUpperCase()
                              : 'K',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: p.accent,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            user.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            user.email,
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
                  ],
                ),
                const SizedBox(height: 12),
                _SyncBadge(status: status),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: p.accent,
                        foregroundColor: p.accentContrast,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 15,
                          vertical: 11,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                      onPressed: status == CloudSyncStatus.syncing
                          ? null
                          : () => state.syncWithCloud(showFeedback: true),
                      icon: const Icon(CupertinoIcons.refresh, size: 15),
                      label: const Text(
                        'Đồng bộ ngay',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: p.textPrimary,
                        side: BorderSide(color: p.border),
                        backgroundColor: p.card,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 15,
                          vertical: 11,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                      onPressed: state.signOut,
                      icon: const Icon(
                        CupertinoIcons.square_arrow_right,
                        size: 15,
                      ),
                      label: const Text(
                        'Đăng xuất',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            )
          : Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: p.card,
                    border: Border.all(color: p.border),
                  ),
                  child: Icon(
                    CupertinoIcons.person_fill,
                    color: p.textSecondary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Chưa đăng nhập',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Đăng nhập để đồng bộ thư viện với Windows Desktop',
                        style: TextStyle(
                          fontSize: 12,
                          color: p.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: p.accentContrast,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 15,
                      vertical: 11,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                    ),
                  ),
                  onPressed: () => _showAuthSheet(context),
                  child: const Text(
                    'Đăng nhập',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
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

class _SyncBadge extends StatelessWidget {
  final CloudSyncStatus status;

  const _SyncBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color fg;
    String label;
    IconData icon;

    switch (status) {
      case CloudSyncStatus.syncing:
        bg = const Color(0xFF38BDF8).withValues(alpha: 0.15);
        fg = const Color(0xFF38BDF8);
        label = 'Đang đồng bộ...';
        icon = CupertinoIcons.arrow_2_circlepath;
        break;
      case CloudSyncStatus.error:
        bg = Colors.redAccent.withValues(alpha: 0.15);
        fg = Colors.redAccent;
        label = 'Lỗi đồng bộ';
        icon = CupertinoIcons.exclamationmark_circle;
        break;
      case CloudSyncStatus.synced:
      case CloudSyncStatus.idle:
        bg = const Color(0xFF10B981).withValues(alpha: 0.15);
        fg = const Color(0xFF34D399);
        label = 'Đã đồng bộ đám mây';
        icon = CupertinoIcons.cloud_fill;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeOptionCard extends StatelessWidget {
  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final Color previewBg;
  final Color previewIconColor;
  final VoidCallback onTap;

  const _ThemeOptionCard({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.previewBg,
    required this.previewIconColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InteractiveHoverCard(
      borderRadius: 16,
      enableGlass: true,
      isSelected: selected,
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      builder: (_, __) => Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: previewBg,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: p.border),
            ),
            child: Icon(icon, size: 17, color: previewIconColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: p.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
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
              : const Color(0xF7141416),
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(26)),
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
                        border:
                            Border.all(color: p.accent.withValues(alpha: 0.3)),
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
