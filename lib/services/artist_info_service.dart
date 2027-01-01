import '../models/music_models.dart';
import 'rust_music_engine.dart';

class TrackArtistDetails {
  final String artistName;
  final String artistBanner;
  final String subscriberCount;
  final String publishDate;
  final int viewCount;
  final String description;

  const TrackArtistDetails({
    required this.artistName,
    this.artistBanner = '',
    this.subscriberCount = '',
    this.publishDate = '',
    this.viewCount = 0,
    this.description = '',
  });
}

class ArtistInfoService {
  static final Map<String, TrackArtistDetails> _cache = {};

  static Future<TrackArtistDetails> getTrackDetails(Track track) async {
    final cached = _cache[track.id];
    if (cached != null) return cached;

    final rustDetails = await RustMusicEngine.instance.getTrackDetails(track);
    if (rustDetails != null) {
      final result = TrackArtistDetails(
        artistName: rustDetails.artistName.isNotEmpty
            ? rustDetails.artistName
            : track.artist,
        artistBanner: rustDetails.artistBanner,
        subscriberCount: rustDetails.subscriberCount,
        publishDate: rustDetails.publishDate,
        viewCount:
            rustDetails.viewCount > 0 ? rustDetails.viewCount : (track.plays ?? 0),
        description: rustDetails.description,
      );
      _cache[track.id] = result;
      return result;
    }

    return TrackArtistDetails(
      artistName: track.artist,
      viewCount: track.plays ?? 0,
    );
  }
}
