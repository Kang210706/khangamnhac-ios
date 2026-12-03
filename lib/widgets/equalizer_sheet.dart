import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import 'glass_components.dart';

const Map<String, List<double>> kEqualizerPresets = {
  'Mặc định': [0.0, 0.0, 0.0, 0.0, 0.0],
  'Bass Boost': [6.0, 4.0, 0.0, 1.0, 2.0],
  'Sôi động': [3.0, 2.0, 1.0, 3.0, 4.0],
  'Vang / Acoustic': [1.0, 2.0, 4.0, 3.0, 2.0],
  'Chill / Đêm khuya': [2.0, 1.0, -1.0, -2.0, -1.0],
};

const List<String> kEqBandLabels = ['60Hz', '230Hz', '910Hz', '3.6kHz', '14kHz'];

Future<void> showEqualizerSheet(BuildContext context) {
  HapticFeedback.lightImpact();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.56),
    builder: (_) => const _EqualizerBottomSheet(),
  );
}

class _EqualizerBottomSheet extends ConsumerWidget {
  const _EqualizerBottomSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final isLight = p.isLight;
    final eqEnabled = ref.watch(appStateProvider.select((s) => s.eqEnabled));
    final eqPreset = ref.watch(appStateProvider.select((s) => s.eqPreset));
    final eqBands = ref.watch(appStateProvider.select((s) => s.eqBands));
    final state = ref.read(appStateProvider);

    return ResponsiveCenter(
      maxWidth: 520,
      child: Container(
        decoration: BoxDecoration(
          color: isLight ? const Color(0xFFF9F9FB) : const Color(0xFF121215),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          border: Border(
            top: BorderSide(
              color: isLight
                  ? Colors.black.withValues(alpha: 0.08)
                  : Colors.white.withValues(alpha: 0.14),
              width: 0.8,
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4.5,
                    decoration: BoxDecoration(
                      color: p.textSecondary.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: p.accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        Icons.graphic_eq_rounded,
                        size: 22,
                        color: p.accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Bộ chỉnh âm (Equalizer)',
                            style: TextStyle(
                              fontFamily: AppleTypography.displayFont,
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: p.textPrimary,
                            ),
                          ),
                          Text(
                            eqEnabled ? 'Đang bật • $eqPreset' : 'Đang tắt',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: eqEnabled ? p.accent : p.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    CupertinoSwitch(
                      value: eqEnabled,
                      activeTrackColor: const Color(0xFF30D158),
                      onChanged: state.setEqEnabled,
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ...kEqualizerPresets.entries.map((entry) {
                      final selected = eqPreset == entry.key;
                      return InteractiveFilterChip(
                        label: entry.key,
                        selected: selected,
                        onTap: () => state.setEqPreset(entry.key, entry.value),
                      );
                    }),
                    if (eqPreset == 'Tùy chỉnh')
                      const InteractiveFilterChip(
                        label: 'Tùy chỉnh',
                        selected: true,
                        onTap: _noop,
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                Opacity(
                  opacity: eqEnabled ? 1.0 : 0.45,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
                    decoration: BoxDecoration(
                      color: isLight
                          ? Colors.white
                          : const Color(0xFF1C1C1E),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: p.border),
                    ),
                    child: SizedBox(
                      height: 210,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: List.generate(5, (i) {
                          final val = i < eqBands.length ? eqBands[i] : 0.0;
                          final labelDb = val >= 0
                              ? '+${val.round()}dB'
                              : '${val.round()}dB';
                          return Expanded(
                            child: Column(
                              children: [
                                Text(
                                  labelDb,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: val == 0
                                        ? p.textSecondary
                                        : p.accent,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Expanded(
                                  child: RotatedBox(
                                    quarterTurns: 3,
                                    child: SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: 4,
                                        thumbShape: const RoundSliderThumbShape(
                                          enabledThumbRadius: 7,
                                        ),
                                        overlayShape:
                                            const RoundSliderOverlayShape(
                                          overlayRadius: 14,
                                        ),
                                      ),
                                      child: Slider(
                                        value: val.clamp(-6.0, 6.0),
                                        min: -6.0,
                                        max: 6.0,
                                        divisions: 12,
                                        activeColor: p.accent,
                                        inactiveColor: p.textSecondary
                                            .withValues(alpha: 0.25),
                                        onChanged: (v) =>
                                            state.setEqBand(i, v),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  kEqBandLabels[i],
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: p.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void _noop() {}
