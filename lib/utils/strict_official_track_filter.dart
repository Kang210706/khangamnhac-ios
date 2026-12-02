import '../models/music_models.dart';

class StrictOfficialTrackFilter {
  static final RegExp _bannedRegex = RegExp(
    r'(?:\blofi\b|lo-fi|\bremix\b|\bmix\b|\bmashup\b|speed\s*up|sped\s*up|\bslowed\b|\breverb\b|\bcover\b|\bkaraoke\b|\bbeat\b|\binstrumental\b|\blive\b|\bfancam\b|\bnightcore\b|8d\s*audio|bass\s*boosted|\bnonstop\b|\bvinahouse\b|tuyển\s*tập|liên\s*khúc|\bacoustic\b|nhạc\s*chế|bolero|nhạc\s*vàng|nhạc\s*xưa|\b8x\b|\b9x\b|thiếu\s*nhi)',
    caseSensitive: false,
  );

  static bool isOfficialStudioTrack(Track track) {
    final title = track.title.trim();
    if (title.isEmpty) return false;
    if (_bannedRegex.hasMatch(title)) return false;
    if (_bannedRegex.hasMatch(track.artist)) return false;
    return true;
  }
}
