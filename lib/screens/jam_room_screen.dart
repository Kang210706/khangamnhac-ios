import 'dart:async';
import 'dart:math';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../services/khang_jam_service.dart';
import '../services/rust_music_engine.dart';
import '../theme/app_theme.dart';
import '../widgets/track_widgets.dart';

const Color _kJamLiveGreen = Color(0xFF34C759);
const Color _kJamHostGold = Color(0xFFFFD60A);
const Color _kJamLockAmber = Color(0xFFFF9F0A);
const Color _kJamDangerRed = Color(0xFFFF453A);

Future<void> openJamRoomScreen(BuildContext context) {
  HapticFeedback.lightImpact();
  return Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => const JamRoomScreen(embedded: false),
    ),
  );
}

class JamRoomScreen extends ConsumerStatefulWidget {
  final bool embedded;

  const JamRoomScreen({
    super.key,
    this.embedded = false,
  });

  @override
  ConsumerState<JamRoomScreen> createState() => _JamRoomScreenState();
}

class _JamRoomScreenState extends ConsumerState<JamRoomScreen> {
  final TextEditingController _nicknameCtrl = TextEditingController();
  final TextEditingController _roomNameCtrl = TextEditingController();
  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _chatCtrl = TextEditingController();
  final ScrollController _chatScrollCtrl = ScrollController();

  Timer? _searchDebounce;
  List<Track> _searchResults = const [];
  bool _isSearching = false;
  int _searchSeq = 0;

  double? _dragSeekSec;
  int _lastMsgCount = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_initSavedFields());
  }

  Future<void> _initSavedFields() async {
    final jam = KhangJamService.instance;
    final results = await Future.wait<String>([
      jam.loadSavedNickname(),
      jam.loadSavedRoomName(),
    ]);
    if (!mounted) return;
    final savedNick = results[0];
    final savedRoom = results[1];
    if (savedNick.isNotEmpty) {
      _nicknameCtrl.text = savedNick;
    } else {
      final user = ref.read(appStateProvider).authUser;
      if (user != null && user.displayName.trim().isNotEmpty) {
        _nicknameCtrl.text = user.displayName.trim();
      }
    }
    if (savedRoom.isNotEmpty) {
      _roomNameCtrl.text = savedRoom;
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _nicknameCtrl.dispose();
    _roomNameCtrl.dispose();
    _codeCtrl.dispose();
    _searchCtrl.dispose();
    _chatCtrl.dispose();
    _chatScrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleCreateRoom() async {
    HapticFeedback.mediumImpact();
    FocusScope.of(context).unfocus();
    final ok = await KhangJamService.instance.createRoom(
      _nicknameCtrl.text,
      roomName: _roomNameCtrl.text,
    );
    if (!mounted) return;
    if (ok) {
      final code = KhangJamService.instance.roomCode ?? '';
      ref.read(appStateProvider).showNotice('Đã mở phòng Khang Jam $code');
    }
  }

  Future<void> _handleJoinRoom() async {
    HapticFeedback.mediumImpact();
    FocusScope.of(context).unfocus();
    final ok = await KhangJamService.instance.joinRoom(
      _codeCtrl.text,
      _nicknameCtrl.text,
    );
    if (!mounted) return;
    if (ok) {
      final code = KhangJamService.instance.roomCode ?? '';
      ref.read(appStateProvider).showNotice('Đã vào phòng Khang Jam $code');
    }
  }

  Future<void> _pasteCodeFromClipboard() async {
    HapticFeedback.selectionClick();
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = (data?.text ?? '').trim();
    final clean = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (clean.isNotEmpty) {
      _codeCtrl.text = clean.length > 6 ? clean.substring(0, 6) : clean;
      _codeCtrl.selection = TextSelection.fromPosition(
        TextPosition(offset: _codeCtrl.text.length),
      );
    }
  }

  void _copyRoomCode(String code) {
    HapticFeedback.selectionClick();
    Clipboard.setData(ClipboardData(text: code));
    ref.read(appStateProvider).showNotice('Đã sao chép mã phòng $code');
  }

  void _shareRoomCode(String code, String roomName) {
    HapticFeedback.lightImpact();
    final label = roomName.trim().isNotEmpty ? '"$roomName" ' : '';
    unawaited(
      SharePlus.instance.share(
        ShareParams(
          text:
              'Vào nghe nhạc chung tại phòng Jam ${label}nhé! Mã phòng: $code',
        ),
      ),
    );
  }

  Future<void> _showRenameRoomDialog(String currentName) async {
    final ctrl = TextEditingController(text: currentName);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final p = ctx.palette;
        return AlertDialog(
          backgroundColor: p.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: Text(
            'Đổi tên phòng Jam',
            style: TextStyle(
              fontFamily: AppleTypography.displayFont,
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: p.textPrimary,
            ),
          ),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            maxLength: 48,
            style: TextStyle(color: p.textPrimary, fontSize: 15),
            decoration: InputDecoration(
              counterText: '',
              hintText: 'Tên phòng nhạc của bạn...',
              hintStyle: TextStyle(color: p.textSecondary.withValues(alpha: 0.6)),
              filled: true,
              fillColor: p.cardHover,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('Hủy', style: TextStyle(color: p.textSecondary)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: p.accent,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
              child: const Text('Lưu'),
            ),
          ],
        );
      },
    );
    ctrl.dispose();
    if (saved == null || saved.isEmpty || !mounted) return;
    final ok = await KhangJamService.instance.renameRoom(saved);
    if (ok && mounted) {
      _roomNameCtrl.text = saved;
      ref.read(appStateProvider).showNotice('Đã đổi tên phòng');
    }
  }

  void _onSearchChanged(String raw) {
    _searchDebounce?.cancel();
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      _searchSeq++;
      setState(() {
        _searchResults = const [];
        _isSearching = false;
      });
      return;
    }
    setState(() => _isSearching = true);
    final seq = ++_searchSeq;
    _searchDebounce = Timer(const Duration(milliseconds: 350), () async {
      final res = await RustMusicEngine.instance.searchTracks(trimmed);
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _searchResults = res.take(6).toList();
        _isSearching = false;
      });
    });
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    _searchSeq++;
    _searchCtrl.clear();
    setState(() {
      _searchResults = const [];
      _isSearching = false;
    });
  }

  Future<void> _addTrackToSharedQueue(Track track) async {
    HapticFeedback.lightImpact();
    final appState = ref.read(appStateProvider);
    final ok = await KhangJamService.instance.broadcastQueueAdd(track);
    if (!ok) {
      appState.showNotice('Host đã khóa quyền thêm/xóa bài cho Khách');
      return;
    }
    appState.addToQueue(track, showDefaultNotice: false);
    appState.showNotice('Đã thêm "${track.title}" vào hàng đợi Jam');
    if (mounted) _clearSearch();
  }

  Future<void> _removeTrackFromSharedQueue(Track track) async {
    HapticFeedback.selectionClick();
    final appState = ref.read(appStateProvider);
    final ok = await KhangJamService.instance.broadcastQueueRemove(track);
    if (!ok) {
      appState.showNotice('Host đã khóa quyền thêm/xóa bài cho Khách');
      return;
    }
    appState.removeFromQueue(track.id);
    appState.showNotice('Đã xóa "${track.title}" khỏi hàng đợi');
  }

  Future<void> _sendChat() async {
    final text = _chatCtrl.text.trim();
    if (text.isEmpty) return;
    _chatCtrl.clear();
    final ok = await KhangJamService.instance.broadcastChat(text);
    if (!ok && mounted) {
      final snap = KhangJamService.instance.snapshot;
      if (snap.role == JamRole.guest && !snap.permissions.allowChat) {
        ref.read(appStateProvider).showNotice('Host đã tắt chat trong phòng');
      }
    }
  }

  Future<void> _sendReaction(String emoji) async {
    HapticFeedback.selectionClick();
    final ok = await KhangJamService.instance.broadcastReaction(emoji);
    if (!ok && mounted) {
      final snap = KhangJamService.instance.snapshot;
      if (snap.role == JamRole.guest && !snap.permissions.allowReactions) {
        ref.read(appStateProvider).showNotice('Host đã tắt emoji trong phòng');
      }
    }
  }

  void _scrollChatToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_chatScrollCtrl.hasClients) return;
      _chatScrollCtrl.animateTo(
        _chatScrollCtrl.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  String _formatSec(double sec) {
    final total = max(0, sec.floor());
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  double _bottomPadding(BuildContext context) {
    final kb = MediaQuery.viewInsetsOf(context).bottom;
    if (widget.embedded) {
      return kb > 0 ? kb + 24 : 156;
    }
    return kb + 36;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final jam = ref.watch(jamProvider);
    final snap = jam.snapshot;

    if (snap.messages.length != _lastMsgCount) {
      _lastMsgCount = snap.messages.length;
      if (snap.isConnected) {
        _scrollChatToEnd();
      }
    }

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: widget.embedded
          ? null
          : AppBar(
              backgroundColor: p.canvas,
              elevation: 0,
              scrolledUnderElevation: 0,
              leading: IconButton(
                icon: Icon(CupertinoIcons.chevron_back, color: p.textPrimary),
                onPressed: () => Navigator.of(context).pop(),
              ),
              title: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: snap.isConnected ? _kJamLiveGreen : p.accent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Phòng Jam',
                    style: TextStyle(
                      fontFamily: AppleTypography.displayFont,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      color: p.textPrimary,
                    ),
                  ),
                ],
              ),
              centerTitle: true,
              actions: [
                if (snap.isConnected && snap.roomCode != null)
                  IconButton(
                    icon: Icon(
                      CupertinoIcons.share,
                      color: p.textPrimary,
                      size: 20,
                    ),
                    tooltip: 'Chia sẻ mã phòng',
                    onPressed: () =>
                        _shareRoomCode(snap.roomCode!, snap.roomName),
                  ),
              ],
            ),
      body: SafeArea(
        top: widget.embedded,
        bottom: !widget.embedded,
        child: snap.isConnected && snap.roomCode != null
            ? _buildLiveRoom(context, p, jam, snap)
            : _buildLobby(context, p, jam, snap),
      ),
    );
  }

  Widget _buildEmbeddedHeader(
    KhangPalette p,
    JamSnapshot snap, {
    Widget? trailing,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Phòng Jam',
                  style: TextStyle(
                    fontFamily: AppleTypography.displayFont,
                    fontSize: 31,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.8,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  snap.isConnected
                      ? '${snap.members.length} thành viên đang nghe chung'
                      : 'Nghe nhạc đồng bộ thời gian thực',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: snap.isConnected ? _kJamLiveGreen : p.textSecondary,
                    fontWeight:
                        snap.isConnected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _buildLobby(
    BuildContext context,
    KhangPalette p,
    KhangJamService jam,
    JamSnapshot snap,
  ) {
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(20, widget.embedded ? 14 : 10, 20, _bottomPadding(context)),
      children: [
        if (widget.embedded) _buildEmbeddedHeader(p, snap),
        // Hero card
        Container(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: p.isLight
                  ? [
                      p.panel,
                      p.accent.withValues(alpha: 0.08),
                    ]
                  : [
                      const Color(0xFF231317),
                      const Color(0xFF1C1C1E),
                    ],
            ),
            border: Border.all(
              color: p.isLight
                  ? p.border
                  : p.accent.withValues(alpha: 0.22),
              width: 0.7,
            ),
          ),
          child: Column(
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: p.accent.withValues(alpha: 0.16),
                  border: Border.all(
                    color: p.accent.withValues(alpha: 0.35),
                    width: 1,
                  ),
                ),
                child: Icon(
                  CupertinoIcons.person_2_fill,
                  color: p.accent,
                  size: 30,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Nghe cùng bạn bè',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AppleTypography.displayFont,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Đồng bộ phát/tạm dừng, tua nhạc, hàng đợi chung và chat trực tiếp giữa Desktop & Mobile.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.4,
                  color: p.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.center,
                children: [
                  _lobbyFeatureChip(p, CupertinoIcons.play_fill, 'Host điều khiển'),
                  _lobbyFeatureChip(p, CupertinoIcons.list_bullet, 'Hàng đợi chung'),
                  _lobbyFeatureChip(p, CupertinoIcons.shield_lefthalf_fill, 'Quản trị phòng'),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Create room card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: p.border, width: 0.6),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'TẠO PHÒNG MỚI',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                  color: p.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nicknameCtrl,
                maxLength: 28,
                onChanged: (_) => jam.clearError(),
                style: TextStyle(color: p.textPrimary, fontSize: 15),
                decoration: _inputDecoration(
                  p,
                  hint: 'Tên hiển thị của bạn (VD: Khang)',
                  icon: CupertinoIcons.person_fill,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _roomNameCtrl,
                maxLength: 48,
                onChanged: (_) => jam.clearError(),
                style: TextStyle(color: p.textPrimary, fontSize: 15),
                decoration: _inputDecoration(
                  p,
                  hint: 'Tên phòng tùy chọn (VD: Đêm chill cùng tụi mình)',
                  icon: CupertinoIcons.music_note_list,
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  key: const Key('jam_create_room_button'),
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: snap.isConnecting ? null : _handleCreateRoom,
                  icon: snap.isConnecting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(CupertinoIcons.plus_circle_fill, size: 19),
                  label: Text(
                    snap.isConnecting ? 'Đang kết nối...' : 'Tạo phòng Jam mới',
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Join room card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: p.border, width: 0.6),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'VÀO PHÒNG BẰNG MÃ 6 KÝ TỰ',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                  color: p.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _codeCtrl,
                      maxLength: 6,
                      textCapitalization: TextCapitalization.characters,
                      onChanged: (_) => jam.clearError(),
                      style: TextStyle(
                        color: p.textPrimary,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 3.8,
                      ),
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: 'ABC123',
                        hintStyle: TextStyle(
                          color: p.textSecondary.withValues(alpha: 0.35),
                          letterSpacing: 3.8,
                        ),
                        filled: true,
                        fillColor: p.cardHover,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: p.accent, width: 1.2),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    height: 52,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: p.textPrimary,
                        side: BorderSide(color: p.border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: _pasteCodeFromClipboard,
                      child: const Text(
                        'Dán',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  key: const Key('jam_join_room_button'),
                  style: FilledButton.styleFrom(
                    backgroundColor: p.cardHover,
                    foregroundColor: p.textPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: snap.isConnecting ? null : _handleJoinRoom,
                  icon: const Icon(
                    CupertinoIcons.arrow_right_circle_fill,
                    size: 18,
                  ),
                  label: const Text(
                    'Tham gia phòng',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (snap.error != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: _kJamDangerRed.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _kJamDangerRed.withValues(alpha: 0.35),
                width: 0.6,
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  CupertinoIcons.exclamationmark_circle_fill,
                  size: 17,
                  color: _kJamDangerRed,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    snap.error!,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _kJamDangerRed,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _lobbyFeatureChip(KhangPalette p, IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: p.isLight
            ? Colors.black.withValues(alpha: 0.04)
            : Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11.5, color: p.accent),
          const SizedBox(width: 5),
          Text(
            text,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: p.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _inputDecoration(
    KhangPalette p, {
    required String hint,
    required IconData icon,
  }) {
    return InputDecoration(
      counterText: '',
      hintText: hint,
      hintStyle: TextStyle(
        color: p.textSecondary.withValues(alpha: 0.6),
        fontSize: 14,
      ),
      prefixIcon: Icon(icon, color: p.textSecondary, size: 18),
      filled: true,
      fillColor: p.cardHover,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: p.accent, width: 1.2),
      ),
    );
  }

  Widget _buildLiveRoom(
    BuildContext context,
    KhangPalette p,
    KhangJamService jam,
    JamSnapshot snap,
  ) {
    final appState = ref.watch(appStateProvider);
    final track = appState.currentTrack;
    final isPlaying = appState.isPlaying;
    final isHost = snap.role == JamRole.host;
    final perms = snap.permissions;
    final canChat = isHost || perms.allowChat;
    final canReact = isHost || perms.allowReactions;
    final canQueue = isHost || perms.allowQueue;
    final code = snap.roomCode!;
    final pos = ref.watch(positionProvider).valueOrNull ?? appState.position;
    final dur = ref.watch(durationProvider).valueOrNull ?? appState.duration;
    final livePosSec = pos.inMilliseconds / 1000.0;
    final durSec = max(
      dur.inMilliseconds / 1000.0,
      (track?.duration ?? 0).toDouble(),
    );
    final double shownPosSec =
        (_dragSeekSec ?? livePosSec).clamp(0.0, max(1.0, durSec)).toDouble();
    final stageTint = appState.dominantArtworkColor;

    final upcomingQueue = track == null
        ? appState.queue.take(25).toList()
        : appState.queue
            .where((t) => canonicalJamTrackId(t.id) != canonicalJamTrackId(track.id))
            .take(25)
            .toList();

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(16, widget.embedded ? 12 : 6, 16, _bottomPadding(context)),
      children: [
        if (widget.embedded)
          _buildEmbeddedHeader(
            p,
            snap,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  style: IconButton.styleFrom(
                    backgroundColor: p.panel,
                  ),
                  icon: Icon(CupertinoIcons.share, size: 18, color: p.textPrimary),
                  tooltip: 'Chia sẻ mã phòng',
                  onPressed: () => _shareRoomCode(code, snap.roomName),
                ),
                const SizedBox(width: 6),
                TextButton(
                  style: TextButton.styleFrom(
                    backgroundColor: _kJamDangerRed.withValues(alpha: 0.14),
                    foregroundColor: _kJamDangerRed,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  onPressed: () {
                    HapticFeedback.mediumImpact();
                    unawaited(jam.leave());
                  },
                  child: const Text(
                    'Rời',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),

        // Room Identity Card
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: _kJamLiveGreen.withValues(alpha: 0.32),
              width: 0.8,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: _kJamLiveGreen,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            snap.roomName.isNotEmpty
                                ? snap.roomName
                                : 'Phòng Jam #$code',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AppleTypography.displayFont,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                        if (isHost)
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            iconSize: 16,
                            icon: Icon(
                              CupertinoIcons.pencil,
                              color: p.textSecondary,
                            ),
                            tooltip: 'Đổi tên phòng',
                            onPressed: () =>
                                _showRenameRoomDialog(snap.roomName),
                          ),
                      ],
                    ),
                  ),
                  if (!widget.embedded)
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: _kJamDangerRed,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () {
                        HapticFeedback.mediumImpact();
                        unawaited(jam.leave());
                      },
                      child: const Text(
                        'Rời phòng',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  GestureDetector(
                    onTap: () => _copyRoomCode(code),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: _kJamLiveGreen.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            CupertinoIcons.dot_radiowaves_left_right,
                            size: 13,
                            color: _kJamLiveGreen,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            code,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.8,
                              color: _kJamLiveGreen,
                            ),
                          ),
                          const SizedBox(width: 5),
                          const Icon(
                            CupertinoIcons.doc_on_doc,
                            size: 12.5,
                            color: _kJamLiveGreen,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: (isHost ? _kJamHostGold : p.cardHover)
                          .withValues(alpha: isHost ? 0.16 : 1.0),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isHost) ...[
                          const Icon(
                            Icons.workspace_premium_rounded,
                            size: 13,
                            color: _kJamHostGold,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          isHost ? 'Host · Chủ phòng' : 'Guest · Đang theo Host',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: isHost ? _kJamHostGold : p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Members Chips
        if (snap.members.isNotEmpty) ...[
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: snap.members.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                final m = snap.members[idx];
                final isMe = m.id == snap.myId;
                final mHost = m.role == JamRole.host;
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: p.panel,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: isMe
                          ? _kJamLiveGreen.withValues(alpha: 0.45)
                          : p.border,
                      width: 0.7,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                        radius: 10,
                        backgroundColor: mHost
                            ? _kJamHostGold.withValues(alpha: 0.25)
                            : p.accent.withValues(alpha: 0.2),
                        child: Text(
                          m.name.isEmpty ? '?' : m.name[0].toUpperCase(),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: mHost ? _kJamHostGold : p.accent,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        isMe ? '${m.name} (Bạn)' : m.name,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                      if (mHost) ...[
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.workspace_premium_rounded,
                          size: 13.5,
                          color: _kJamHostGold,
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
        ],

        // Host Moderation Bar OR Guest Active Lock Badges
        if (isHost) ...[
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            decoration: BoxDecoration(
              color: p.panel,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: p.border, width: 0.6),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      CupertinoIcons.shield_lefthalf_fill,
                      size: 13.5,
                      color: _kJamHostGold,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'QUYỀN CỦA KHÁCH TRONG PHÒNG',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.0,
                        color: p.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _buildModToggle(
                        p,
                        key: const Key('jam_toggle_chat'),
                        icon: perms.allowChat
                            ? CupertinoIcons.chat_bubble_fill
                            : CupertinoIcons.chat_bubble,
                        label: 'Chat',
                        enabled: perms.allowChat,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          unawaited(
                            jam.updatePermissions(allowChat: !perms.allowChat),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildModToggle(
                        p,
                        key: const Key('jam_toggle_reactions'),
                        icon: CupertinoIcons.smiley_fill,
                        label: 'Emoji',
                        enabled: perms.allowReactions,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          unawaited(
                            jam.updatePermissions(
                              allowReactions: !perms.allowReactions,
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildModToggle(
                        p,
                        key: const Key('jam_toggle_queue'),
                        icon: perms.allowQueue
                            ? CupertinoIcons.list_bullet
                            : CupertinoIcons.lock_fill,
                        label: 'Thêm/Xóa',
                        enabled: perms.allowQueue,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          unawaited(
                            jam.updatePermissions(
                              allowQueue: !perms.allowQueue,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ] else if (!perms.allowChat ||
            !perms.allowReactions ||
            !perms.allowQueue) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (!perms.allowChat) _guestLockBadge('Chat đã tắt'),
              if (!perms.allowReactions) _guestLockBadge('Emoji đã tắt'),
              if (!perms.allowQueue) _guestLockBadge('Thêm/Xóa bài đã khóa'),
            ],
          ),
          const SizedBox(height: 12),
        ],

        // Spotlight Stage Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: p.isLight
                  ? [
                      p.panel,
                      Color.lerp(p.panel, stageTint, 0.08)!,
                    ]
                  : [
                      Color.lerp(const Color(0xFF1C1C1E), stageTint, 0.26)!,
                      const Color(0xFF161618),
                    ],
            ),
            border: Border.all(
              color: Colors.white.withValues(alpha: p.isLight ? 0.0 : 0.08),
              width: 0.7,
            ),
          ),
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Row(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.35),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: ArtworkImage(
                          url: track?.artworkUrl ?? kFallbackArtwork,
                          size: 88,
                          borderRadius: 16,
                          memCacheSize: 220,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: (isPlaying ? _kJamLiveGreen : p.textSecondary)
                                    .withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    isPlaying
                                        ? CupertinoIcons.waveform
                                        : CupertinoIcons.pause_fill,
                                    size: 11,
                                    color: isPlaying
                                        ? _kJamLiveGreen
                                        : p.textSecondary,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    isPlaying ? 'ĐANG PHÁT' : 'ĐANG DỪNG',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.7,
                                      color: isPlaying
                                          ? _kJamLiveGreen
                                          : p.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              track?.title ?? 'Chưa phát bài hát nào',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AppleTypography.displayFont,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.35,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              track?.artist ??
                                  (isHost
                                      ? 'Chọn bài để bắt đầu phát cho phòng'
                                      : 'Đang chờ Host phát nhạc...'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: p.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (snap.reactions.isNotEmpty)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Align(
                          alignment: Alignment.topRight,
                          child: Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: snap.reactions
                                .skip(max(0, snap.reactions.length - 5))
                                .map(
                                  (r) => TweenAnimationBuilder<double>(
                                    key: ValueKey(r.id),
                                    tween: Tween(begin: 0.4, end: 1.0),
                                    duration: const Duration(milliseconds: 280),
                                    curve: Curves.easeOutBack,
                                    builder: (_, v, child) => Transform.scale(
                                      scale: v,
                                      child: child,
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(alpha: 0.65),
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        r.emoji,
                                        style: const TextStyle(fontSize: 17),
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),

              // Progress Bar
              Column(
                children: [
                  if (isHost && durSec > 1)
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 4.5,
                        thumbShape:
                            const RoundSliderThumbShape(enabledThumbRadius: 7),
                        activeTrackColor: p.accent,
                        inactiveTrackColor: Colors.white.withValues(
                          alpha: p.isLight ? 0.14 : 0.16,
                        ),
                        thumbColor: Colors.white,
                      ),
                      child: Slider(
                        min: 0,
                        max: durSec,
                        value: shownPosSec.clamp(0.0, durSec),
                        onChanged: (val) => setState(() => _dragSeekSec = val),
                        onChangeEnd: (val) {
                          setState(() => _dragSeekSec = null);
                          unawaited(
                            appState.seekTo(
                              Duration(milliseconds: (val * 1000).round()),
                            ),
                          );
                        },
                      ),
                    )
                  else
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: durSec > 0
                            ? (livePosSec / durSec).clamp(0.0, 1.0)
                            : 0.0,
                        minHeight: 4.5,
                        backgroundColor: p.isLight
                            ? Colors.black.withValues(alpha: 0.08)
                            : Colors.white.withValues(alpha: 0.14),
                        valueColor: AlwaysStoppedAnimation<Color>(p.accent),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _formatSec(shownPosSec),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: p.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        _formatSec(durSec),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: p.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Controls: Host vs Guest locked
              if (isHost)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: Icon(
                        CupertinoIcons.backward_fill,
                        color: p.textPrimary,
                        size: 26,
                      ),
                      onPressed: () => unawaited(appState.skipPrevious()),
                    ),
                    const SizedBox(width: 22),
                    GestureDetector(
                      onTap: () => unawaited(appState.togglePlayPause()),
                      child: Container(
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: p.accent,
                          boxShadow: [
                            BoxShadow(
                              color: p.accent.withValues(alpha: 0.35),
                              blurRadius: 16,
                              offset: const Offset(0, 5),
                            ),
                          ],
                        ),
                        child: Icon(
                          isPlaying
                              ? CupertinoIcons.pause_fill
                              : CupertinoIcons.play_fill,
                          color: Colors.white,
                          size: 26,
                        ),
                      ),
                    ),
                    const SizedBox(width: 22),
                    IconButton(
                      icon: Icon(
                        CupertinoIcons.forward_fill,
                        color: p.textPrimary,
                        size: 26,
                      ),
                      onPressed: () => unawaited(appState.skipNext()),
                    ),
                  ],
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: p.cardHover,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.lock_fill,
                            size: 12,
                            color: p.textSecondary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'Chỉ Host phát nhạc & tua',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: p.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _kJamLiveGreen,
                        side: BorderSide(
                          color: _kJamLiveGreen.withValues(alpha: 0.45),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        unawaited(jam.requestSync());
                        appState.showNotice('Đang đồng bộ lại với Host...');
                      },
                      icon: const Icon(CupertinoIcons.refresh, size: 14),
                      label: const Text(
                        'Đồng bộ lại',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 14),
              Divider(color: p.border, height: 1),
              const SizedBox(height: 10),

              // Quick Reactions Bar
              Opacity(
                opacity: canReact ? 1.0 : 0.36,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: kJamReactionEmojis
                      .map(
                        (emoji) => GestureDetector(
                          onTap: () => unawaited(_sendReaction(emoji)),
                          child: Container(
                            width: 44,
                            height: 40,
                            decoration: BoxDecoration(
                              color: p.isLight
                                  ? Colors.black.withValues(alpha: 0.05)
                                  : Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Center(
                              child: Text(
                                emoji,
                                style: const TextStyle(fontSize: 20),
                              ),
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
              if (!canReact) ...[
                const SizedBox(height: 6),
                const Text(
                  'Host đã tắt thả emoji cho Khách',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: _kJamLockAmber,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),

        // Inline Shared Queue + Inline Search
        Row(
          children: [
            Text(
              'HÀNG ĐỢI CHUNG',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.1,
                color: p.textSecondary,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: p.panel,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '${upcomingQueue.length}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: p.textSecondary,
                ),
              ),
            ),
            const Spacer(),
            if (!canQueue) _guestLockBadge('Chỉ xem'),
          ],
        ),
        const SizedBox(height: 8),

        Container(
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: p.border, width: 0.6),
          ),
          child: Column(
            children: [
              // Inline Search Bar directly inside the Jam Room
              Padding(
                padding: const EdgeInsets.all(12),
                child: canQueue
                    ? TextField(
                        key: const Key('jam_inline_search_input'),
                        controller: _searchCtrl,
                        onChanged: _onSearchChanged,
                        style: TextStyle(color: p.textPrimary, fontSize: 14),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: 'Tìm bài hát để thêm vào hàng đợi...',
                          hintStyle: TextStyle(
                            color: p.textSecondary.withValues(alpha: 0.6),
                            fontSize: 13.5,
                          ),
                          prefixIcon: Icon(
                            CupertinoIcons.search,
                            size: 18,
                            color: p.textSecondary,
                          ),
                          suffixIcon: _isSearching
                              ? Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: p.accent,
                                    ),
                                  ),
                                )
                              : (_searchCtrl.text.isNotEmpty
                                  ? IconButton(
                                      icon: Icon(
                                        CupertinoIcons.xmark_circle_fill,
                                        size: 17,
                                        color: p.textSecondary,
                                      ),
                                      onPressed: _clearSearch,
                                    )
                                  : null),
                          filled: true,
                          fillColor: p.cardHover,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 11,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      )
                    : Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: _kJamLockAmber.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              CupertinoIcons.lock_fill,
                              size: 13.5,
                              color: _kJamLockAmber,
                            ),
                            SizedBox(width: 6),
                            Text(
                              'Host đã khóa quyền thêm/xóa bài cho Khách',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: _kJamLockAmber,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),

              // Inline live search results
              if (canQueue && _searchResults.isNotEmpty) ...[
                Divider(height: 0.5, thickness: 0.5, color: p.border),
                ColoredBox(
                  color: p.isLight
                      ? Colors.black.withValues(alpha: 0.025)
                      : Colors.white.withValues(alpha: 0.03),
                  child: Column(
                    children: [
                      for (var i = 0; i < _searchResults.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 0.5,
                            thickness: 0.5,
                            indent: 62,
                            color: p.border,
                          ),
                        _buildSearchResultTile(p, _searchResults[i]),
                      ],
                    ],
                  ),
                ),
              ],

              Divider(height: 0.5, thickness: 0.5, color: p.border),

              if (upcomingQueue.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    canQueue
                        ? 'Chưa có bài tiếp theo. Gõ tên bài ở ô tìm kiếm phía trên để cùng xây hàng đợi!'
                        : 'Chưa có bài tiếp theo trong hàng đợi.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: p.textSecondary),
                  ),
                )
              else
                Column(
                  children: [
                    for (var i = 0; i < upcomingQueue.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 0.5,
                          thickness: 0.5,
                          indent: 62,
                          color: p.border,
                        ),
                      _buildQueueTile(
                        p,
                        jam,
                        appState,
                        upcomingQueue[i],
                        isHost,
                        canQueue,
                      ),
                    ],
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // Live Room Chat
        Row(
          children: [
            Text(
              'CHAT PHÒNG TRỰC TIẾP',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.1,
                color: p.textSecondary,
              ),
            ),
            const Spacer(),
            if (!canChat) _guestLockBadge('Đã khóa chat'),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          height: 270,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: p.border, width: 0.6),
          ),
          child: Column(
            children: [
              Expanded(
                child: snap.messages.isEmpty
                    ? Center(
                        child: Text(
                          'Gửi lời chào tới mọi người trong phòng nào!',
                          style: TextStyle(
                            fontSize: 13,
                            color: p.textSecondary,
                          ),
                        ),
                      )
                    : ListView.separated(
                        controller: _chatScrollCtrl,
                        physics: const BouncingScrollPhysics(),
                        itemCount: snap.messages.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, idx) {
                          final msg = snap.messages[idx];
                          if (msg.system) {
                            return Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: p.cardHover,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '${msg.sender} ${msg.text}',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: p.textSecondary,
                                  ),
                                ),
                              ),
                            );
                          }
                          final isMine = msg.sender == snap.myName;
                          return Align(
                            alignment: isMine
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Column(
                              crossAxisAlignment: isMine
                                  ? CrossAxisAlignment.end
                                  : CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: Text(
                                    msg.sender,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: p.textSecondary,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Container(
                                  constraints: const BoxConstraints(
                                    maxWidth: 260,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isMine
                                        ? p.accent.withValues(alpha: 0.22)
                                        : p.cardHover,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Text(
                                    msg.text,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 10),
              if (canChat)
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _chatCtrl,
                        maxLength: 240,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => unawaited(_sendChat()),
                        style: TextStyle(color: p.textPrimary, fontSize: 14),
                        decoration: InputDecoration(
                          counterText: '',
                          isDense: true,
                          hintText: 'Nhập tin nhắn...',
                          hintStyle: TextStyle(
                            color: p.textSecondary.withValues(alpha: 0.6),
                          ),
                          filled: true,
                          fillColor: p.cardHover,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 42,
                      height: 42,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          padding: EdgeInsets.zero,
                          backgroundColor: p.accent,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => unawaited(_sendChat()),
                        child: const Icon(
                          CupertinoIcons.paperplane_fill,
                          size: 17,
                        ),
                      ),
                    ),
                  ],
                )
              else
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: _kJamLockAmber.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        CupertinoIcons.lock_fill,
                        size: 13.5,
                        color: _kJamLockAmber,
                      ),
                      SizedBox(width: 6),
                      Text(
                        'Host đã tạm khóa chat trong phòng này',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: _kJamLockAmber,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildModToggle(
    KhangPalette p, {
    Key? key,
    required IconData icon,
    required String label,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    final activeColor = enabled ? _kJamLiveGreen : _kJamLockAmber;
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        decoration: BoxDecoration(
          color: activeColor.withValues(alpha: enabled ? 0.14 : 0.12),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: activeColor.withValues(alpha: 0.42),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 14, color: activeColor),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: activeColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _guestLockBadge(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: _kJamLockAmber.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: _kJamLockAmber.withValues(alpha: 0.35),
          width: 0.6,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            CupertinoIcons.lock_fill,
            size: 10.5,
            color: _kJamLockAmber,
          ),
          const SizedBox(width: 4),
          Text(
            text,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: _kJamLockAmber,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchResultTile(KhangPalette p, Track track) {
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      leading: ArtworkImage(
        url: track.artworkUrl,
        size: 38,
        borderRadius: 8,
        memCacheSize: 96,
      ),
      title: Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          color: p.textPrimary,
        ),
      ),
      subtitle: Text(
        track.artist,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11.5, color: p.textSecondary),
      ),
      trailing: IconButton(
        icon: Icon(
          CupertinoIcons.plus_circle_fill,
          color: p.accent,
          size: 22,
        ),
        tooltip: 'Thêm vào hàng đợi chung',
        onPressed: () => unawaited(_addTrackToSharedQueue(track)),
      ),
      onTap: () => unawaited(_addTrackToSharedQueue(track)),
    );
  }

  Widget _buildQueueTile(
    KhangPalette p,
    KhangJamService jam,
    AppState appState,
    Track track,
    bool isHost,
    bool canQueue,
  ) {
    final author = jam.queueAuthorFor(track.id);
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      leading: ArtworkImage(
        url: track.artworkUrl,
        size: 40,
        borderRadius: 8,
        memCacheSize: 100,
      ),
      title: Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          color: p.textPrimary,
        ),
      ),
      subtitle: Text(
        author != null ? '${track.artist} · Thêm bởi $author' : track.artist,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11.5, color: p.textSecondary),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isHost)
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(
                CupertinoIcons.play_circle,
                color: p.accent,
                size: 21,
              ),
              tooltip: 'Phát bài này',
              onPressed: () => unawaited(appState.playTrack(track)),
            ),
          if (canQueue)
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(
                CupertinoIcons.xmark_circle,
                color: p.textSecondary,
                size: 19,
              ),
              tooltip: 'Xóa khỏi hàng đợi',
              onPressed: () => unawaited(_removeTrackFromSharedQueue(track)),
            ),
        ],
      ),
      onTap: isHost ? () => unawaited(appState.playTrack(track)) : null,
    );
  }
}
