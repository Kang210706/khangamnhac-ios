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

Future<void> openJamRoomScreen(BuildContext context) {
  HapticFeedback.lightImpact();
  return Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => const JamRoomScreen(),
    ),
  );
}

class JamRoomScreen extends ConsumerStatefulWidget {
  const JamRoomScreen({super.key});

  @override
  ConsumerState<JamRoomScreen> createState() => _JamRoomScreenState();
}

class _JamRoomScreenState extends ConsumerState<JamRoomScreen> {
  final TextEditingController _nicknameCtrl = TextEditingController();
  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _chatCtrl = TextEditingController();
  final ScrollController _chatScrollCtrl = ScrollController();
  int _lastMsgCount = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_initNickname());
  }

  Future<void> _initNickname() async {
    final saved = await KhangJamService.instance.loadSavedNickname();
    if (!mounted) return;
    if (saved.isNotEmpty) {
      _nicknameCtrl.text = saved;
      return;
    }
    final user = ref.read(appStateProvider).authUser;
    if (user != null && user.displayName.trim().isNotEmpty) {
      _nicknameCtrl.text = user.displayName.trim();
    }
  }

  @override
  void dispose() {
    _nicknameCtrl.dispose();
    _codeCtrl.dispose();
    _chatCtrl.dispose();
    _chatScrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleCreateRoom() async {
    HapticFeedback.mediumImpact();
    FocusScope.of(context).unfocus();
    final ok = await KhangJamService.instance.createRoom(_nicknameCtrl.text);
    if (!mounted) return;
    if (ok) {
      final code = KhangJamService.instance.roomCode ?? '';
      ref
          .read(appStateProvider)
          .showNotice('Đã mở phòng Khang Jam $code');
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
      ref
          .read(appStateProvider)
          .showNotice('Đã vào phòng Khang Jam $code');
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

  void _shareRoomCode(String code) {
    HapticFeedback.lightImpact();
    unawaited(
      SharePlus.instance.share(
        ShareParams(
          text:
              'Vào nghe nhạc chung trên Khang Jam nhé! Mã phòng: $code',
        ),
      ),
    );
  }

  void _openAddTrackSheet() {
    HapticFeedback.lightImpact();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _JamTrackSearchSheet(),
    );
  }

  void _sendChat() {
    final text = _chatCtrl.text.trim();
    if (text.isEmpty) return;
    _chatCtrl.clear();
    unawaited(KhangJamService.instance.broadcastChat(text));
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
      appBar: AppBar(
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
              'Khang Jam',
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
              icon: Icon(CupertinoIcons.share, color: p.textPrimary, size: 20),
              tooltip: 'Chia sẻ mã phòng',
              onPressed: () => _shareRoomCode(snap.roomCode!),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: snap.isConnected && snap.roomCode != null
            ? _buildLiveRoom(context, p, jam, snap)
            : _buildLobby(context, p, jam, snap),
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
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 36,
      ),
      children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: p.border, width: 0.6),
          ),
          child: Column(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: p.accent.withValues(alpha: 0.14),
                ),
                child: Icon(
                  CupertinoIcons.person_2_fill,
                  color: p.accent,
                  size: 28,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Nghe nhạc chung thời gian thực',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AppleTypography.displayFont,
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Đồng bộ 100% với bản Desktop. Tạo phòng mới làm Host hoặc nhập mã 6 ký tự từ bạn bè.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.4,
                  color: p.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'TÊN HIỂN THỊ',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
            color: p.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _nicknameCtrl,
          maxLength: 28,
          onChanged: (_) => jam.clearError(),
          style: TextStyle(color: p.textPrimary, fontSize: 15),
          decoration: InputDecoration(
            counterText: '',
            hintText: 'Ví dụ: Khang, Minh Anh...',
            hintStyle: TextStyle(color: p.textSecondary.withValues(alpha: 0.6)),
            prefixIcon: Icon(CupertinoIcons.person, color: p.textSecondary, size: 19),
            filled: true,
            fillColor: p.panel,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: p.border, width: 0.6),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: p.border, width: 0.6),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: p.accent, width: 1.2),
            ),
          ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          height: 50,
          child: FilledButton.icon(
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
              style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(child: Divider(color: p.border, height: 1)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                'HOẶC VÀO PHÒNG CÓ SẴN',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                  color: p.textSecondary,
                ),
              ),
            ),
            Expanded(child: Divider(color: p.border, height: 1)),
          ],
        ),
        const SizedBox(height: 16),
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
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 3.5,
                ),
                decoration: InputDecoration(
                  counterText: '',
                  hintText: 'ABC123',
                  hintStyle: TextStyle(
                    color: p.textSecondary.withValues(alpha: 0.4),
                    letterSpacing: 3.5,
                  ),
                  filled: true,
                  fillColor: p.panel,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: p.border, width: 0.6),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: p.border, width: 0.6),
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
              height: 54,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: p.textPrimary,
                  side: BorderSide(color: p.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: _pasteCodeFromClipboard,
                child: const Text('Dán', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 48,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: p.textPrimary,
              backgroundColor: p.panel,
              side: BorderSide(color: p.border, width: 0.8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onPressed: snap.isConnecting ? null : _handleJoinRoom,
            icon: const Icon(CupertinoIcons.arrow_right_circle_fill, size: 18),
            label: const Text(
              'Vào phòng bằng mã',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        if (snap.error != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: const Color(0xFFFF453A).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: const Color(0xFFFF453A).withValues(alpha: 0.35),
                width: 0.6,
              ),
            ),
            child: Text(
              snap.error!,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFFFF453A),
              ),
            ),
          ),
        ],
      ],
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
    final code = snap.roomCode!;
    final pos = ref.watch(positionProvider).valueOrNull ?? appState.position;
    final dur = ref.watch(durationProvider).valueOrNull ?? appState.duration;
    final posSec = pos.inMilliseconds / 1000.0;
    final durSec = max(
      dur.inMilliseconds / 1000.0,
      (track?.duration ?? 0).toDouble(),
    );

    final upcomingQueue = track == null
        ? appState.queue.take(12).toList()
        : appState.queue.where((t) => t.id != track.id).take(12).toList();

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        MediaQuery.viewInsetsOf(context).bottom + 28,
      ),
      children: [
        // Room Header Pill + Leave
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _kJamLiveGreen.withValues(alpha: 0.3), width: 0.8),
          ),
          child: Row(
            children: [
              GestureDetector(
                onTap: () => _copyRoomCode(code),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: _kJamLiveGreen.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Icon(CupertinoIcons.dot_radiowaves_left_right,
                              size: 13, color: _kJamLiveGreen),
                          const SizedBox(width: 5),
                          Text(
                            code,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 2.0,
                              color: _kJamLiveGreen,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(CupertinoIcons.doc_on_doc,
                        size: 15, color: p.textSecondary),
                  ],
                ),
              ),
              const Spacer(),
              Text(
                isHost ? 'Host' : 'Guest',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isHost ? const Color(0xFFFFD60A) : p.textSecondary,
                ),
              ),
              const SizedBox(width: 10),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFFF453A),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () {
                  HapticFeedback.mediumImpact();
                  unawaited(jam.leave());
                },
                child: const Text(
                  'Rời phòng',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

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
                        backgroundColor: m.role == JamRole.host
                            ? const Color(0xFFFFD60A).withValues(alpha: 0.25)
                            : p.accent.withValues(alpha: 0.2),
                        child: Text(
                          m.name.isEmpty ? '?' : m.name[0].toUpperCase(),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: m.role == JamRole.host
                                ? const Color(0xFFFFD60A)
                                : p.accent,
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
                      if (m.role == JamRole.host) ...[
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.workspace_premium_rounded,
                          size: 14,
                          color: Color(0xFFFFD60A),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Now Playing Stage + Floating Reactions
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: p.border, width: 0.6),
          ),
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  Row(
                    children: [
                      ArtworkImage(
                        url: track?.artworkUrl ?? kFallbackArtwork,
                        size: 74,
                        borderRadius: 14,
                        memCacheSize: 180,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              track?.title ?? 'Chưa phát bài hát nào',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AppleTypography.displayFont,
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 3),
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
              const SizedBox(height: 14),
              // Progress Bar
              Column(
                children: [
                  if (isHost && durSec > 1)
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 4,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                        activeTrackColor: p.accent,
                        inactiveTrackColor: p.border,
                        thumbColor: Colors.white,
                      ),
                      child: Slider(
                        min: 0,
                        max: durSec,
                        value: posSec.clamp(0.0, durSec),
                        onChangeEnd: (val) {
                          unawaited(
                            appState.seekTo(
                              Duration(milliseconds: (val * 1000).round()),
                            ),
                          );
                        },
                        onChanged: (_) {},
                      ),
                    )
                  else
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: durSec > 0 ? (posSec / durSec).clamp(0.0, 1.0) : 0.0,
                        minHeight: 4,
                        backgroundColor: p.border,
                        valueColor: AlwaysStoppedAnimation<Color>(p.accent),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _formatSec(posSec),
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
              const SizedBox(height: 10),
              // Controls based on role
              if (isHost)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: Icon(CupertinoIcons.backward_fill,
                          color: p.textPrimary, size: 24),
                      onPressed: () => unawaited(appState.skipPrevious()),
                    ),
                    const SizedBox(width: 18),
                    GestureDetector(
                      onTap: () => unawaited(appState.togglePlayPause()),
                      child: Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: p.accent,
                        ),
                        child: Icon(
                          isPlaying
                              ? CupertinoIcons.pause_fill
                              : CupertinoIcons.play_fill,
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                    ),
                    const SizedBox(width: 18),
                    IconButton(
                      icon: Icon(CupertinoIcons.forward_fill,
                          color: p.textPrimary, size: 24),
                      onPressed: () => unawaited(appState.skipNext()),
                    ),
                  ],
                )
              else
                SizedBox(
                  height: 40,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kJamLiveGreen,
                      side: BorderSide(color: _kJamLiveGreen.withValues(alpha: 0.45)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      unawaited(jam.requestSync());
                      appState.showNotice('Đang đồng bộ lại với Host...');
                    },
                    icon: const Icon(CupertinoIcons.refresh, size: 15),
                    label: const Text(
                      'Đồng bộ lại',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Divider(color: p.border, height: 1),
              const SizedBox(height: 10),
              // Quick Reactions Bar
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: kJamReactionEmojis
                    .map(
                      (emoji) => GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          unawaited(jam.broadcastReaction(emoji));
                        },
                        child: Container(
                          width: 42,
                          height: 40,
                          decoration: BoxDecoration(
                            color: p.cardHover,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Center(
                            child: Text(emoji, style: const TextStyle(fontSize: 20)),
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Shared Queue Section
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
            const Spacer(),
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: p.accent,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _openAddTrackSheet,
              icon: const Icon(CupertinoIcons.plus_circle_fill, size: 16),
              label: const Text(
                'Thêm bài',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.border, width: 0.6),
          ),
          child: upcomingQueue.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    'Chưa có bài tiếp theo. Bấm "Thêm bài" để cùng nhau xây hàng đợi!',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: p.textSecondary),
                  ),
                )
              : Column(
                  children: [
                    for (var i = 0; i < upcomingQueue.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 0.5,
                          thickness: 0.5,
                          indent: 62,
                          color: p.border,
                        ),
                      _buildQueueTile(p, jam, appState, upcomingQueue[i], isHost),
                    ],
                  ],
                ),
        ),
        const SizedBox(height: 18),

        // Live Room Chat
        Text(
          'CHAT PHÒNG TRỰC TIẾP',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.1,
            color: p.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          height: 280,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.border, width: 0.6),
          ),
          child: Column(
            children: [
              Expanded(
                child: snap.messages.isEmpty
                    ? Center(
                        child: Text(
                          'Gửi lời chào tới mọi người trong phòng nào!',
                          style: TextStyle(fontSize: 13, color: p.textSecondary),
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
                                  padding: const EdgeInsets.symmetric(horizontal: 4),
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
                                  constraints: const BoxConstraints(maxWidth: 260),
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
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _chatCtrl,
                      maxLength: 240,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendChat(),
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
                      onPressed: _sendChat,
                      child: const Icon(CupertinoIcons.paperplane_fill, size: 17),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildQueueTile(
    KhangPalette p,
    KhangJamService jam,
    AppState appState,
    Track track,
    bool isHost,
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
      trailing: isHost
          ? IconButton(
              icon: Icon(CupertinoIcons.play_circle, color: p.accent, size: 22),
              onPressed: () => unawaited(appState.playTrack(track)),
            )
          : null,
      onTap: isHost ? () => unawaited(appState.playTrack(track)) : null,
    );
  }
}

class _JamTrackSearchSheet extends ConsumerStatefulWidget {
  const _JamTrackSearchSheet();

  @override
  ConsumerState<_JamTrackSearchSheet> createState() =>
      _JamTrackSearchSheetState();
}

class _JamTrackSearchSheetState extends ConsumerState<_JamTrackSearchSheet> {
  final TextEditingController _queryCtrl = TextEditingController();
  Timer? _debounce;
  List<Track> _results = const [];
  bool _loading = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _queryCtrl.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _results = const [];
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      final res = await RustMusicEngine.instance.searchTracks(trimmed);
      if (!mounted) return;
      setState(() {
        _results = res;
        _loading = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      height: MediaQuery.sizeOf(context).height * 0.72,
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: p.border, width: 0.7),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: p.textSecondary.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              child: TextField(
                controller: _queryCtrl,
                autofocus: true,
                onChanged: _onChanged,
                style: TextStyle(color: p.textPrimary, fontSize: 15),
                decoration: InputDecoration(
                  hintText: 'Tìm bài hát thêm vào Jam...',
                  hintStyle: TextStyle(
                    color: p.textSecondary.withValues(alpha: 0.6),
                  ),
                  prefixIcon: Icon(CupertinoIcons.search,
                      color: p.textSecondary, size: 19),
                  filled: true,
                  fillColor: p.cardHover,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? Center(
                      child: CircularProgressIndicator(color: p.accent, strokeWidth: 2),
                    )
                  : _results.isEmpty
                      ? Center(
                          child: Text(
                            _queryCtrl.text.trim().isEmpty
                                ? 'Nhập tên bài hát hoặc ca sĩ'
                                : 'Không tìm thấy kết quả',
                            style: TextStyle(fontSize: 13.5, color: p.textSecondary),
                          ),
                        )
                      : ListView.separated(
                          physics: const BouncingScrollPhysics(),
                          itemCount: _results.length,
                          separatorBuilder: (_, __) => Divider(
                            height: 0.5,
                            indent: 68,
                            color: p.border,
                          ),
                          itemBuilder: (_, idx) {
                            final track = _results[idx];
                            return ListTile(
                              leading: ArtworkImage(
                                url: track.artworkUrl,
                                size: 42,
                                borderRadius: 8,
                                memCacheSize: 100,
                              ),
                              title: Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: p.textPrimary,
                                ),
                              ),
                              subtitle: Text(
                                track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.textSecondary,
                                ),
                              ),
                              trailing: Icon(
                                CupertinoIcons.plus_circle_fill,
                                color: p.accent,
                                size: 22,
                              ),
                              onTap: () {
                                HapticFeedback.lightImpact();
                                unawaited(
                                  KhangJamService.instance
                                      .broadcastQueueAdd(track),
                                );
                                ref
                                    .read(appStateProvider)
                                    .addToQueue(track, showDefaultNotice: false);
                                ref.read(appStateProvider).showNotice(
                                      'Đã thêm "${track.title}" vào hàng đợi Jam',
                                    );
                                Navigator.of(context).pop();
                              },
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
