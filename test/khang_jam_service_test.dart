import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/services/khang_jam_service.dart';

void main() {
  group('Khang Jam Wire Protocol Parity', () {
    test('room code generator and sanitizer match Desktop constraints', () {
      final code = generateJamRoomCode();
      expect(code.length, 6);
      expect(RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$').hasMatch(code), isTrue);

      expect(sanitizeJamRoomCode(' ab-c123 '), 'ABC123');
      expect(sanitizeJamRoomCode('12345'), '');
      expect(sanitizeJamRoomCode(''), '');
      expect(sanitizeJamRoomCode('AB!@#'), '');
    });

    test('nickname and chat sanitizers strip control chars and clamp length', () {
      expect(sanitizeJamNickname('  Khang\n\t '), 'Khang');
      expect(sanitizeJamNickname(''), 'Khách');
      expect(sanitizeJamNickname('A' * 40).length, 28);

      expect(sanitizeJamChatText('Hello\u0000 World\r\n'), 'Hello World');
      expect(sanitizeJamChatText('   '), '');
      expect(sanitizeJamChatText('x' * 300).length, 240);
    });

    test('canonicalJamTrackId normalizes yt- while keeping sc-/itunes-/sp-', () {
      expect(canonicalJamTrackId('yt-PnGk00MuNM4'), 'PnGk00MuNM4');
      expect(canonicalJamTrackId('PnGk00MuNM4'), 'PnGk00MuNM4');
      expect(canonicalJamTrackId('sc-123456'), 'sc-123456');
      expect(canonicalJamTrackId('itunes-987'), 'itunes-987');
      expect(canonicalJamTrackId('sp-abc'), 'sp-abc');
    });

    test('serializeJamTrack adds yt- prefix for Desktop cache parity', () {
      const ytTrack = Track(
        id: 'PnGk00MuNM4',
        title: 'Test Song',
        artist: 'Test Artist',
        artworkUrl: 'https://example.com/art.jpg',
        duration: 215,
      );
      final serialized = serializeJamTrack(ytTrack);
      expect(serialized['id'], 'yt-PnGk00MuNM4');
      expect(serialized['artworkUrl'], 'https://example.com/art.jpg');
      expect(serialized['duration'], 215);

      const scTrack = Track(
        id: 'sc-555111',
        title: 'SC Song',
        artist: 'SC Artist',
        artworkUrl: 'javascript:alert(1)',
        duration: 180,
        permalinkUrl: 'ftp://evil.example/file',
      );
      final serializedSc = serializeJamTrack(scTrack);
      expect(serializedSc['id'], 'sc-555111');
      expect(serializedSc['artworkUrl'], kFallbackArtwork);
      expect(serializedSc.containsKey('permalinkUrl'), isFalse);
    });

    test('parseAndSanitizeJamTrack rejects malformed payloads and normalizes IDs', () {
      expect(parseAndSanitizeJamTrack(null), isNull);
      expect(parseAndSanitizeJamTrack({'id': '', 'title': 'Hi'}), isNull);
      expect(parseAndSanitizeJamTrack({'id': 'abc', 'title': '   '}), isNull);

      final parsed = parseAndSanitizeJamTrack({
        'id': 'yt-PnGk00MuNM4',
        'title': 'Song\nTitle',
        'artist': '',
        'artworkUrl': 'javascript:alert(1)',
        'duration': 999999,
      });
      expect(parsed, isNotNull);
      expect(parsed!.id, 'PnGk00MuNM4');
      expect(parsed.title, 'SongTitle');
      expect(parsed.artist, 'Unknown Artist');
      expect(parsed.artworkUrl, kFallbackArtwork);
      expect(parsed.duration, 86400);
    });

    test('wrap/unwrap broadcast payload matches supabase-js envelope', () {
      final inner = {'text': 'Xin chào', 'sender': 'Khang'};
      final wrapped = wrapJamBroadcastPayload(inner);
      expect(wrapped.containsKey('payload'), isTrue);
      expect(wrapped['payload'], inner);

      // Desktop envelope -> unwrap once
      expect(unwrapJamBroadcastPayload(wrapped), inner);

      // Double-wrapped realtime frame -> unwrap safely
      expect(
        unwrapJamBroadcastPayload({
          'type': 'broadcast',
          'event': 'chat',
          'payload': {'type': 'broadcast', 'event': 'chat', 'payload': inner},
        }),
        inner,
      );

      // Bare map fallback
      expect(unwrapJamBroadcastPayload(inner), inner);
    });

    test('guest drift compensation and 1.0s threshold behave smoothly', () {
      final payload = JamSyncPayload(
        track: null,
        position: 42.0,
        isPlaying: true,
        sentAt: 100000,
      );
      expect(
        computeGuestExpectedPositionSeconds(payload, 102500),
        closeTo(44.5, 0.001),
      );
      // Huge clock skew ignored gracefully
      expect(
        computeGuestExpectedPositionSeconds(payload, 200000),
        closeTo(42.0, 0.001),
      );

      final pausedPayload = JamSyncPayload(
        track: null,
        position: 42.0,
        isPlaying: false,
        sentAt: 100000,
      );
      expect(
        computeGuestExpectedPositionSeconds(pausedPayload, 105000),
        closeTo(42.0, 0.001),
      );

      expect(shouldGuestSeek(44.0, 44.8, thresholdSeconds: 1.0), isFalse);
      expect(shouldGuestSeek(44.0, 45.0, thresholdSeconds: 1.0), isTrue);
      expect(shouldGuestSeek(46.2, 45.0, thresholdSeconds: 1.0), isTrue);
    });

    test('Jam v2 permissions round-trip and role enforcement', () {
      const perms = JamPermissions(
        allowChat: false,
        allowReactions: true,
        allowQueue: false,
      );
      final roundTrip = JamPermissions.fromJson(perms.toJson());
      expect(roundTrip, perms);
      expect(
        JamPermissions.fromJson({'allowChat': false}),
        const JamPermissions(allowChat: false, allowReactions: true, allowQueue: true),
      );
      expect(JamPermissions.fromJson(null), JamPermissions.defaults);

      const hostSnap = JamSnapshot(
        myId: 'h1',
        role: JamRole.host,
        permissions: perms,
        isConnected: true,
      );
      const guestSnap = JamSnapshot(
        myId: 'g1',
        role: JamRole.guest,
        permissions: perms,
        isConnected: true,
      );
      expect(canGuestPerformAction(hostSnap, permissionFlag: perms.allowChat), isTrue);
      expect(canGuestPerformAction(hostSnap, permissionFlag: perms.allowQueue), isTrue);
      expect(canGuestPerformAction(guestSnap, permissionFlag: perms.allowChat), isFalse);
      expect(canGuestPerformAction(guestSnap, permissionFlag: perms.allowReactions), isTrue);
      expect(canGuestPerformAction(guestSnap, permissionFlag: perms.allowQueue), isFalse);
    });

    test('sanitizeJamRoomName and JamSyncPayload v2 queue/meta/permissions', () {
      expect(sanitizeJamRoomName('  Chill\nNight  '), 'ChillNight');
      expect(sanitizeJamRoomName('   '), '');
      expect(sanitizeJamRoomName('A' * 60).length, 48);

      final track = const Track(
        id: 'PnGk00MuNM4',
        title: 'Main Song',
        artist: 'Artist A',
        artworkUrl: 'https://example.com/1.jpg',
        duration: 200,
      );
      final nextTrack = const Track(
        id: 'sc-4455',
        title: 'Queued Song',
        artist: 'Artist B',
        artworkUrl: 'https://example.com/2.jpg',
        duration: 180,
      );
      final payload = JamSyncPayload(
        track: track,
        position: 12.5,
        isPlaying: false,
        roomName: 'Đêm Chill',
        permissions: const JamPermissions(allowChat: false),
        queue: [nextTrack],
        sentAt: 123456,
      );
      final json = payload.toJson();
      expect(json['roomName'], 'Đêm Chill');
      expect(json['isPlaying'], isFalse);
      expect((json['permissions'] as Map)['allowChat'], isFalse);
      expect((json['queue'] as List).length, 1);

      final decoded = JamSyncPayload.fromJson(json);
      expect(decoded, isNotNull);
      expect(decoded!.isPlaying, isFalse);
      expect(decoded.roomName, 'Đêm Chill');
      expect(decoded.permissions, const JamPermissions(allowChat: false));
      expect(decoded.queue, hasLength(1));
      expect(decoded.queue!.first.id, 'sc-4455');
    });
  });
}
