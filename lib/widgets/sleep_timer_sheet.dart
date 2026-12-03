import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/app_state.dart';
import '../services/sleep_timer_service.dart';
import '../theme/app_theme.dart';
import 'glass_components.dart';

Future<void> showSleepTimerSheet(BuildContext context) {
  final maxHeight = MediaQuery.sizeOf(context).height -
      MediaQuery.viewPaddingOf(context).top -
      24;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: BoxConstraints(maxHeight: maxHeight.clamp(320.0, 900.0)),
    builder: (_) => const _SleepTimerSheetBody(),
  );
}

class _SleepTimerSheetBody extends ConsumerStatefulWidget {
  const _SleepTimerSheetBody();

  @override
  ConsumerState<_SleepTimerSheetBody> createState() =>
      _SleepTimerSheetBodyState();
}

class _SleepTimerSheetBodyState extends ConsumerState<_SleepTimerSheetBody> {
  double _customMinutes = 25;
  bool _showCustom = false;

  static const List<int> _presets = [15, 30, 45, 60];

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final timerState = ref.watch(sleepTimerProvider);
    final state = ref.read(appStateProvider);

    return ResponsiveCenter(
      maxWidth: 560,
      child: Container(
        decoration: BoxDecoration(
          color: p.isLight ? const Color(0xFAFFFFFF) : const Color(0xF7141416),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(
            color: p.isLight
                ? Colors.black.withValues(alpha: 0.08)
                : Colors.white12,
            width: 0.5,
          ),
        ),
        child: SafeArea(
          top: true,
          bottom: true,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 5,
                    decoration: BoxDecoration(
                      color: p.textSecondary.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(2.5),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Icon(
                      Icons.bedtime_outlined,
                      size: 22,
                      color: p.accent,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Hẹn giờ đi ngủ',
                        style: TextStyle(
                          fontFamily: AppleTypography.displayFont,
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    if (timerState.isActive)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: p.accent.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          timerState.formattedLabel,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: p.accent,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                  ],
                ),
                if (timerState.isActive) ...[
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      if (timerState.mode == SleepTimerMode.countdown) ...[
                        Expanded(
                          child: _SleepPillButton(
                            label: '+5 phút',
                            icon: CupertinoIcons.plus_circle_fill,
                            accent: p.accent,
                            filled: false,
                            onTap: () => state.addSleepTimerMinutes(5),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: _SleepPillButton(
                          label: 'Hủy hẹn giờ',
                          icon: CupertinoIcons.xmark_circle_fill,
                          accent: Colors.redAccent,
                          filled: false,
                          onTap: () {
                            state.cancelSleepTimer();
                            Navigator.of(context).pop();
                          },
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                Divider(color: p.border, height: 1),
                const SizedBox(height: 8),
                ..._presets.map(
                  (mins) => _SleepOptionTile(
                    label: '$mins phút',
                    icon: Icons.timer_outlined,
                    onTap: () {
                      state.startSleepTimerMinutes(mins);
                      Navigator.of(context).pop();
                    },
                  ),
                ),
                _SleepOptionTile(
                  label: 'Hết bài hát hiện tại',
                  icon: CupertinoIcons.music_note,
                  selected: timerState.mode == SleepTimerMode.endOfTrack,
                  onTap: () {
                    state.startSleepTimerEndOfTrack();
                    Navigator.of(context).pop();
                  },
                ),
                _SleepOptionTile(
                  label: 'Tùy chỉnh số phút (1 – 180 phút)',
                  icon: CupertinoIcons.slider_horizontal_3,
                  selected: _showCustom,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _showCustom = !_showCustom);
                  },
                ),
                if (_showCustom) ...[
                  const SizedBox(height: 8),
                  GlassContainer(
                    borderRadius: 16,
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Thời gian tùy chỉnh',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: p.textSecondary,
                              ),
                            ),
                            Text(
                              '${_customMinutes.round()} phút',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: p.accent,
                              ),
                            ),
                          ],
                        ),
                        Slider(
                          value: _customMinutes,
                          min: 1,
                          max: 180,
                          divisions: 179,
                          activeColor: p.accent,
                          onChanged: (v) => setState(() => _customMinutes = v),
                        ),
                        SizedBox(
                          width: double.infinity,
                          child: _SleepPillButton(
                            label: 'Bắt đầu ${_customMinutes.round()} phút',
                            icon: CupertinoIcons.check_mark_circled_solid,
                            accent: p.accent,
                            filled: true,
                            onTap: () {
                              state.startSleepTimerMinutes(
                                _customMinutes.round(),
                              );
                              Navigator.of(context).pop();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SleepOptionTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _SleepOptionTile({
    required this.label,
    required this.icon,
    this.selected = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        child: Row(
          children: [
            Icon(
              icon,
              size: 19,
              color: selected ? p.accent : p.textSecondary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: selected ? p.accent : p.textPrimary,
                ),
              ),
            ),
            if (selected)
              Icon(
                CupertinoIcons.checkmark_alt,
                size: 18,
                color: p.accent,
              ),
          ],
        ),
      ),
    );
  }
}

class _SleepPillButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color accent;
  final bool filled;
  final VoidCallback onTap;

  const _SleepPillButton({
    required this.label,
    required this.icon,
    required this.accent,
    required this.filled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 42,
        decoration: BoxDecoration(
          color: filled ? accent : accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: filled ? p.accentContrast : accent,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: filled ? p.accentContrast : accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
