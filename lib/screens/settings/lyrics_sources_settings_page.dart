import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';
import '../../utils/app_strings.dart';
import '../../widgets/glass_components.dart';

class LyricsSourcesSettingsPage extends ConsumerWidget {
  const LyricsSourcesSettingsPage({super.key});

  String _sourceSubtitle(String id) {
    switch (id) {
      case 'lrclib':
        return tr('Đồng bộ thời gian thực độ chính xác cao', 'High-accuracy synced lyrics');
      case 'kugou':
        return tr('Kho nhạc Việt & châu Á phong phú', 'Rich Vietnamese & Asian catalog');
      case 'netease':
        return tr('Nhiều bản lời LRC chuẩn', 'Standard LRC community lyrics');
      case 'qqmusic':
        return tr('Đồng bộ nhanh cho nhạc Hoa / Pop', 'Fast sync for C-Pop / Pop');
      case 'youtube-timedtext':
        return tr('Phụ đề gốc từ video YouTube', 'Native YouTube captions');
      case 'youtube-music':
        return tr('Lời bài hát từ YouTube Music', 'YouTube Music lyrics');
      case 'lyrics-ovh':
        return tr('Lời văn bản dự phòng', 'Plain-text fallback');
      default:
        return '';
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final sources = state.lyricsSources;

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        backgroundColor: p.canvas,
        foregroundColor: p.textPrimary,
        title: Text(
          tr('Nguồn lời bài hát', 'Lyrics Sources'),
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        centerTitle: true,
      ),
      body: ResponsiveCenter(
        maxWidth: 720,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                tr('THỨ TỰ ƯU TIÊN (KÉO ĐỂ SẮP XẾP)', 'PRIORITY ORDER (DRAG TO REORDER)'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.35,
                  color: p.textSecondary,
                ),
              ),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ColoredBox(
                color: p.panel,
                child: ReorderableListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: sources.length,
                  onReorder: (oldIndex, newIndex) {
                    HapticFeedback.selectionClick();
                    state.moveLyricsSource(oldIndex, newIndex);
                  },
                  itemBuilder: (context, index) {
                    final src = sources[index];
                    return Column(
                      key: ValueKey('lyric_src_${src.id}'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (index > 0)
                          Divider(
                            height: 0.5,
                            thickness: 0.5,
                            indent: 46,
                            color: p.border,
                          ),
                        ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 56),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                ReorderableDragStartListener(
                                  index: index,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 12),
                                    child: Icon(
                                      CupertinoIcons.line_horizontal_3,
                                      size: 20,
                                      color: p.textSecondary,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        src.label,
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w500,
                                          color: src.enabled
                                              ? p.textPrimary
                                              : p.textSecondary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        _sourceSubtitle(src.id),
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: p.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                CupertinoSwitch(
                                  value: src.enabled,
                                  activeTrackColor: p.accent,
                                  onChanged: (_) {
                                    HapticFeedback.selectionClick();
                                    state.toggleLyricsSource(src.id);
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Text(
                tr(
                  'Khang Music truy vấn song song 7 nguồn lời bài hát qua lõi Rust và ưu tiên bản đồng bộ thời gian thực theo thứ tự bạn sắp xếp.',
                  'Khang Music queries all 7 lyrics sources in parallel via the Rust core and prefers synced lyrics following your order.',
                ),
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: p.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
