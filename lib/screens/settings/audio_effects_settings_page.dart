import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/app_state.dart';
import '../../services/dsp_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/app_strings.dart';
import '../../widgets/glass_components.dart';

class AudioEffectsSettingsPage extends ConsumerWidget {
  const AudioEffectsSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final dsp = state.dspConfig;

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        backgroundColor: p.canvas,
        foregroundColor: p.textPrimary,
        title: Text(
          tr('Chất lượng & Hiệu ứng', 'Audio & Effects'),
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        centerTitle: true,
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            onPressed: () {
              HapticFeedback.mediumImpact();
              state.resetDsp();
            },
            child: Text(
              tr('Đặt lại', 'Reset'),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: p.accent,
              ),
            ),
          ),
        ],
      ),
      body: ResponsiveCenter(
        maxWidth: 720,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
          children: [
            AppleGroupedSection(
              header: 'EQUALIZER (10 BAND)',
              footer: tr(
                'Trên iOS, lõi Rust remux luồng âm thanh sang M4A giúp MTAudioProcessingTap hoạt động trên toàn bộ bài hát YouTube và SoundCloud.',
                'On iOS, the Rust core remuxes streams to progressive M4A so MTAudioProcessingTap processes all YouTube and SoundCloud tracks.',
              ),
              children: [
                AppleSettingsTile(
                  icon: CupertinoIcons.slider_horizontal_3,
                  iconBgColor: p.accent,
                  title: tr('Bật Equalizer', 'Enable Equalizer'),
                  trailing: CupertinoSwitch(
                    value: dsp.eqEnabled,
                    activeTrackColor: p.accent,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      state.setEqEnabled(v);
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                  child: SizedBox(
                    height: 34,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: DspService.eqPresets.keys.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) {
                        final name = DspService.eqPresets.keys.elementAt(idx);
                        final selected = dsp.eqEnabled && dsp.eqPreset == name;
                        return InteractiveFilterChip(
                          label: name,
                          selected: selected,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            state.setEqPreset(name);
                          },
                        );
                      },
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
                  child: Column(
                    children: List.generate(10, (idx) {
                      final val = idx < dsp.eqBands.length
                          ? dsp.eqBands[idx]
                          : 0.0;
                      return SizedBox(
                        height: 34,
                        child: Row(
                          children: [
                            SizedBox(
                              width: 34,
                              child: Text(
                                DspService.eqLabels[idx],
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.textSecondary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                            Expanded(
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 3,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 7,
                                  ),
                                  overlayShape: const RoundSliderOverlayShape(
                                    overlayRadius: 14,
                                  ),
                                  activeTrackColor:
                                      dsp.eqEnabled ? p.accent : p.textSecondary,
                                  inactiveTrackColor: p.border,
                                  thumbColor: Colors.white,
                                ),
                                child: Slider(
                                  min: -12,
                                  max: 12,
                                  divisions: 24,
                                  value: val.clamp(-12.0, 12.0),
                                  onChanged: (v) => state.setEqBand(idx, v),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 44,
                              child: Text(
                                '${val >= 0 ? '+' : ''}${val.round()} dB',
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: dsp.eqEnabled
                                      ? p.textPrimary
                                      : p.textSecondary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ),
                ),
              ],
            ),
            AppleGroupedSection(
              header: tr('KHÔNG GIAN & TĂNG CƯỜNG', 'SPATIAL & ENHANCEMENT'),
              children: [
                AppleSettingsTile(
                  icon: CupertinoIcons.sparkles,
                  iconBgColor: const Color(0xFF5E5CE6),
                  title: tr('Vang không gian (Reverb)', 'Spatial Reverb'),
                  trailing: CupertinoSwitch(
                    value: dsp.reverbEnabled,
                    activeTrackColor: p.accent,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      state.setReverbEnabled(v);
                    },
                  ),
                ),
                if (dsp.reverbEnabled)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                    child: CupertinoSlidingSegmentedControl<String>(
                      groupValue: dsp.reverbMode,
                      backgroundColor: p.cardHover,
                      thumbColor: p.accent,
                      children: {
                        'room': Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            tr('Phòng', 'Room'),
                            style: TextStyle(
                              fontSize: 13,
                              color: dsp.reverbMode == 'room'
                                  ? Colors.white
                                  : p.textPrimary,
                            ),
                          ),
                        ),
                        'hall': Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            tr('Hội trường', 'Hall'),
                            style: TextStyle(
                              fontSize: 13,
                              color: dsp.reverbMode == 'hall'
                                  ? Colors.white
                                  : p.textPrimary,
                            ),
                          ),
                        ),
                        'plate': Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            'Plate',
                            style: TextStyle(
                              fontSize: 13,
                              color: dsp.reverbMode == 'plate'
                                  ? Colors.white
                                  : p.textPrimary,
                            ),
                          ),
                        ),
                      },
                      onValueChanged: (v) {
                        if (v != null) {
                          HapticFeedback.selectionClick();
                          state.setReverbMode(v);
                        }
                      },
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Bass Boost',
                            style: TextStyle(
                              fontSize: 15,
                              color: p.textPrimary,
                            ),
                          ),
                          Text(
                            '${(dsp.bassBoost / 10).round()}%',
                            style: TextStyle(
                              fontSize: 13,
                              color: p.textSecondary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        min: 0,
                        max: 1000,
                        value: dsp.bassBoost.toDouble().clamp(0, 1000),
                        activeColor: p.accent,
                        onChanged: (v) => state.setBassBoost(v.round()),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            tr('Tăng âm lượng (Loudness)', 'Loudness Gain'),
                            style: TextStyle(
                              fontSize: 15,
                              color: p.textPrimary,
                            ),
                          ),
                          Text(
                            '+${(dsp.loudnessGainMb / 100).toStringAsFixed(1)} dB',
                            style: TextStyle(
                              fontSize: 13,
                              color: p.textSecondary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        min: 0,
                        max: 600,
                        value: dsp.loudnessGainMb.toDouble().clamp(0, 600),
                        activeColor: p.accent,
                        onChanged: (v) => state.setLoudnessGain(v.round()),
                      ),
                    ],
                  ),
                ),
                AppleSettingsTile(
                  icon: CupertinoIcons.headphones,
                  iconBgColor: const Color(0xFFFF9500),
                  title: tr('Âm thanh vòm 8D', '8D Spatial Audio'),
                  subtitle: tr('Xoay âm trường nhẹ quanh tai nghe', 'Gentle panning for headphones'),
                  trailing: CupertinoSwitch(
                    value: dsp.audio8DEnabled,
                    activeTrackColor: p.accent,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      state.setAudio8DEnabled(v);
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
