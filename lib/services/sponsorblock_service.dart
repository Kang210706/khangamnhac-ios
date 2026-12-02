import 'dart:convert';
import 'package:dio/dio.dart';
import 'hive_cache_service.dart';
import 'remote_config_service.dart';

class SponsorSegment {
  final double start;
  final double end;
  final String category;

  const SponsorSegment({
    required this.start,
    required this.end,
    required this.category,
  });

  Map<String, dynamic> toJson() => {
        'start': start,
        'end': end,
        'category': category,
      };

  factory SponsorSegment.fromJson(Map<String, dynamic> json) {
    return SponsorSegment(
      start: (json['start'] as num).toDouble(),
      end: (json['end'] as num).toDouble(),
      category: (json['category'] ?? 'intro').toString(),
    );
  }
}

class SponsorBlockService {
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 2),
      receiveTimeout: const Duration(seconds: 2),
    ),
  );

  static const String _categoriesParam =
      '["intro","outro","music_offtopic","selfpromo","sponsor"]';

  static Future<List<SponsorSegment>> fetchSegments(String videoId) async {
    if (videoId.isEmpty || !RemoteConfigService.current.enableSponsorBlock) {
      return const [];
    }

    final cached = HiveCacheService.getSponsorSegments(videoId);
    if (cached != null) return cached;

    try {
      final res = await _dio.get<dynamic>(
        'https://sponsor.ajay.app/api/skipSegments',
        queryParameters: {
          'videoID': videoId,
          'categories': _categoriesParam,
        },
        options: Options(
          validateStatus: (code) => code != null && code < 500,
        ),
      );

      if (res.statusCode == 200 && res.data != null) {
        final raw = res.data is String ? jsonDecode(res.data as String) : res.data;
        if (raw is List) {
          final segments = <SponsorSegment>[];
          for (final item in raw.whereType<Map>()) {
            final seg = item['segment'];
            if (seg is List && seg.length >= 2) {
              final start = (seg[0] as num).toDouble();
              final end = (seg[1] as num).toDouble();
              final cat = (item['category'] ?? 'intro').toString();
              if (end > start + 1.0) {
                segments.add(SponsorSegment(start: start, end: end, category: cat));
              }
            }
          }
          segments.sort((a, b) => a.start.compareTo(b.start));
          await HiveCacheService.saveSponsorSegments(videoId, segments);
          return segments;
        }
      }
      await HiveCacheService.saveSponsorSegments(videoId, const []);
      return const [];
    } catch (_) {
      return const [];
    }
  }
}
