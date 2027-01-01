import '../models/music_models.dart';
import 'rust_music_engine.dart';

class PlaylistImportService {
  static Future<PlaylistImportResult> importFromUrl(String rawUrl) {
    return RustMusicEngine.instance.importPlaylist(rawUrl);
  }
}
