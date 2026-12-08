import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';

Future<void> showPlaylistImportSheet(BuildContext context, AppState state) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _PlaylistImportSheet(state: state),
  );
}

class _PlaylistImportSheet extends StatefulWidget {
  final AppState state;
  const _PlaylistImportSheet({required this.state});

  @override
  State<_PlaylistImportSheet> createState() => _PlaylistImportSheetState();
}

class _PlaylistImportSheetState extends State<_PlaylistImportSheet> {
  final TextEditingController _controller = TextEditingController();
  String _selectedPlatform = 'spotify';
  bool _loading = false;
  bool _success = false;
  bool _queueingDownloads = false;
  String? _feedback;
  List<Track> _importedTracks = const [];
  String _importedName = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _detectedPlatform {
    final u = _controller.text.trim().toLowerCase();
    if (u.contains('spotify') || u.contains('spoti.fi')) return 'spotify';
    if (u.contains('youtube.com') || u.contains('youtu.be')) return 'youtube';
    if (u.contains('soundcloud.com') || u.contains('snd.click')) {
      return 'soundcloud';
    }
    return _selectedPlatform;
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isNotEmpty) {
      _controller.text = text;
      setState(() {
        _feedback = null;
        _success = false;
      });
    }
  }

  Future<void> _submit() async {
    final url = _controller.text.trim();
    if (url.isEmpty) {
      setState(() {
        _success = false;
        _feedback =
            'Vui lòng dán liên kết playlist Spotify, YouTube / YT Music hoặc SoundCloud.';
      });
      return;
    }

    setState(() {
      _loading = true;
      _success = false;
      _importedTracks = const [];
      _feedback = 'Đang đọc danh sách phát và lấy thông tin từng bài hát...';
    });

    final res = await widget.state.importPlaylistFromUrl(url);
    if (!mounted) return;

    if (!res.ok) {
      setState(() {
        _loading = false;
        _success = false;
        _feedback = res.message ??
            'Không thể nhập playlist này. Hãy đảm bảo playlist ở chế độ công khai.';
      });
      return;
    }

    final msg = res.updated
        ? (res.addedCount > 0
            ? 'Đã cập nhật "${res.name}" (+${res.addedCount} bài mới, tổng ${res.totalCount} bài).'
            : '"${res.name}" đã có đầy đủ bài hát (${res.totalCount} bài).')
        : 'Đã nhập playlist "${res.name}" (${res.totalCount} bài hát).';

    setState(() {
      _loading = false;
      _success = true;
      _feedback = msg;
      _importedTracks = res.tracks;
      _importedName = res.name ?? 'Playlist';
    });
  }

  Future<void> _downloadAllImported() async {
    if (_importedTracks.isEmpty || _queueingDownloads) return;
    setState(() => _queueingDownloads = true);
    var queued = 0;
    for (final tr in _importedTracks) {
      if (!widget.state.downloadedTrackIds.contains(tr.id)) {
        widget.state.downloadTrack(tr);
        queued++;
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          queued > 0
              ? 'Đang tải xuống $queued bài hát từ "$_importedName"...'
              : 'Tất cả bài hát trong "$_importedName" đã được tải sẵn.',
        ),
      ),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final platform = _detectedPlatform;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: p.border, width: 0.8),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4.5,
                  decoration: BoxDecoration(
                    color: p.textSecondary.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Nhập Playlist từ liên kết',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Hỗ trợ Spotify, YouTube / YT Music & SoundCloud',
                          style: TextStyle(
                            fontSize: 12,
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(CupertinoIcons.xmark_circle_fill,
                        color: p.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _PlatformChip(
                    label: 'Spotify',
                    color: const Color(0xFF1DB954),
                    active: platform == 'spotify',
                    onTap: () => setState(() => _selectedPlatform = 'spotify'),
                  ),
                  _PlatformChip(
                    label: 'YouTube / YT Music',
                    color: const Color(0xFFFF0033),
                    active: platform == 'youtube',
                    onTap: () => setState(() => _selectedPlatform = 'youtube'),
                  ),
                  _PlatformChip(
                    label: 'SoundCloud',
                    color: const Color(0xFFFF5500),
                    active: platform == 'soundcloud',
                    onTap: () =>
                        setState(() => _selectedPlatform = 'soundcloud'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                decoration: BoxDecoration(
                  color: p.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.border),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                child: Row(
                  children: [
                    Icon(CupertinoIcons.link,
                        size: 18, color: p.textSecondary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) => _submit(),
                        style: TextStyle(color: p.textPrimary, fontSize: 13.5),
                        decoration: InputDecoration(
                          hintText: platform == 'spotify'
                              ? 'https://open.spotify.com/playlist/...'
                              : platform == 'youtube'
                                  ? 'https://www.youtube.com/playlist?list=...'
                                  : 'https://soundcloud.com/.../sets/...',
                          hintStyle: TextStyle(
                            color: p.textSecondary.withValues(alpha: 0.65),
                            fontSize: 13,
                          ),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _pasteFromClipboard,
                      icon: Icon(CupertinoIcons.doc_on_clipboard,
                          size: 15, color: p.accent),
                      label: Text('Dán',
                          style: TextStyle(
                              color: p.accent, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
              ),
              if (_feedback != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _loading
                        ? p.card
                        : (_success
                            ? const Color(0xFF1DB954).withValues(alpha: 0.14)
                            : const Color(0xFFFF453A).withValues(alpha: 0.14)),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _loading
                          ? p.border
                          : (_success
                              ? const Color(0xFF1DB954).withValues(alpha: 0.45)
                              : const Color(0xFFFF453A)
                                  .withValues(alpha: 0.45)),
                    ),
                  ),
                  child: Row(
                    children: [
                      if (_loading)
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: p.accent,
                          ),
                        )
                      else
                        Icon(
                          _success
                              ? CupertinoIcons.check_mark_circled_solid
                              : CupertinoIcons.exclamationmark_circle_fill,
                          size: 18,
                          color: _success
                              ? const Color(0xFF1DB954)
                              : const Color(0xFFFF453A),
                        ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _feedback!,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: p.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _loading ? null : _submit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: p.accent,
                        foregroundColor: p.accentContrast,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        _loading ? 'Đang nhập...' : 'Nhập Playlist',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                  if (_success && _importedTracks.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      onPressed:
                          _queueingDownloads ? null : _downloadAllImported,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: p.card,
                        foregroundColor: p.textPrimary,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: p.border),
                        ),
                      ),
                      icon: const Icon(CupertinoIcons.arrow_down_circle,
                          size: 18),
                      label: const Text('Tải offline',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlatformChip extends StatelessWidget {
  final String label;
  final Color color;
  final bool active;
  final VoidCallback onTap;

  const _PlatformChip({
    required this.label,
    required this.color,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? color.withValues(alpha: 0.18) : p.card,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? color.withValues(alpha: 0.7) : p.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: active ? color : p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
