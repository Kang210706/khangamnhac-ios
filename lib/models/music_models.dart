enum CloudSyncStatus { idle, syncing, synced, error }

enum RepeatMode { off, all, one }

const String kFallbackArtwork =
    'https://images.unsplash.com/photo-1614613535308-eb5fbd3d2c17?w=600&q=80';

class Track {
  final String id;
  final String title;
  final String artist;
  final String album;
  final String artworkUrl;
  final int duration;
  final String? genre;
  final bool? explicit;
  final String? dateAdded;
  final int? plays;
  final String? dominantColor;
  final String? source;
  final String? permalinkUrl;

  const Track({
    required this.id,
    required this.title,
    required this.artist,
    this.album = 'Single',
    this.artworkUrl = kFallbackArtwork,
    this.duration = 0,
    this.genre,
    this.explicit,
    this.dateAdded,
    this.plays,
    this.dominantColor,
    this.source,
    this.permalinkUrl,
  });

  Track copyWith({
    String? id,
    String? title,
    String? artist,
    String? album,
    String? artworkUrl,
    int? duration,
    String? genre,
    bool? explicit,
    String? dateAdded,
    int? plays,
    String? dominantColor,
    String? source,
    String? permalinkUrl,
  }) {
    return Track(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      artworkUrl: artworkUrl ?? this.artworkUrl,
      duration: duration ?? this.duration,
      genre: genre ?? this.genre,
      explicit: explicit ?? this.explicit,
      dateAdded: dateAdded ?? this.dateAdded,
      plays: plays ?? this.plays,
      dominantColor: dominantColor ?? this.dominantColor,
      source: source ?? this.source,
      permalinkUrl: permalinkUrl ?? this.permalinkUrl,
    );
  }

  factory Track.fromJson(Map<String, dynamic> json) {
    final rawArtwork = (json['artworkUrl'] ?? json['thumbnail'] ?? '').toString().trim();
    final rawDuration = json['duration'];
    int parsedDuration = 0;
    if (rawDuration is int) {
      parsedDuration = rawDuration;
    } else if (rawDuration is double) {
      parsedDuration = rawDuration.round();
    } else if (rawDuration is String) {
      parsedDuration = int.tryParse(rawDuration) ?? 0;
    }

    return Track(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? 'Unknown Title').toString(),
      artist: (json['artist'] ?? 'Unknown Artist').toString(),
      album: (json['album'] ?? 'Single').toString(),
      artworkUrl: rawArtwork.isNotEmpty ? rawArtwork : kFallbackArtwork,
      duration: parsedDuration,
      genre: json['genre']?.toString(),
      explicit: json['explicit'] is bool ? json['explicit'] as bool : null,
      dateAdded: json['dateAdded']?.toString(),
      plays: json['plays'] is num ? (json['plays'] as num).toInt() : null,
      dominantColor: json['dominantColor']?.toString(),
      source: json['source']?.toString(),
      permalinkUrl: json['permalinkUrl']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'id': id,
      'title': title,
      'artist': artist,
      'album': album,
      'artworkUrl': artworkUrl,
      'duration': duration,
    };
    if (genre != null) map['genre'] = genre;
    if (explicit != null) map['explicit'] = explicit;
    if (dateAdded != null) map['dateAdded'] = dateAdded;
    if (plays != null) map['plays'] = plays;
    if (dominantColor != null) map['dominantColor'] = dominantColor;
    if (source != null) map['source'] = source;
    if (permalinkUrl != null) map['permalinkUrl'] = permalinkUrl;
    return map;
  }
}

class PlaylistImportResult {
  final bool ok;
  final String? error;
  final String? message;
  final String? source;
  final String? playlistId;
  final String? name;
  final String? coverUrl;
  final List<Track> tracks;
  final bool updated;
  final int addedCount;
  final int totalCount;

  const PlaylistImportResult({
    required this.ok,
    this.error,
    this.message,
    this.source,
    this.playlistId,
    this.name,
    this.coverUrl,
    this.tracks = const [],
    this.updated = false,
    this.addedCount = 0,
    this.totalCount = 0,
  });
}

class Playlist {
  final String id;
  final String name;
  final String? description;
  final String owner;
  final String? artworkUrl;
  final List<Track> tracks;
  final bool? isLikedSongs;
  final String? type;

  const Playlist({
    required this.id,
    required this.name,
    this.description,
    this.owner = 'You',
    this.artworkUrl,
    this.tracks = const [],
    this.isLikedSongs,
    this.type = 'playlist',
  });

  Playlist copyWith({
    String? id,
    String? name,
    String? description,
    String? owner,
    String? artworkUrl,
    List<Track>? tracks,
    bool? isLikedSongs,
    String? type,
  }) {
    return Playlist(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      owner: owner ?? this.owner,
      artworkUrl: artworkUrl ?? this.artworkUrl,
      tracks: tracks ?? this.tracks,
      isLikedSongs: isLikedSongs ?? this.isLikedSongs,
      type: type ?? this.type,
    );
  }

  factory Playlist.fromJson(Map<String, dynamic> json) {
    final rawTracks = json['tracks'];
    final parsedTracks = rawTracks is List
        ? rawTracks
            .whereType<Map>()
            .map((e) => Track.fromJson(Map<String, dynamic>.from(e)))
            .where((t) => t.id.isNotEmpty)
            .toList()
        : <Track>[];

    return Playlist(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? 'Playlist').toString(),
      description: json['description']?.toString(),
      owner: (json['owner'] ?? 'You').toString(),
      artworkUrl: json['artworkUrl']?.toString(),
      tracks: parsedTracks,
      isLikedSongs: json['isLikedSongs'] is bool ? json['isLikedSongs'] as bool : null,
      type: json['type']?.toString() ?? 'playlist',
    );
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'id': id,
      'name': name,
      'owner': owner,
      'tracks': tracks.map((t) => t.toJson()).toList(),
      'type': type ?? 'playlist',
    };
    if (description != null) map['description'] = description;
    if (artworkUrl != null) map['artworkUrl'] = artworkUrl;
    if (isLikedSongs != null) map['isLikedSongs'] = isLikedSongs;
    return map;
  }
}

class FollowedArtist {
  final String id;
  final String name;
  final String avatar;
  final String? subscribers;
  final int followedAt;

  const FollowedArtist({
    required this.id,
    required this.name,
    required this.avatar,
    this.subscribers,
    required this.followedAt,
  });

  factory FollowedArtist.fromJson(Map<String, dynamic> json) {
    return FollowedArtist(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      avatar: (json['avatar'] ?? kFallbackArtwork).toString(),
      subscribers: json['subscribers']?.toString(),
      followedAt: json['followedAt'] is num
          ? (json['followedAt'] as num).toInt()
          : DateTime.now().millisecondsSinceEpoch,
    );
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'id': id,
      'name': name,
      'avatar': avatar,
      'followedAt': followedAt,
    };
    if (subscribers != null) map['subscribers'] = subscribers;
    return map;
  }
}

class PlayHistoryRecord {
  final String trackId;
  final String title;
  final String artist;
  final String album;
  final String artworkUrl;
  final int playedAt;
  final int durationListened;

  const PlayHistoryRecord({
    required this.trackId,
    required this.title,
    required this.artist,
    required this.album,
    required this.artworkUrl,
    required this.playedAt,
    required this.durationListened,
  });

  factory PlayHistoryRecord.fromJson(Map<String, dynamic> json) {
    return PlayHistoryRecord(
      trackId: (json['trackId'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      artist: (json['artist'] ?? '').toString(),
      album: (json['album'] ?? 'Single').toString(),
      artworkUrl: (json['artworkUrl'] ?? kFallbackArtwork).toString(),
      playedAt: json['playedAt'] is num ? (json['playedAt'] as num).toInt() : 0,
      durationListened: json['durationListened'] is num
          ? (json['durationListened'] as num).toInt()
          : 0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'trackId': trackId,
      'title': title,
      'artist': artist,
      'album': album,
      'artworkUrl': artworkUrl,
      'playedAt': playedAt,
      'durationListened': durationListened,
    };
  }
}

class DownloadRecord {
  final Track track;
  final String filePath;
  final String? artworkPath;
  final int fileSize;
  final int downloadedAt;

  const DownloadRecord({
    required this.track,
    required this.filePath,
    this.artworkPath,
    required this.fileSize,
    required this.downloadedAt,
  });

  factory DownloadRecord.fromJson(Map<String, dynamic> json) {
    return DownloadRecord(
      track: Track.fromJson(Map<String, dynamic>.from(json['track'] as Map)),
      filePath: (json['filePath'] ?? '').toString(),
      artworkPath: json['artworkPath']?.toString(),
      fileSize: json['fileSize'] is num ? (json['fileSize'] as num).toInt() : 0,
      downloadedAt: json['downloadedAt'] is num
          ? (json['downloadedAt'] as num).toInt()
          : DateTime.now().millisecondsSinceEpoch,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'track': track.toJson(),
      'filePath': filePath,
      if (artworkPath != null) 'artworkPath': artworkPath,
      'fileSize': fileSize,
      'downloadedAt': downloadedAt,
    };
  }
}

class CloudSettingsPayload {
  final String? theme;
  final bool? crossfadeEnabled;
  final int? crossfadeDuration;
  final bool? normalizeVolume;
  final List<FollowedArtist> followedArtists;
  final int? updatedAt;

  const CloudSettingsPayload({
    this.theme,
    this.crossfadeEnabled,
    this.crossfadeDuration,
    this.normalizeVolume,
    this.followedArtists = const [],
    this.updatedAt,
  });

  factory CloudSettingsPayload.fromJson(Map<String, dynamic> json) {
    final rawFollowed = json['followedArtists'];
    final parsedFollowed = rawFollowed is List
        ? rawFollowed
            .whereType<Map>()
            .map((e) => FollowedArtist.fromJson(Map<String, dynamic>.from(e)))
            .where((a) => a.name.trim().isNotEmpty)
            .toList()
        : <FollowedArtist>[];

    final rawDur = json['crossfadeDuration'];
    int? parsedDur;
    if (rawDur is num) {
      final v = rawDur.toInt();
      if (v == 3 || v == 5 || v == 8 || v == 10) {
        parsedDur = v;
      }
    }

    return CloudSettingsPayload(
      theme: json['theme'] == 'light'
          ? 'light'
          : (json['theme'] == 'dark' ? 'dark' : null),
      crossfadeEnabled:
          json['crossfadeEnabled'] is bool ? json['crossfadeEnabled'] as bool : null,
      crossfadeDuration: parsedDur,
      normalizeVolume:
          json['normalizeVolume'] is bool ? json['normalizeVolume'] as bool : null,
      followedArtists: parsedFollowed,
      updatedAt: json['updatedAt'] is num ? (json['updatedAt'] as num).toInt() : null,
    );
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'followedArtists': followedArtists.map((a) => a.toJson()).toList(),
    };
    if (theme != null) map['theme'] = theme;
    if (crossfadeEnabled != null) map['crossfadeEnabled'] = crossfadeEnabled;
    if (crossfadeDuration != null) map['crossfadeDuration'] = crossfadeDuration;
    if (normalizeVolume != null) map['normalizeVolume'] = normalizeVolume;
    if (updatedAt != null) map['updatedAt'] = updatedAt;
    return map;
  }
}

class CloudLibraryPayload {
  final List<Track> likedSongs;
  final List<Playlist> playlists;
  final List<Track> history;
  final CloudSettingsPayload settings;

  const CloudLibraryPayload({
    required this.likedSongs,
    required this.playlists,
    required this.history,
    required this.settings,
  });
}

class AuthUserProfile {
  final String id;
  final String email;
  final String displayName;

  const AuthUserProfile({
    required this.id,
    required this.email,
    required this.displayName,
  });
}

class LyricLine {
  final Duration timestamp;
  final Duration endTimestamp;
  final String text;

  const LyricLine({
    required this.timestamp,
    required this.endTimestamp,
    required this.text,
  });

  double get time => timestamp.inMilliseconds / 1000.0;
  double get endTime => endTimestamp.inMilliseconds / 1000.0;
}

class LyricsResult {
  final List<LyricLine> synced;
  final String? plain;
  final bool isCustom;

  const LyricsResult({
    this.synced = const [],
    this.plain,
    this.isCustom = false,
  });

  bool get isEmpty => synced.isEmpty && (plain == null || plain!.trim().isEmpty);
}

class LyricsTranslationBundle {
  final String detectedLang;
  final String targetLang;
  final List<String> translatedLines;
  final List<String> romanizedLines;

  const LyricsTranslationBundle({
    this.detectedLang = '',
    required this.targetLang,
    this.translatedLines = const [],
    this.romanizedLines = const [],
  });

  bool get hasRomanization => romanizedLines.any((r) => r.trim().isNotEmpty);

  factory LyricsTranslationBundle.fromJson(Map<String, dynamic> json) {
    List<String> strList(dynamic raw) {
      if (raw is! List) return const [];
      return raw.map((e) => (e ?? '').toString()).toList();
    }

    return LyricsTranslationBundle(
      detectedLang: (json['detectedLang'] ?? '').toString(),
      targetLang: (json['targetLang'] ?? 'vi').toString(),
      translatedLines: strList(json['translatedLines']),
      romanizedLines: strList(json['romanizedLines']),
    );
  }

  Map<String, dynamic> toJson() => {
        'detectedLang': detectedLang,
        'targetLang': targetLang,
        'translatedLines': translatedLines,
        'romanizedLines': romanizedLines,
      };
}

class PodcastContinueEntry {
  final Track track;
  final int positionSeconds;
  final int durationSeconds;
  final int updatedAt;

  const PodcastContinueEntry({
    required this.track,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.updatedAt,
  });

  double get progress {
    if (durationSeconds <= 0) return 0.0;
    return (positionSeconds / durationSeconds).clamp(0.0, 1.0);
  }

  int get remainingMinutes {
    final rem = durationSeconds - positionSeconds;
    if (rem <= 0) return 0;
    return (rem / 60).ceil();
  }

  factory PodcastContinueEntry.fromJson(Map<String, dynamic> json) {
    return PodcastContinueEntry(
      track: Track.fromJson(
        Map<String, dynamic>.from((json['track'] as Map?) ?? const {}),
      ),
      positionSeconds: json['positionSeconds'] is num
          ? (json['positionSeconds'] as num).toInt()
          : 0,
      durationSeconds: json['durationSeconds'] is num
          ? (json['durationSeconds'] as num).toInt()
          : 0,
      updatedAt: json['updatedAt'] is num
          ? (json['updatedAt'] as num).toInt()
          : 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'track': track.toJson(),
        'positionSeconds': positionSeconds,
        'durationSeconds': durationSeconds,
        'updatedAt': updatedAt,
      };
}

class ArtistSearchResult {
  final String id;
  final String name;
  final String avatar;
  final String? subscribers;

  const ArtistSearchResult({
    required this.id,
    required this.name,
    required this.avatar,
    this.subscribers,
  });
}

class AlbumSummary {
  final String id;
  final String title;
  final String artist;
  final String artworkUrl;
  final String? year;
  final int trackCount;
  final List<Track> tracks;

  const AlbumSummary({
    required this.id,
    required this.title,
    required this.artist,
    this.artworkUrl = kFallbackArtwork,
    this.year,
    this.trackCount = 0,
    this.tracks = const [],
  });

  AlbumSummary copyWith({
    String? id,
    String? title,
    String? artist,
    String? artworkUrl,
    String? year,
    int? trackCount,
    List<Track>? tracks,
  }) {
    return AlbumSummary(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      artworkUrl: artworkUrl ?? this.artworkUrl,
      year: year ?? this.year,
      trackCount: trackCount ?? this.trackCount,
      tracks: tracks ?? this.tracks,
    );
  }

  factory AlbumSummary.fromJson(Map<String, dynamic> json) {
    final rawArt = (json['artworkUrl'] ?? '').toString().trim();
    final rawTracks = json['tracks'];
    final parsedTracks = rawTracks is List
        ? rawTracks
            .whereType<Map>()
            .map((e) => Track.fromJson(Map<String, dynamic>.from(e)))
            .where((t) => t.id.isNotEmpty)
            .toList()
        : <Track>[];
    final count = json['trackCount'] is num
        ? (json['trackCount'] as num).toInt()
        : parsedTracks.length;
    return AlbumSummary(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? 'Album').toString(),
      artist: (json['artist'] ?? 'Unknown Artist').toString(),
      artworkUrl: rawArt.isNotEmpty ? rawArt : kFallbackArtwork,
      year: json['year']?.toString(),
      trackCount: count,
      tracks: parsedTracks,
    );
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'id': id,
      'title': title,
      'artist': artist,
      'artworkUrl': artworkUrl,
      'trackCount': trackCount > 0 ? trackCount : tracks.length,
      'tracks': tracks.map((t) => t.toJson()).toList(),
    };
    if (year != null && year!.isNotEmpty) map['year'] = year;
    return map;
  }
}

class OfflineAlbumRecord {
  final String albumId;
  final String title;
  final String artist;
  final String artworkUrl;
  final String? artworkLocalPath;
  final List<String> trackIds;
  final int downloadedAt;

  const OfflineAlbumRecord({
    required this.albumId,
    required this.title,
    required this.artist,
    this.artworkUrl = kFallbackArtwork,
    this.artworkLocalPath,
    this.trackIds = const [],
    required this.downloadedAt,
  });

  factory OfflineAlbumRecord.fromJson(Map<String, dynamic> json) {
    final rawIds = json['trackIds'];
    final parsedIds = rawIds is List
        ? rawIds.map((e) => e.toString()).where((id) => id.isNotEmpty).toList()
        : <String>[];
    final rawArt = (json['artworkUrl'] ?? '').toString().trim();
    return OfflineAlbumRecord(
      albumId: (json['albumId'] ?? '').toString(),
      title: (json['title'] ?? 'Album').toString(),
      artist: (json['artist'] ?? 'Unknown Artist').toString(),
      artworkUrl: rawArt.isNotEmpty ? rawArt : kFallbackArtwork,
      artworkLocalPath: json['artworkLocalPath']?.toString(),
      trackIds: parsedIds,
      downloadedAt: json['downloadedAt'] is num
          ? (json['downloadedAt'] as num).toInt()
          : DateTime.now().millisecondsSinceEpoch,
    );
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'albumId': albumId,
      'title': title,
      'artist': artist,
      'artworkUrl': artworkUrl,
      'trackIds': trackIds,
      'downloadedAt': downloadedAt,
    };
    if (artworkLocalPath != null) map['artworkLocalPath'] = artworkLocalPath;
    return map;
  }
}
