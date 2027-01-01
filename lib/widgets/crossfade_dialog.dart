import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import 'glass_components.dart';

Future<void> showCrossfadeDialog(BuildContext context) {
  HapticFeedback.lightImpact();
  return showAppleCenterDialog<void>(
    context: context,
    maxWidth: 356,
    builder: (_) => const _CrossfadeDialogBody(),
  );
}

class _CrossfadeDialogBody extends ConsumerStatefulWidget {
  const _CrossfadeDialogBody();

  @override
  ConsumerState<_CrossfadeDialogBody> createState() =>
      _CrossfadeDialogBodyState();
}

class _CrossfadeDialogBodyState extends ConsumerState<_CrossfadeDialogBody> {
  int _lastHapticSec = -1;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final enabled = state.crossfadeEnabled && state.crossfadeDuration > 0;
    final duration = enabled ? state.crossfadeDuration.clamp(1, 12) : 4;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Crossfade',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.35,
                    color: p.textPrimary,
                  ),
                ),
              ),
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
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: p.isLight
                  ? Colors.black.withValues(alpha: 0.04)
                  : Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Chuyển bài mượt', 'Smooth Crossfade'),
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w500,
                      color: p.textPrimary,
                    ),
                  ),
                ),
                CupertinoSwitch(
                  key: const Key('crossfade_switch'),
                  value: enabled,
                  activeTrackColor: p.accent,
                  onChanged: (val) {
                    HapticFeedback.selectionClick();
                    if (val) {
                      final next = state.crossfadeDuration > 0
                          ? state.crossfadeDuration
                          : 4;
                      state.setCrossfadeDuration(next);
                    } else {
                      state.setCrossfadeEnabled(false);
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Text(
            enabled
                ? '$duration ${tr('giây', 'sec')}'
                : tr('Đang tắt', 'Off'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.8,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: enabled ? p.accent : p.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
              activeTrackColor: enabled ? p.accent : p.textSecondary,
              inactiveTrackColor: p.border,
              thumbColor: Colors.white,
            ),
            child: Slider(
              key: const Key('crossfade_slider'),
              min: 1,
              max: 12,
              divisions: 11,
              value: duration.toDouble(),
              onChanged: enabled
                  ? (v) {
                      final rounded = v.round();
                      if (rounded != _lastHapticSec) {
                        _lastHapticSec = rounded;
                        HapticFeedback.selectionClick();
                      }
                      state.setCrossfadeDuration(rounded);
                    }
                  : null,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '1s',
                  style: TextStyle(
                    fontSize: 12,
                    color: p.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  '12s',
                  style: TextStyle(
                    fontSize: 12,
                    color: p.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            tr(
              'Hòa trộn mượt mà giữa cuối bài hiện tại và đầu bài tiếp theo để nhạc không bị ngắt quãng.',
              'Blends the end of the current song into the start of the next for gapless listening.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: p.textSecondary,
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            height: 46,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: p.accent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                ),
              ),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                tr('Xong', 'Done'),
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
