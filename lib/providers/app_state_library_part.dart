part of 'app_state.dart';

/// Modularized queue, playlist editing, listening history, and playback speed
/// actions kept in a part file to shrink `app_state.dart` with zero API churn.
extension AppStateLibraryActions on AppState {
  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    if (newIndex > oldIndex) newIndex--;
    if (newIndex < 0 || newIndex >= _queue.length || oldIndex == newIndex) {
      return;
    }
    final prevNextId = nextTrack?.id;
    final updated = List<Track>.from(_queue);
    final moved = updated.removeAt(oldIndex);
    updated.insert(newIndex, moved);
    _queue = updated;
    notifyListeners();
    if (nextTrack?.id != prevNextId && nextTrack != null) {
      unawaited(RustMusicEngine.instance.preload(nextTrack!));
    }
  }

  void renamePlaylist(String playlistId, String newName) {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    _customPlaylists = _customPlaylists
        .map((p) => p.id == playlistId ? p.copyWith(name: trimmed) : p)
        .toList();
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  void deletePlaylist(String playlistId) {
    _customPlaylists =
        _customPlaylists.where((p) => p.id != playlistId).toList();
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
    showNotice('Đã xóa playlist');
  }

  void addTrackToPlaylist(String playlistId, Track track) {
    _customPlaylists = _customPlaylists.map((p) {
      if (p.id != playlistId) return p;
      if (p.tracks.any((t) => t.id == track.id)) return p;
      return p.copyWith(
        artworkUrl: p.artworkUrl ?? track.artworkUrl,
        tracks: [...p.tracks, track],
      );
    }).toList();
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
    showNotice('Đã thêm "${track.title}" vào playlist');
  }

  void removeTrackFromPlaylist(String playlistId, String trackId) {
    _customPlaylists = _customPlaylists.map((p) {
      if (p.id != playlistId) return p;
      return p.copyWith(
        tracks: p.tracks.where((t) => t.id != trackId).toList(),
      );
    }).toList();
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  void reorderPlaylistTracks(String playlistId, int oldIndex, int newIndex) {
    _customPlaylists = _customPlaylists.map((p) {
      if (p.id != playlistId) return p;
      if (oldIndex < 0 || oldIndex >= p.tracks.length) return p;
      var target = newIndex;
      if (target > oldIndex) target--;
      if (target < 0 || target >= p.tracks.length || oldIndex == target) {
        return p;
      }
      final updated = List<Track>.from(p.tracks);
      final moved = updated.removeAt(oldIndex);
      updated.insert(target, moved);
      return p.copyWith(tracks: updated);
    }).toList();
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  void updatePlaylistArtwork(String playlistId, String? artworkPath) {
    _customPlaylists = _customPlaylists.map((p) {
      if (p.id != playlistId) return p;
      return p.copyWith(artworkUrl: artworkPath);
    }).toList();
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  void removeHistoryTrack(String trackId) {
    _history = _history.where((t) => t.id != trackId).toList();
    _playRecords = _playRecords.where((r) => r.trackId != trackId).toList();
    notifyListeners();
    unawaited(_persistLocalLibrary());
  }

  void clearListeningHistory() {
    _history = [];
    _playRecords = [];
    notifyListeners();
    unawaited(_persistLocalLibrary());
    showNotice(tr('Đã xóa lịch sử nghe', 'Cleared listening history'));
  }

  Future<void> setPlaybackSpeed(double speed) async {
    final clamped = speed.clamp(0.5, 2.0);
    _playbackSpeed = clamped;
    if (AppState.isPodcastTrack(_currentTrack)) {
      _podcastPlaybackSpeed = clamped;
      unawaited(
        SharedPreferences.getInstance()
            .then((p) => p.setDouble(AppState._kPodcastSpeedKey, clamped)),
      );
    }
    notifyListeners();
    await audioHandler.setPlaybackSpeed(clamped);
  }

  void _applySpeedForTrack(Track track) {
    final target = AppState.isPodcastTrack(track) ? _podcastPlaybackSpeed : 1.0;
    if ((_playbackSpeed - target).abs() > 0.001) {
      _playbackSpeed = target;
      unawaited(audioHandler.setPlaybackSpeed(target));
    }
  }
}
