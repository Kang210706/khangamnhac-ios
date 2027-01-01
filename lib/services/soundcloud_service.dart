import '../models/music_models.dart';
import 'rust_music_engine.dart';

class SoundCloudService {
  static Future<List<Track>> searchTracks(String query, {int limit = 20}) {
    return RustMusicEngine.instance.searchSoundCloud(query, limit: limit);
  }

  static Future<PlaylistImportResult> importPlaylist(String rawUrl) {
    return RustMusicEngine.instance.importPlaylist(rawUrl);
  }
}
