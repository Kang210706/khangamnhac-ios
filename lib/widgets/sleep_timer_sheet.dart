import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/app_state.dart';
import '../services/sleep_timer_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import 'glass_components.dart';

Future<void> showSleepTimerSheet(BuildContext context) {
  HapticFeedback.lightImpact();
  return showAppleCenterDialog<void>(
    context: context,
    maxWidth: 360,
    builder: (_) => const _SleepTimerDialogBody(),
  );
}

class _SleepTimerDialogBody extends ConsumerStatefulWidget {
  const _SleepTimerDialogBody();

  @override
  ConsumerState<_SleepTimerDialogBody> createState() =>
      _SleepTimerDialogBodyState();
}

class _SleepTimerDialogBodyState extends ConsumerState<_SleepTimerDialogBody> {
  double _customMinutes = 25;
  bool _showCustom = false;

  static const List<int> _presets = [15, 30, 45, 60];

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final timerState = ref.watch(sleepTimerProvider);
    final state = ref.read(appStateProvider);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                CupertinoIcons.moon_fill,
                size: 19,
                color: p.accent,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  tr('Hẹn giờ tắt nhạc', 'Sleep Timer'),
                  style: TextStyle(
                    fontSize: 18.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.35,
                    color: p.textPrimary,
                  ),
                ),
              ),
              if (timerState.isActive) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: p.accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    timerState.formattedLabel,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: p.accent,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: p.cardHover,
                  ),
                  child: Icon(
                    CupertinoIcons.xmark,
                    size: 14,
                    color: p.textSecondary,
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
                      label: tr('+5 phút', '+5 min'),
                      icon: CupertinoIcons.plus_circle,
                      color: p.textPrimary,
                      bgColor: p.isLight
                          ? Colors.black.withValues(alpha: 0.06)
                          : Colors.white.withValues(alpha: 0.09),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        state.addSleepTimerMinutes(5);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: _SleepPillButton(
                    label: tr('Hủy hẹn giờ', 'Cancel Timer'),
                    icon: CupertinoIcons.xmark_circle,
                    color: const Color(0xFFFF453A),
                    bgColor: const Color(0xFFFF453A).withValues(alpha: 0.14),
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      state.cancelSleepTimer();
                      Navigator.of(context).pop();
                    },
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: ColoredBox(
              color: p.isLight
                  ? Colors.black.withValues(alpha: 0.04)
                  : Colors.white.withValues(alpha: 0.05),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < _presets.length; i++) ...[
                    _SleepOptionTile(
                      label: '${_presets[i]} ${tr('phút', 'min')}',
                      icon: CupertinoIcons.timer,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        state.startSleepTimerMinutes(_presets[i]);
                        Navigator.of(context).pop();
                      },
                    ),
                    Divider(
                      height: 0.5,
                      thickness: 0.5,
                      indent: 46,
                      color: p.border,
                    ),
                  ],
                  _SleepOptionTile(
                    label: tr('Hết bài hát hiện tại', 'End of current track'),
                    icon: CupertinoIcons.music_note,
                    selected: timerState.mode == SleepTimerMode.endOfTrack,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      state.startSleepTimerEndOfTrack();
                      Navigator.of(context).pop();
                    },
                  ),
                  Divider(
                    height: 0.5,
                    thickness: 0.5,
                    indent: 46,
                    color: p.border,
                  ),
                  _SleepOptionTile(
                    label: tr('Tùy chỉnh (1 – 180 phút)', 'Custom (1 – 180 min)'),
                    icon: CupertinoIcons.slider_horizontal_3,
                    selected: _showCustom,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _showCustom = !_showCustom);
                    },
                  ),
                ],
              ),
            ),
          ),
          if (_showCustom) ...[
            const SizedBox(height: 14),
            Text(
              '${_customMinutes.round()} ${tr('phút', 'min')}',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: p.accent,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
                activeTrackColor: p.accent,
                inactiveTrackColor: p.border,
                thumbColor: Colors.white,
              ),
              child: Slider(
                min: 1,
                max: 180,
                divisions: 179,
                value: _customMinutes.clamp(1, 180),
                onChanged: (v) => setState(() => _customMinutes = v),
              ),
            ),
            SizedBox(
              height: 44,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: p.accent,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () {
                  HapticFeedback.selectionClick();
                  state.startSleepTimerMinutes(_customMinutes.round());
                  Navigator.of(context).pop();
                },
                child: Text(
                  tr('Bắt đầu hẹn giờ', 'Start Timer'),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ],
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
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: selected ? p.accent : p.textSecondary,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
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
}

class _SleepPillButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final Color bgColor;
  final VoidCallback onTap;

  const _SleepPillButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.bgColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: color,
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
