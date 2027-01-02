import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';
import '../../utils/app_strings.dart';
import '../../widgets/glass_components.dart';
import '../../widgets/track_widgets.dart';

/// Bottom-anchored queue sheet with drag-to-reorder and autoplay radio toggle.
void showNowPlayingQueueSheet(BuildContext context) {
  final p = context.palette;
  final topInset = MediaQuery.viewPaddingOf(context).top;
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => Consumer(
      builder: (ctx, ref, __) {
        final state = ref.watch(appStateProvider);
        final queue = state.queue;
        final autoplayRadio = state.autoplayRadioEnabled;
        final isLoadingRadio = state.isLoadingRadioQueue;
        return Padding(
          padding: EdgeInsets.only(top: topInset > 0 ? 16 : 24),
          child: ResponsiveCenter(
            maxWidth: 640,
            alignment: Alignment.bottomCenter,
            heightFactor: 1.0,
            child: Container(
              height: MediaQuery.of(context).size.height * 0.72,
              decoration: BoxDecoration(
                color: p.isLight
                    ? const Color(0xFAFFFFFF)
                    : const Color(0xF7141416),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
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
                child: Column(
                  children: [
                    const SizedBox(height: 12),
                    Container(
                      width: 36,
                      height: 5,
                      decoration: BoxDecoration(
                        color: p.textSecondary.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(2.5),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 12, 12, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${tr('Danh sách chờ', 'Up Next')} (${queue.length})',
                              style: TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: p.textPrimary,
                              ),
                            ),
                          ),
                          if (queue.length > 1)
                            TextButton(
                              onPressed: () => ref
                                  .read(appStateProvider)
                                  .clearUpcomingQueue(),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                tr('Xóa', 'Clear'),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.textSecondary,
                                ),
                              ),
                            ),
                          IconButton(
                            icon: Icon(
                              CupertinoIcons.xmark_circle_fill,
                              size: 22,
                              color: p.textSecondary.withValues(alpha: 0.75),
                            ),
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 14, 10),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            tr('Tự động gợi ý vô tận', 'Infinite Autoplay'),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: p.textSecondary,
                            ),
                          ),
                          Transform.scale(
                            scale: 0.85,
                            child: CupertinoSwitch(
                              value: autoplayRadio,
                              activeTrackColor: p.accent,
                              onChanged: (v) => ref
                                  .read(appStateProvider)
                                  .setAutoplayRadioEnabled(v),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(color: p.border, height: 0.5),
                    Expanded(
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (n) {
                          if (autoplayRadio &&
                              !isLoadingRadio &&
                              n.metrics.pixels >=
                                  n.metrics.maxScrollExtent - 220) {
                            ref.read(appStateProvider).loadMoreRadioTracks();
                          }
                          return false;
                        },
                        child: ReorderableListView.builder(
                          buildDefaultDragHandles: false,
                          physics: const BouncingScrollPhysics(
                            parent: AlwaysScrollableScrollPhysics(),
                          ),
                          padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
                          itemCount: queue.length,
                          onReorder: (oldIndex, newIndex) {
                            HapticFeedback.selectionClick();
                            ref
                                .read(appStateProvider)
                                .reorderQueue(oldIndex, newIndex);
                          },
                          footer: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            child: Center(
                              child: isLoadingRadio
                                  ? SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: p.accent,
                                      ),
                                    )
                                  : TextButton.icon(
                                      onPressed: () => ref
                                          .read(appStateProvider)
                                          .loadMoreRadioTracks(),
                                      icon: Icon(
                                        CupertinoIcons.sparkles,
                                        size: 15,
                                        color: p.accent,
                                      ),
                                      label: Text(
                                        tr(
                                          'Gợi ý thêm bài tương tự',
                                          'Load Similar Tracks',
                                        ),
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: p.accent,
                                        ),
                                      ),
                                    ),
                            ),
                          ),
                          itemBuilder: (_, idx) {
                            final t = queue[idx];
                            return Material(
                              key: ValueKey('queue_item_${t.id}_$idx'),
                              color: Colors.transparent,
                              child: Row(
                                children: [
                                  ReorderableDragStartListener(
                                    index: idx,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 14,
                                      ),
                                      child: Icon(
                                        CupertinoIcons.line_horizontal_3,
                                        size: 17,
                                        color: p.textSecondary
                                            .withValues(alpha: 0.65),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: TrackTile(
                                      track: t,
                                      contextQueue: queue,
                                      appleMusicStyle: true,
                                      trailing: IconButton(
                                        icon: Icon(
                                          CupertinoIcons.xmark,
                                          size: 16,
                                          color: p.textSecondary,
                                        ),
                                        onPressed: () => ref
                                            .read(appStateProvider)
                                            .removeFromQueue(t.id),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}
