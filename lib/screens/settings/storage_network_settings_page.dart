import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../../providers/app_state.dart';
import '../../services/rust_music_engine.dart';
import '../../theme/app_theme.dart';
import '../../utils/app_strings.dart';
import '../../widgets/glass_components.dart';

class StorageNetworkSettingsPage extends ConsumerStatefulWidget {
  const StorageNetworkSettingsPage({super.key});

  @override
  ConsumerState<StorageNetworkSettingsPage> createState() =>
      _StorageNetworkSettingsPageState();
}

class _StorageNetworkSettingsPageState
    extends ConsumerState<StorageNetworkSettingsPage> {
  RustCacheStats _rustStats = const RustCacheStats();
  double _offlineMb = 0.0;
  bool _loading = true;
  bool _clearing = false;
  bool _testingNet = false;
  RustNetworkTestResult? _netResult;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    try {
      final stats = await ref.read(appStateProvider).getRustCacheStats();
      final docDir = await getApplicationDocumentsDirectory();
      final offlineDir = Directory('${docDir.path}/offline_music');
      int offlineBytes = 0;
      if (await offlineDir.exists()) {
        await for (final entity
            in offlineDir.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            try {
              offlineBytes += await entity.length();
            } catch (_) {}
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _rustStats = stats;
        _offlineMb = offlineBytes / (1024 * 1024);
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _clearCache() async {
    if (_clearing) return;
    HapticFeedback.mediumImpact();
    setState(() => _clearing = true);
    try {
      final state = ref.read(appStateProvider);
      await state.clearRustCache();
      final tempDir = await getTemporaryDirectory();
      const legacyDirs = [
        'audio_cache_v2',
        'smart_enc_cache_v4',
        'audio_cache',
        'head_cache',
        'smart_enc_cache_v3',
        'smart_enc_cache',
      ];
      for (final name in legacyDirs) {
        final dir = Directory('${tempDir.path}/$name');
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
    await _loadStats();
    if (!mounted) return;
    setState(() => _clearing = false);
    ref.read(appStateProvider).showNotice(
          tr('Đã dọn sạch bộ nhớ đệm Rust', 'Cleared Rust cache'),
        );
  }

  Future<void> _runNetworkTest() async {
    if (_testingNet) return;
    HapticFeedback.selectionClick();
    setState(() {
      _testingNet = true;
      _netResult = null;
    });
    final res = await ref.read(appStateProvider).testRustConnection();
    if (!mounted) return;
    setState(() {
      _testingNet = false;
      _netResult = res;
    });
  }

  String _fmtMb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        backgroundColor: p.canvas,
        foregroundColor: p.textPrimary,
        title: Text(
          tr('Lưu trữ & Mạng', 'Storage & Network'),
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
            AppleGroupedSection(
              header: tr('BỘ NHỚ ĐỆM LÕI RUST', 'RUST CORE CACHE'),
              footer: tr(
                'Giới hạn tự động: RAM LRU 48 MB (tối đa 10 bài) và Disk LRU 150 MB. Các bài hát đã tải ngoại tuyến không bị ảnh hưởng khi xóa bộ nhớ đệm.',
                'Auto limits: 48 MB RAM LRU (up to 10 tracks) and 150 MB Disk LRU. Offline downloads are preserved when clearing cache.',
              ),
              children: [
                AppleSettingsTile(
                  icon: Icons.memory_rounded,
                  iconBgColor: const Color(0xFF5E5CE6),
                  title: tr('Bộ nhớ đệm RAM', 'RAM Cache'),
                  valueText: _loading
                      ? '...'
                      : '${_fmtMb(_rustStats.ramBytes)} (${_rustStats.ramTracks})',
                ),
                AppleSettingsTile(
                  icon: CupertinoIcons.tray_full_fill,
                  iconBgColor: const Color(0xFF30B0C7),
                  title: tr('Bộ nhớ đệm ổ đĩa (Disk)', 'Disk Cache'),
                  valueText: _loading
                      ? '...'
                      : '${_fmtMb(_rustStats.diskBytes)} (${_rustStats.diskTracks})',
                ),
                AppleSettingsTile(
                  icon: CupertinoIcons.arrow_down_circle_fill,
                  iconBgColor: const Color(0xFF34C759),
                  title: tr('Nhạc tải ngoại tuyến', 'Offline Downloads'),
                  valueText: _loading
                      ? '...'
                      : '${_offlineMb.toStringAsFixed(1)} MB (${state.downloads.length})',
                ),
                AppleSettingsTile(
                  icon: CupertinoIcons.trash_fill,
                  iconBgColor: const Color(0xFFFF453A),
                  title: _clearing
                      ? tr('Đang dọn bộ nhớ đệm...', 'Clearing cache...')
                      : tr('Xóa bộ nhớ đệm tạm thời', 'Clear Temporary Cache'),
                  titleColor: const Color(0xFFFF453A),
                  trailing: _clearing
                      ? const CupertinoActivityIndicator(radius: 9)
                      : null,
                  onTap: _clearing ? null : _clearCache,
                ),
              ],
            ),
            AppleGroupedSection(
              header: tr('KẾT NỐI PHÁT NHẠC', 'STREAMING NETWORK'),
              footer: tr(
                'Khi bật dự phòng, lõi Rust sẽ tự động chuyển sang SoundCloud HLS nếu luồng YouTube gặp sự cố mạng.',
                'When enabled, the Rust core automatically falls back to SoundCloud HLS if YouTube playback is disrupted.',
              ),
              children: [
                AppleSettingsTile(
                  icon: CupertinoIcons.arrow_branch,
                  iconBgColor: const Color(0xFFFF9500),
                  title: tr('Nguồn dự phòng SoundCloud', 'SoundCloud Fallback'),
                  trailing: CupertinoSwitch(
                    value: state.backupStreamEnabled,
                    activeTrackColor: p.accent,
                    onChanged: state.setBackupStreamEnabled,
                  ),
                ),
                AppleSettingsTile(
                  icon: CupertinoIcons.speedometer,
                  iconBgColor: p.accent,
                  title: _testingNet
                      ? tr('Đang kiểm tra độ trễ...', 'Testing latency...')
                      : tr('Kiểm tra kết nối Rust Core', 'Test Rust Core Connection'),
                  subtitle: _netResult == null
                      ? null
                      : (_netResult!.ok
                          ? '${_netResult!.latencyMs} ms • HTTP ${_netResult!.status}'
                          : _netResult!.message),
                  trailing: _testingNet
                      ? const CupertinoActivityIndicator(radius: 9)
                      : (_netResult != null
                          ? Icon(
                              _netResult!.ok
                                  ? CupertinoIcons.check_mark_circled_solid
                                  : CupertinoIcons.xmark_circle_fill,
                              size: 20,
                              color: _netResult!.ok
                                  ? const Color(0xFF34C759)
                                  : const Color(0xFFFF453A),
                            )
                          : null),
                  onTap: _testingNet ? null : _runNetworkTest,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
