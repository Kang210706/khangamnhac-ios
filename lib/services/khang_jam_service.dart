import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/music_models.dart';
import '../utils/high_res_artwork.dart';
import 'rust_music_engine.dart';
import 'supabase_sync_service.dart';

enum JamRole { host, guest }

const List<String> kJamReactionEmojis = ['🔥', '❤️', '😭', '✨', '🎵', '👏'];

const String _kJamCodeChars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const String _kJamNicknamePrefsKey = 'khang_jam_nickname';
const String _kJamRoomNamePrefsKey = 'khang_jam_room_name';
const int _kJamMaxMessages = 60;
const int _kJamMaxReactions = 16;
const int _kJamMaxSyncedQueue = 25;
const Duration _kJamReactionLifetime = Duration(milliseconds: 2600);
const Duration _kJamConnectTimeout = Duration(seconds: 9);

final RegExp _kControlCharsRegex = RegExp(r'[\x00-\x1F\x7F]');
final RegExp _kValidRoomCodeRegex = RegExp(r'^[A-Z0-9]{6}$');
final RegExp _kNonAlnumRegex = RegExp(r'[^A-Z0-9]');

class JamPermissions {
  final bool allowChat;
  final bool allowReactions;
  final bool allowQueue;

  const JamPermissions({
    this.allowChat = true,
    this.allowReactions = true,
    this.allowQueue = true,
  });

  static const JamPermissions defaults = JamPermissions();

  JamPermissions copyWith({
    bool? allowChat,
    bool? allowReactions,
    bool? allowQueue,
  }) {
    return JamPermissions(
      allowChat: allowChat ?? this.allowChat,
      allowReactions: allowReactions ?? this.allowReactions,
      allowQueue: allowQueue ?? this.allowQueue,
    );
  }

  Map<String, dynamic> toJson() => {
        'allowChat': allowChat,
        'allowReactions': allowReactions,
        'allowQueue': allowQueue,
      };

  static JamPermissions fromJson(
    dynamic raw, {
    JamPermissions fallback = defaults,
  }) {
    if (raw is! Map) return fallback;
    return JamPermissions(
      allowChat:
          raw['allowChat'] is bool ? raw['allowChat'] as bool : fallback.allowChat,
      allowReactions: raw['allowReactions'] is bool
          ? raw['allowReactions'] as bool
          : fallback.allowReactions,
      allowQueue: raw['allowQueue'] is bool
          ? raw['allowQueue'] as bool
          : fallback.allowQueue,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is JamPermissions &&
          other.allowChat == allowChat &&
          other.allowReactions == allowReactions &&
          other.allowQueue == allowQueue);

  @override
  int get hashCode => Object.hash(allowChat, allowReactions, allowQueue);
}

bool canGuestPerformAction(
  JamSnapshot snap, {
  required bool permissionFlag,
}) {
  return snap.role != JamRole.guest || permissionFlag;
}

/// Generates a 6-character uppercase room code matching Desktop (`0/O/1/I` excluded).
String generateJamRoomCode([Random? rng]) {
  final random = rng ?? Random.secure();
  final buf = StringBuffer();
  for (var i = 0; i < 6; i++) {
    buf.write(_kJamCodeChars[random.nextInt(_kJamCodeChars.length)]);
  }
  return buf.toString();
}

/// Returns uppercase 6-char room code or empty string if invalid.
String sanitizeJamRoomCode(String raw) {
  final cleaned = raw.trim().toUpperCase().replaceAll(_kNonAlnumRegex, '');
  if (cleaned.length != 6 || !_kValidRoomCodeRegex.hasMatch(cleaned)) {
    return '';
  }
  return cleaned;
}

String sanitizeJamNickname(String raw, {String fallback = 'Khách'}) {
  final cleaned = raw.replaceAll(_kControlCharsRegex, '').trim();
  if (cleaned.isEmpty) return fallback;
  return cleaned.length > 28 ? cleaned.substring(0, 28) : cleaned;
}

String sanitizeJamRoomName(String raw, {String fallback = ''}) {
  final cleaned = raw.replaceAll(_kControlCharsRegex, '').trim();
  if (cleaned.isEmpty) return fallback;
  return cleaned.length > 48 ? cleaned.substring(0, 48) : cleaned;
}

String sanitizeJamChatText(String raw) {
  final cleaned = raw.replaceAll(_kControlCharsRegex, '').trim();
  if (cleaned.isEmpty) return '';
  return cleaned.length > 240 ? cleaned.substring(0, 240) : cleaned;
}

/// Canonicalizes track IDs for Mobile equality checks (`yt-` stripped; `sc-`/`itunes-`/`sp-` kept).
String canonicalJamTrackId(String rawId) {
  final id = rawId.trim();
  if (id.startsWith('yt-') && id.length > 3) {
    return id.substring(3);
  }
  return id;
}

/// Serializes a [Track] for Desktop compatibility (`yt-` prefix added for 11-char YT IDs).
Map<String, dynamic> serializeJamTrack(Track track) {
  final safeArt = _sanitizeHttpUrl(track.artworkUrl) ?? kFallbackArtwork;
  final map = <String, dynamic>{
    'id': RustMusicEngine.toRustTrackId(track),
    'title': _clampString(track.title, 200),
    'artist': _clampString(track.artist, 160),
    'album': _clampString(track.album, 160),
    'artworkUrl': safeArt,
    'duration': track.duration.clamp(0, 86400),
  };
  if (track.genre != null && track.genre!.isNotEmpty) {
    map['genre'] = _clampString(track.genre!, 80);
  }
  if (track.source != null && track.source!.isNotEmpty) {
    map['source'] = _clampString(track.source!, 40);
  }
  if (track.permalinkUrl != null) {
    final safePermalink = _sanitizeHttpUrl(track.permalinkUrl!);
    if (safePermalink != null) {
      map['permalinkUrl'] = safePermalink;
    }
  }
  return map;
}

/// Validates and sanitizes an incoming broadcast track payload from Desktop or Mobile.
Track? parseAndSanitizeJamTrack(dynamic raw) {
  if (raw is! Map) return null;
  final m = Map<String, dynamic>.from(raw);
  final rawId =
      (m['id'] ?? '').toString().replaceAll(_kControlCharsRegex, '').trim();
  final rawTitle =
      (m['title'] ?? '').toString().replaceAll(_kControlCharsRegex, '').trim();
  if (rawId.isEmpty || rawTitle.isEmpty) return null;

  final id = canonicalJamTrackId(rawId);
  if (id.isEmpty) return null;

  final rawArtist =
      (m['artist'] ?? '').toString().replaceAll(_kControlCharsRegex, '').trim();
  final rawAlbum =
      (m['album'] ?? '').toString().replaceAll(_kControlCharsRegex, '').trim();
  final rawArt = (m['artworkUrl'] ?? m['thumbnail'] ?? '').toString().trim();
  final safeArt = _sanitizeHttpUrl(rawArt);
  final artworkUrl = safeArt != null
      ? HighResArtworkHelper.upgrade(safeArt, size: 1000)
      : kFallbackArtwork;

  final rawDur = m['duration'];
  int duration = 0;
  if (rawDur is num && rawDur.isFinite) {
    duration = rawDur.round().clamp(0, 86400);
  } else if (rawDur is String) {
    duration = (int.tryParse(rawDur) ?? 0).clamp(0, 86400);
  }

  final rawGenre =
      m['genre']?.toString().replaceAll(_kControlCharsRegex, '').trim();
  final rawSource =
      m['source']?.toString().replaceAll(_kControlCharsRegex, '').trim();
  final rawPermalink = m['permalinkUrl']?.toString().trim();
  final safePermalink =
      rawPermalink != null ? _sanitizeHttpUrl(rawPermalink) : null;

  return Track(
    id: id,
    title: _clampString(rawTitle, 200),
    artist: rawArtist.isNotEmpty ? _clampString(rawArtist, 160) : 'Unknown Artist',
    album: rawAlbum.isNotEmpty ? _clampString(rawAlbum, 160) : 'Single',
    artworkUrl: artworkUrl,
    duration: duration,
    genre: (rawGenre != null && rawGenre.isNotEmpty)
        ? _clampString(rawGenre, 80)
        : null,
    source: (rawSource != null && rawSource.isNotEmpty)
        ? _clampString(rawSource, 40)
        : null,
    permalinkUrl: safePermalink,
  );
}

String? _sanitizeHttpUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasAuthority) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http') return null;
  return trimmed;
}

String _clampString(String s, int maxLen) {
  final clean = s.replaceAll(_kControlCharsRegex, '').trim();
  return clean.length > maxLen ? clean.substring(0, maxLen) : clean;
}

/// Wraps broadcast data under `'payload'` to match `@supabase/realtime-js` (Desktop) byte-for-byte.
Map<String, dynamic> wrapJamBroadcastPayload(Map<String, dynamic> data) {
  return <String, dynamic>{'payload': data};
}

/// Safely unwraps broadcast envelopes from both `@supabase/realtime-js` (Desktop)
/// and Flutter `realtime_client`.
Map<String, dynamic> unwrapJamBroadcastPayload(Map<String, dynamic> raw) {
  final inner = raw['payload'];
  if (inner is Map) {
    final innerMap = Map<String, dynamic>.from(inner);
    if (innerMap['type'] == 'broadcast' && innerMap['payload'] is Map) {
      return Map<String, dynamic>.from(innerMap['payload'] as Map);
    }
    return innerMap;
  }
  return raw;
}

/// Computes drift-compensated target playback position in seconds for Guest sync.
double computeGuestExpectedPositionSeconds(
  JamSyncPayload payload,
  int nowMs,
) {
  final base = payload.position.isFinite ? max(0.0, payload.position) : 0.0;
  if (!payload.isPlaying) return base;
  final elapsedSec = max(0.0, (nowMs - payload.sentAt) / 1000.0);
  final boundedElapsed = elapsedSec > 30.0 ? 0.0 : elapsedSec;
  return base + boundedElapsed;
}

/// Returns true if Guest playback drifted beyond [thresholdSeconds] (default 1.0s for mobile networks).
bool shouldGuestSeek(
  double localSeconds,
  double expectedSeconds, {
  double thresholdSeconds = 1.0,
}) {
  if (!localSeconds.isFinite || !expectedSeconds.isFinite) return false;
  return (localSeconds - expectedSeconds).abs() >= thresholdSeconds;
}

class JamMember {
  final String id;
  final String name;
  final JamRole role;
  final int joinedAt;

  const JamMember({
    required this.id,
    required this.name,
    required this.role,
    required this.joinedAt,
  });

  Map<String, dynamic> toPresenceJson() => {
        'id': id,
        'name': name,
        'role': role == JamRole.host ? 'host' : 'guest',
        'joinedAt': joinedAt,
      };

  static JamMember? fromPresenceJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString().trim();
    if (id.isEmpty) return null;
    final roleStr = (json['role'] ?? 'guest').toString().toLowerCase();
    final joinedAt = json['joinedAt'] is num
        ? (json['joinedAt'] as num).toInt()
        : DateTime.now().millisecondsSinceEpoch;
    return JamMember(
      id: id,
      name: sanitizeJamNickname((json['name'] ?? '').toString()),
      role: roleStr == 'host' ? JamRole.host : JamRole.guest,
      joinedAt: joinedAt,
    );
  }
}

class JamSyncPayload {
  final Track? track;
  final double position;
  final bool isPlaying;
  final String? roomName;
  final JamPermissions? permissions;
  final List<Track>? queue;
  final int sentAt;

  const JamSyncPayload({
    required this.track,
    required this.position,
    required this.isPlaying,
    this.roomName,
    this.permissions,
    this.queue,
    required this.sentAt,
  });

  Map<String, dynamic> toJson() => {
        'track': track != null ? serializeJamTrack(track!) : null,
        'position': position.isFinite ? max(0.0, position) : 0.0,
        'isPlaying': isPlaying,
        if (roomName != null && roomName!.isNotEmpty) 'roomName': roomName,
        if (permissions != null) 'permissions': permissions!.toJson(),
        if (queue != null)
          'queue': queue!
              .take(_kJamMaxSyncedQueue)
              .map(serializeJamTrack)
              .toList(),
        'sentAt': sentAt,
      };

  static JamSyncPayload? fromJson(Map<String, dynamic> json) {
    final rawTrack = json['track'];
    final Track? track =
        rawTrack == null ? null : parseAndSanitizeJamTrack(rawTrack);
    if (rawTrack != null && track == null) return null;

    final rawPos = json['position'];
    final double pos = rawPos is num && rawPos.isFinite
        ? max(0.0, rawPos.toDouble())
        : (rawPos is String ? max(0.0, double.tryParse(rawPos) ?? 0.0) : 0.0);

    final rawSentAt = json['sentAt'];
    final int sentAt = rawSentAt is num && rawSentAt.isFinite
        ? rawSentAt.round()
        : DateTime.now().millisecondsSinceEpoch;

    final rawRoomName = json['roomName'];
    final String? roomName = rawRoomName is String
        ? (sanitizeJamRoomName(rawRoomName).isEmpty
            ? null
            : sanitizeJamRoomName(rawRoomName))
        : null;

    final JamPermissions? permissions = json['permissions'] is Map
        ? JamPermissions.fromJson(json['permissions'])
        : null;

    List<Track>? queue;
    final rawQueue = json['queue'];
    if (rawQueue is List) {
      queue = rawQueue
          .map(parseAndSanitizeJamTrack)
          .whereType<Track>()
          .take(_kJamMaxSyncedQueue)
          .toList();
    }

    return JamSyncPayload(
      track: track,
      position: pos,
      isPlaying: json['isPlaying'] == true,
      roomName: roomName,
      permissions: permissions,
      queue: queue,
      sentAt: sentAt,
    );
  }
}

class JamReaction {
  final String id;
  final String emoji;
  final String sender;
  final int createdAt;

  const JamReaction({
    required this.id,
    required this.emoji,
    required this.sender,
    required this.createdAt,
  });
}

class JamChatMessage {
  final String id;
  final String sender;
  final String text;
  final bool system;
  final int createdAt;

  const JamChatMessage({
    required this.id,
    required this.sender,
    required this.text,
    this.system = false,
    required this.createdAt,
  });
}

class JamSnapshot {
  final String? roomCode;
  final String roomName;
  final JamRole? role;
  final String myId;
  final String myName;
  final List<JamMember> members;
  final List<JamReaction> reactions;
  final List<JamChatMessage> messages;
  final Map<String, String> queueAuthors;
  final JamPermissions permissions;
  final bool isConnected;
  final bool isConnecting;
  final String? error;

  const JamSnapshot({
    this.roomCode,
    this.roomName = '',
    this.role,
    required this.myId,
    this.myName = 'Khách',
    this.members = const [],
    this.reactions = const [],
    this.messages = const [],
    this.queueAuthors = const {},
    this.permissions = JamPermissions.defaults,
    this.isConnected = false,
    this.isConnecting = false,
    this.error,
  });

  JamSnapshot copyWith({
    Object? roomCode = _sentinel,
    String? roomName,
    Object? role = _sentinel,
    String? myName,
    List<JamMember>? members,
    List<JamReaction>? reactions,
    List<JamChatMessage>? messages,
    Map<String, String>? queueAuthors,
    JamPermissions? permissions,
    bool? isConnected,
    bool? isConnecting,
    Object? error = _sentinel,
  }) {
    return JamSnapshot(
      roomCode: roomCode == _sentinel ? this.roomCode : roomCode as String?,
      roomName: roomName ?? this.roomName,
      role: role == _sentinel ? this.role : role as JamRole?,
      myId: myId,
      myName: myName ?? this.myName,
      members: members ?? this.members,
      reactions: reactions ?? this.reactions,
      messages: messages ?? this.messages,
      queueAuthors: queueAuthors ?? this.queueAuthors,
      permissions: permissions ?? this.permissions,
      isConnected: isConnected ?? this.isConnected,
      isConnecting: isConnecting ?? this.isConnecting,
      error: error == _sentinel ? this.error : error as String?,
    );
  }
}

const Object _sentinel = Object();

final jamProvider = ChangeNotifierProvider<KhangJamService>(
  (_) => KhangJamService.instance,
);

class KhangJamService extends ChangeNotifier {
  KhangJamService._() : _myId = 'jam-${_randomToken(8)}' {
    _snapshot = JamSnapshot(myId: _myId);
  }

  static final KhangJamService instance = KhangJamService._();

  final String _myId;
  RealtimeChannel? _channel;
  late JamSnapshot _snapshot;
  final List<Timer> _reactionTimers = [];
  Timer? _initialSyncTimer;
  int _lastChatSentMs = 0;
  int _lastReactionSentMs = 0;
  int _connectGeneration = 0;

  void Function(JamSyncPayload payload)? onHostSyncReceived;
  void Function()? onSyncRequested;
  void Function(Track track, String sender)? onQueueAddReceived;
  void Function(String trackId, String sender)? onQueueRemoveReceived;

  JamSnapshot get snapshot => _snapshot;
  bool get isConnected => _snapshot.isConnected;
  bool get isHost => _snapshot.isConnected && _snapshot.role == JamRole.host;
  bool get isGuest => _snapshot.isConnected && _snapshot.role == JamRole.guest;
  String? get roomCode => _snapshot.roomCode;
  String get roomName => _snapshot.roomName;
  JamPermissions get permissions => _snapshot.permissions;
  int get memberCount => _snapshot.members.length;

  static String _randomToken(int len) {
    final rng = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(len, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  String? queueAuthorFor(String trackId) =>
      _snapshot.queueAuthors[canonicalJamTrackId(trackId)];

  Future<String> loadSavedNickname() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kJamNicknamePrefsKey) ?? '';
      return sanitizeJamNickname(raw, fallback: '');
    } catch (_) {
      return '';
    }
  }

  Future<void> saveNickname(String nickname) async {
    final clean = sanitizeJamNickname(nickname, fallback: '');
    if (clean.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kJamNicknamePrefsKey, clean);
    } catch (_) {}
  }

  Future<String> loadSavedRoomName() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kJamRoomNamePrefsKey) ?? '';
      return sanitizeJamRoomName(raw, fallback: '');
    } catch (_) {
      return '';
    }
  }

  Future<void> saveRoomName(String name) async {
    final clean = sanitizeJamRoomName(name, fallback: '');
    try {
      final prefs = await SharedPreferences.getInstance();
      if (clean.isEmpty) {
        await prefs.remove(_kJamRoomNamePrefsKey);
      } else {
        await prefs.setString(_kJamRoomNamePrefsKey, clean);
      }
    } catch (_) {}
  }

  void clearError() {
    if (_snapshot.error != null) {
      _snapshot = _snapshot.copyWith(error: null);
      notifyListeners();
    }
  }

  Future<bool> createRoom(String nickname, {String? roomName}) {
    return _connect(
      generateJamRoomCode(),
      JamRole.host,
      nickname,
      customRoomName: roomName,
    );
  }

  Future<bool> joinRoom(String rawCode, String nickname) {
    return _connect(rawCode, JamRole.guest, nickname);
  }

  Future<bool> _connect(
    String rawCode,
    JamRole role,
    String nickname, {
    String? customRoomName,
  }) async {
    final cleanCode = sanitizeJamRoomCode(rawCode);
    if (cleanCode.isEmpty) {
      _snapshot =
          _snapshot.copyWith(error: 'Mã phòng gồm đúng 6 ký tự chữ hoặc số.');
      notifyListeners();
      return false;
    }

    if (!SupabaseSyncService.isConfigured) {
      try {
        await SupabaseSyncService.initialize();
      } catch (_) {}
    }
    final sb = SupabaseSyncService.client;
    if (sb == null) {
      _snapshot = _snapshot.copyWith(
        error: 'Supabase chưa được cấu hình cho Khang Jam.',
      );
      notifyListeners();
      return false;
    }

    await leave();
    final gen = ++_connectGeneration;

    final cleanName = sanitizeJamNickname(
      nickname,
      fallback: role == JamRole.host ? 'Host' : 'Khách',
    );
    final cleanRoomName = sanitizeJamRoomName(
      customRoomName ?? '',
      fallback: role == JamRole.host
          ? 'Phòng nhạc của $cleanName'
          : 'Phòng Jam #$cleanCode',
    );
    unawaited(saveNickname(cleanName));
    if (role == JamRole.host && customRoomName != null && customRoomName.trim().isNotEmpty) {
      unawaited(saveRoomName(cleanRoomName));
    }

    _snapshot = JamSnapshot(
      roomCode: cleanCode,
      roomName: cleanRoomName,
      role: role,
      myId: _myId,
      myName: cleanName,
      permissions: JamPermissions.defaults,
      isConnected: false,
      isConnecting: true,
    );
    notifyListeners();

    final ch = sb.channel(
      'khang-jam-$cleanCode',
      opts: RealtimeChannelConfig(
        self: false,
        key: _myId,
        enabled: true,
      ),
    );

    ch.onPresenceSync((_) {
      if (gen != _connectGeneration || !identical(_channel, ch)) return;
      _syncMembersFromPresence(ch);
    });

    ch.onBroadcast(
      event: 'host-sync',
      callback: (raw) {
        if (gen != _connectGeneration || _snapshot.role != JamRole.guest) return;
        final data = unwrapJamBroadcastPayload(raw);
        final parsed = JamSyncPayload.fromJson(data);
        if (parsed == null) return;

        var dirty = false;
        var nextRoomName = _snapshot.roomName;
        var nextPerms = _snapshot.permissions;
        if (parsed.roomName != null && parsed.roomName != nextRoomName) {
          nextRoomName = parsed.roomName!;
          dirty = true;
        }
        if (parsed.permissions != null && parsed.permissions != nextPerms) {
          nextPerms = parsed.permissions!;
          dirty = true;
        }
        if (dirty) {
          _snapshot = _snapshot.copyWith(
            roomName: nextRoomName,
            permissions: nextPerms,
          );
          notifyListeners();
        }
        onHostSyncReceived?.call(parsed);
      },
    );

    ch.onBroadcast(
      event: 'room-meta',
      callback: (raw) {
        if (gen != _connectGeneration) return;
        final data = unwrapJamBroadcastPayload(raw);
        final nextName =
            sanitizeJamRoomName((data['roomName'] ?? '').toString());
        if (nextName.isEmpty) return;
        final sender = sanitizeJamNickname(
          (data['sender'] ?? 'Host').toString(),
          fallback: 'Host',
        );
        _snapshot = _snapshot.copyWith(roomName: nextName);
        _pushMessage(
          sender,
          'đã đổi tên phòng thành "$nextName"',
          system: true,
        );
      },
    );

    ch.onBroadcast(
      event: 'room-permissions',
      callback: (raw) {
        if (gen != _connectGeneration || _snapshot.role == JamRole.host) return;
        final data = unwrapJamBroadcastPayload(raw);
        if (data['permissions'] is! Map) return;
        final prev = _snapshot.permissions;
        final next = JamPermissions.fromJson(data['permissions'], fallback: prev);
        _snapshot = _snapshot.copyWith(permissions: next);
        final sender = sanitizeJamNickname(
          (data['sender'] ?? 'Host').toString(),
          fallback: 'Host',
        );
        final notes = _describePermissionDiff(prev, next);
        if (notes.isNotEmpty) {
          _pushMessage(sender, 'đã ${notes.join(', ')} cho Khách', system: true);
        } else {
          notifyListeners();
        }
      },
    );

    ch.onBroadcast(
      event: 'sync-request',
      callback: (_) {
        if (gen != _connectGeneration || _snapshot.role != JamRole.host) return;
        onSyncRequested?.call();
      },
    );

    ch.onBroadcast(
      event: 'queue-add',
      callback: (raw) {
        if (gen != _connectGeneration) return;
        final data = unwrapJamBroadcastPayload(raw);
        final senderRole =
            (data['senderRole'] ?? 'guest').toString().toLowerCase();
        if (senderRole != 'host' && !_snapshot.permissions.allowQueue) return;
        final track = parseAndSanitizeJamTrack(data['track']);
        if (track == null) return;
        final sender = sanitizeJamNickname(
          (data['sender'] ?? 'Thành viên').toString(),
          fallback: 'Thành viên',
        );
        final cid = canonicalJamTrackId(track.id);
        final nextAuthors = Map<String, String>.from(_snapshot.queueAuthors)
          ..[cid] = sender;
        _snapshot = _snapshot.copyWith(queueAuthors: nextAuthors);
        _pushMessage(
          sender,
          'đã thêm "${track.title}" vào hàng đợi',
          system: true,
        );
        onQueueAddReceived?.call(track, sender);
      },
    );

    ch.onBroadcast(
      event: 'queue-remove',
      callback: (raw) {
        if (gen != _connectGeneration) return;
        final data = unwrapJamBroadcastPayload(raw);
        final senderRole =
            (data['senderRole'] ?? 'guest').toString().toLowerCase();
        if (senderRole != 'host' && !_snapshot.permissions.allowQueue) return;
        final rawId = (data['trackId'] ?? '').toString().trim();
        if (rawId.isEmpty) return;
        final cid = canonicalJamTrackId(rawId);
        final sender = sanitizeJamNickname(
          (data['sender'] ?? 'Thành viên').toString(),
          fallback: 'Thành viên',
        );
        final title = _clampString((data['title'] ?? '').toString(), 200);
        final nextAuthors = Map<String, String>.from(_snapshot.queueAuthors)
          ..remove(cid);
        _snapshot = _snapshot.copyWith(queueAuthors: nextAuthors);
        _pushMessage(
          sender,
          title.isNotEmpty
              ? 'đã xóa "$title" khỏi hàng đợi'
              : 'đã xóa 1 bài khỏi hàng đợi',
          system: true,
        );
        onQueueRemoveReceived?.call(cid, sender);
      },
    );

    ch.onBroadcast(
      event: 'chat',
      callback: (raw) {
        if (gen != _connectGeneration) return;
        final data = unwrapJamBroadcastPayload(raw);
        final senderRole =
            (data['senderRole'] ?? 'guest').toString().toLowerCase();
        if (senderRole != 'host' && !_snapshot.permissions.allowChat) return;
        final text = sanitizeJamChatText((data['text'] ?? '').toString());
        if (text.isEmpty) return;
        final sender = sanitizeJamNickname(
          (data['sender'] ?? 'Thành viên').toString(),
          fallback: 'Thành viên',
        );
        _pushMessage(sender, text);
      },
    );

    ch.onBroadcast(
      event: 'reaction',
      callback: (raw) {
        if (gen != _connectGeneration) return;
        final data = unwrapJamBroadcastPayload(raw);
        final senderRole =
            (data['senderRole'] ?? 'guest').toString().toLowerCase();
        if (senderRole != 'host' && !_snapshot.permissions.allowReactions) return;
        final emoji = (data['emoji'] ?? '').toString().trim();
        if (!kJamReactionEmojis.contains(emoji)) return;
        final sender = sanitizeJamNickname(
          (data['sender'] ?? 'Thành viên').toString(),
          fallback: 'Thành viên',
        );
        _pushReaction(emoji, sender);
      },
    );

    _channel = ch;
    final completer = Completer<bool>();
    Timer? timeoutTimer;

    void finish(bool ok, {String? error}) {
      timeoutTimer?.cancel();
      timeoutTimer = null;
      if (!completer.isCompleted) {
        completer.complete(ok);
      }
      if (!ok && gen == _connectGeneration) {
        _snapshot = _snapshot.copyWith(
          isConnected: false,
          isConnecting: false,
          error: error ?? 'Không thể kết nối phòng Jam.',
        );
        notifyListeners();
      }
    }

    timeoutTimer = Timer(_kJamConnectTimeout, () {
      if (!_snapshot.isConnected && gen == _connectGeneration) {
        unawaited(leave());
        finish(false, error: 'Kết nối phòng Jam quá thời gian chờ.');
      }
    });

    ch.subscribe((status, [error]) async {
      if (gen != _connectGeneration) return;
      if (status == RealtimeSubscribeStatus.subscribed) {
        _snapshot = _snapshot.copyWith(
          isConnected: true,
          isConnecting: false,
          error: null,
        );
        notifyListeners();
        try {
          await ch.track(
            JamMember(
              id: _myId,
              name: cleanName,
              role: role,
              joinedAt: DateTime.now().millisecondsSinceEpoch,
            ).toPresenceJson(),
          );
        } catch (_) {}
        _pushMessage(
          cleanName,
          role == JamRole.host
              ? 'đã mở phòng $cleanCode. Chia sẻ mã để bạn bè vào nghe chung!'
              : 'đã vào phòng $cleanCode. Đang đồng bộ theo Host...',
          system: true,
        );
        if (role == JamRole.guest) {
          _initialSyncTimer?.cancel();
          _initialSyncTimer = Timer(const Duration(milliseconds: 250), () {
            if (gen == _connectGeneration) {
              unawaited(requestSync());
            }
          });
        }
        finish(true);
      } else if (status == RealtimeSubscribeStatus.channelError ||
          status == RealtimeSubscribeStatus.timedOut) {
        finish(false, error: 'Không thể kết nối kênh Jam. Thử lại sau.');
      }
    });

    return completer.future;
  }

  List<String> _describePermissionDiff(JamPermissions prev, JamPermissions next) {
    final notes = <String>[];
    if (prev.allowChat != next.allowChat) {
      notes.add(next.allowChat ? 'mở lại chat' : 'tắt chat');
    }
    if (prev.allowReactions != next.allowReactions) {
      notes.add(next.allowReactions ? 'mở lại emoji' : 'tắt emoji');
    }
    if (prev.allowQueue != next.allowQueue) {
      notes.add(
        next.allowQueue ? 'cho phép thêm/xóa bài' : 'khóa thêm/xóa bài',
      );
    }
    return notes;
  }

  void _syncMembersFromPresence(RealtimeChannel ch) {
    final rawStates = ch.presenceState();
    final byId = <String, JamMember>{};
    for (final state in rawStates) {
      for (final p in state.presences) {
        final member = JamMember.fromPresenceJson(p.payload);
        if (member != null) {
          byId[member.id] = member;
        }
      }
    }
    final list = byId.values.toList()
      ..sort((a, b) {
        if (a.role != b.role) {
          return a.role == JamRole.host ? -1 : 1;
        }
        return a.joinedAt.compareTo(b.joinedAt);
      });
    _snapshot = _snapshot.copyWith(members: list);
    notifyListeners();
  }

  void _pushMessage(String sender, String text, {bool system = false}) {
    final clean = sanitizeJamChatText(text);
    if (clean.isEmpty) return;
    final id = 'msg-${DateTime.now().millisecondsSinceEpoch}-${_randomToken(4)}';
    final next = <JamChatMessage>[
      ..._snapshot.messages,
      JamChatMessage(
        id: id,
        sender: sender,
        text: clean,
        system: system,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    ];
    final capped = next.length > _kJamMaxMessages
        ? next.sublist(next.length - _kJamMaxMessages)
        : next;
    _snapshot = _snapshot.copyWith(messages: capped);
    notifyListeners();
  }

  void _pushReaction(String emoji, String sender) {
    final id = '${DateTime.now().millisecondsSinceEpoch}-${_randomToken(4)}';
    final next = <JamReaction>[
      ..._snapshot.reactions,
      JamReaction(
        id: id,
        emoji: emoji,
        sender: sender,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    ];
    final capped = next.length > _kJamMaxReactions
        ? next.sublist(next.length - _kJamMaxReactions)
        : next;
    _snapshot = _snapshot.copyWith(reactions: capped);
    notifyListeners();

    late final Timer t;
    t = Timer(_kJamReactionLifetime, () {
      _reactionTimers.remove(t);
      final filtered = _snapshot.reactions.where((r) => r.id != id).toList();
      if (filtered.length != _snapshot.reactions.length) {
        _snapshot = _snapshot.copyWith(reactions: filtered);
        notifyListeners();
      }
    });
    _reactionTimers.add(t);
  }

  Future<void> _sendBroadcast(String event, Map<String, dynamic> data) async {
    final ch = _channel;
    if (ch == null || !_snapshot.isConnected) return;
    try {
      await ch.sendBroadcastMessage(
        event: event,
        payload: wrapJamBroadcastPayload(data),
      );
    } catch (_) {}
  }

  Future<bool> renameRoom(String nextName) async {
    if (!isHost) return false;
    final clean = sanitizeJamRoomName(nextName);
    if (clean.isEmpty) return false;
    _snapshot = _snapshot.copyWith(roomName: clean);
    unawaited(saveRoomName(clean));
    _pushMessage(
      _snapshot.myName,
      'đã đổi tên phòng thành "$clean"',
      system: true,
    );
    await _sendBroadcast('room-meta', {
      'roomName': clean,
      'sender': _snapshot.myName,
    });
    return true;
  }

  Future<bool> updatePermissions({
    bool? allowChat,
    bool? allowReactions,
    bool? allowQueue,
  }) async {
    if (!isHost) return false;
    final prev = _snapshot.permissions;
    final next = prev.copyWith(
      allowChat: allowChat,
      allowReactions: allowReactions,
      allowQueue: allowQueue,
    );
    _snapshot = _snapshot.copyWith(permissions: next);
    final notes = _describePermissionDiff(prev, next);
    if (notes.isNotEmpty) {
      _pushMessage(
        _snapshot.myName,
        'đã ${notes.join(', ')} cho Khách',
        system: true,
      );
    } else {
      notifyListeners();
    }
    await _sendBroadcast('room-permissions', {
      'permissions': next.toJson(),
      'sender': _snapshot.myName,
    });
    return true;
  }

  Future<void> broadcastHostSync({
    required Track? track,
    required double positionSeconds,
    required bool isPlaying,
    List<Track>? queue,
  }) async {
    if (!isHost) return;
    final payload = JamSyncPayload(
      track: track,
      position: positionSeconds,
      isPlaying: isPlaying,
      roomName: _snapshot.roomName,
      permissions: _snapshot.permissions,
      queue: queue?.take(_kJamMaxSyncedQueue).toList(),
      sentAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _sendBroadcast('host-sync', payload.toJson());
  }

  Future<void> requestSync() async {
    if (!isGuest) return;
    await _sendBroadcast('sync-request', {'requester': _myId});
  }

  Future<bool> broadcastQueueAdd(Track track) async {
    if (!_snapshot.isConnected) return false;
    if (!canGuestPerformAction(
      _snapshot,
      permissionFlag: _snapshot.permissions.allowQueue,
    )) {
      return false;
    }
    final cid = canonicalJamTrackId(track.id);
    final nextAuthors = Map<String, String>.from(_snapshot.queueAuthors)
      ..[cid] = _snapshot.myName;
    _snapshot = _snapshot.copyWith(queueAuthors: nextAuthors);
    _pushMessage(
      _snapshot.myName,
      'đã thêm "${track.title}" vào hàng đợi',
      system: true,
    );
    await _sendBroadcast('queue-add', {
      'track': serializeJamTrack(track),
      'sender': _snapshot.myName,
      'senderRole': _snapshot.role == JamRole.host ? 'host' : 'guest',
    });
    return true;
  }

  Future<bool> broadcastQueueRemove(Track track) async {
    if (!_snapshot.isConnected) return false;
    if (!canGuestPerformAction(
      _snapshot,
      permissionFlag: _snapshot.permissions.allowQueue,
    )) {
      return false;
    }
    final cid = canonicalJamTrackId(track.id);
    final nextAuthors = Map<String, String>.from(_snapshot.queueAuthors)
      ..remove(cid);
    _snapshot = _snapshot.copyWith(queueAuthors: nextAuthors);
    _pushMessage(
      _snapshot.myName,
      'đã xóa "${track.title}" khỏi hàng đợi',
      system: true,
    );
    await _sendBroadcast('queue-remove', {
      'trackId': RustMusicEngine.toRustTrackId(track),
      'title': _clampString(track.title, 200),
      'sender': _snapshot.myName,
      'senderRole': _snapshot.role == JamRole.host ? 'host' : 'guest',
    });
    return true;
  }

  Future<bool> broadcastChat(String rawText) async {
    if (!_snapshot.isConnected) return false;
    if (!canGuestPerformAction(
      _snapshot,
      permissionFlag: _snapshot.permissions.allowChat,
    )) {
      return false;
    }
    final clean = sanitizeJamChatText(rawText);
    if (clean.isEmpty) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastChatSentMs < 400) return false;
    _lastChatSentMs = now;
    _pushMessage(_snapshot.myName, clean);
    await _sendBroadcast('chat', {
      'text': clean,
      'sender': _snapshot.myName,
      'senderRole': _snapshot.role == JamRole.host ? 'host' : 'guest',
    });
    return true;
  }

  Future<bool> broadcastReaction(String emoji) async {
    if (!_snapshot.isConnected) return false;
    if (!canGuestPerformAction(
      _snapshot,
      permissionFlag: _snapshot.permissions.allowReactions,
    )) {
      return false;
    }
    if (!kJamReactionEmojis.contains(emoji)) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastReactionSentMs < 250) return false;
    _lastReactionSentMs = now;
    _pushReaction(emoji, _snapshot.myName);
    await _sendBroadcast('reaction', {
      'emoji': emoji,
      'sender': _snapshot.myName,
      'senderRole': _snapshot.role == JamRole.host ? 'host' : 'guest',
    });
    return true;
  }

  Future<void> leave() async {
    _connectGeneration++;
    _initialSyncTimer?.cancel();
    _initialSyncTimer = null;
    for (final t in _reactionTimers) {
      t.cancel();
    }
    _reactionTimers.clear();

    final ch = _channel;
    _channel = null;
    if (ch != null) {
      try {
        await ch.untrack();
      } catch (_) {}
      try {
        await SupabaseSyncService.client?.removeChannel(ch);
      } catch (_) {}
    }

    _snapshot = JamSnapshot(
      myId: _myId,
      myName: _snapshot.myName,
    );
    notifyListeners();
  }
}
